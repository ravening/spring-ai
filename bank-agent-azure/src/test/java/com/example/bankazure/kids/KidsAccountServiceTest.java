package com.example.bankazure.kids;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.UUID;

import com.example.bankazure.bank.BankStore;
import com.example.bankazure.data.BankData;
import com.example.bankazure.users.UserDirectory;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.web.server.ResponseStatusException;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class KidsAccountServiceTest {

    private BankStore bankStore;
    private KidsAccountService kids;

    @BeforeEach
    void setUp() {
        String url = "jdbc:h2:mem:kids_" + UUID.randomUUID() + ";DB_CLOSE_DELAY=-1";
        JdbcTemplate jdbc = new JdbcTemplate(new DriverManagerDataSource(url, "sa", ""));
        UserDirectory users = new UserDirectory();
        bankStore = new BankStore(jdbc, new BankData(users), users);
        bankStore.createTables();
        kids = new KidsAccountService(jdbc, bankStore, users);
        kids.createTables();
    }

    private String checking(String userId) {
        return bankStore.accounts(userId).stream()
                .filter(a -> "CHECKING".equals(a.type()))
                .findFirst().orElseThrow().accountId();
    }

    @Test
    void seedsKidsAccountForAlice() {
        var accounts = kids.listForParent("alice");
        assertEquals(1, accounts.size());
        assertEquals("Emma Anderson", accounts.get(0).childName());
        assertFalse(accounts.get(0).adult());
    }

    @Test
    void depositMovesMoneyIntoKidsAccount() {
        String kidsAccount = kids.listForParent("alice").get(0).accountId();
        BigDecimal before = bankStore.account(checking("alice")).orElseThrow().balance();
        kids.deposit("alice", checking("alice"), kidsAccount, BigDecimal.valueOf(100));
        BigDecimal after = bankStore.account(checking("alice")).orElseThrow().balance();
        assertEquals(0, before.subtract(BigDecimal.valueOf(100)).compareTo(after));
        assertEquals(0, BigDecimal.valueOf(100).compareTo(
                bankStore.account(kidsAccount).orElseThrow().balance()));
    }

    @Test
    void withdrawalBlockedUntilChildIs18() {
        String kidsAccount = kids.listForParent("alice").get(0).accountId();
        kids.deposit("alice", checking("alice"), kidsAccount, BigDecimal.valueOf(100));
        assertThrows(ResponseStatusException.class, () -> kids.withdraw("alice", kidsAccount,
                checking("alice"), BigDecimal.valueOf(50)));
    }

    @Test
    void adultChildAllowsWithdrawal() {
        KidsAccount adult = kids.createForUser("bob", "Ben Brown", LocalDate.now().minusYears(20));
        assertTrue(adult.adult());
        kids.deposit("bob", checking("bob"), adult.accountId(), BigDecimal.valueOf(200));
        kids.withdraw("bob", adult.accountId(), checking("bob"), BigDecimal.valueOf(50));
        assertEquals(0, BigDecimal.valueOf(150).compareTo(
                bankStore.account(adult.accountId()).orElseThrow().balance()));
    }

    @Test
    void projectionCompoundsMonthly() {
        var points = kids.projection(BigDecimal.valueOf(100), 10, 7.0);
        assertEquals(10, points.size());
        assertTrue(points.get(9).value().compareTo(BigDecimal.valueOf(100 * 12 * 10)) > 0,
                "compounding should beat plain sum of contributions");
        assertTrue(points.get(0).value().compareTo(points.get(9).value()) < 0);
    }

    @Test
    void parentsCannotTouchOtherParentsKidsAccounts() {
        String kidsAccount = kids.listForParent("alice").get(0).accountId();
        assertThrows(ResponseStatusException.class, () -> kids.requireOwned("bob", kidsAccount));
    }
}
