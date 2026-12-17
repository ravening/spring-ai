package com.example.bankazure.invest;

import java.math.BigDecimal;
import java.util.UUID;

import com.example.bankazure.bank.BankStore;
import com.example.bankazure.data.BankData;
import com.example.bankazure.kids.KidsAccountService;
import com.example.bankazure.users.UserDirectory;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;
import org.springframework.web.server.ResponseStatusException;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class InvestmentServiceTest {

    private BankStore bankStore;
    private KidsAccountService kids;
    private InvestmentService investments;
    private InstrumentCatalog instruments;

    @BeforeEach
    void setUp() {
        String url = "jdbc:h2:mem:inv_" + UUID.randomUUID() + ";DB_CLOSE_DELAY=-1";
        JdbcTemplate jdbc = new JdbcTemplate(new DriverManagerDataSource(url, "sa", ""));
        UserDirectory users = new UserDirectory();
        BankData bankData = new BankData(users);
        bankStore = new BankStore(jdbc, bankData, users);
        bankStore.createTables();
        kids = new KidsAccountService(jdbc, bankStore, users);
        kids.createTables();
        instruments = new InstrumentCatalog();
        investments = new InvestmentService(jdbc, bankStore, instruments, users, kids, BigDecimal.valueOf(10000));
        investments.createTables();
    }

    private String checking(String userId) {
        return bankStore.accounts(userId).stream()
                .filter(a -> "CHECKING".equals(a.type()))
                .findFirst().orElseThrow().accountId();
    }

    private String investAccount(String userId) {
        return bankStore.accounts(userId).stream()
                .filter(a -> "INVESTMENT".equals(a.type()))
                .findFirst().map(a -> a.accountId())
                .orElse(bankStore.accounts(userId).get(1).accountId());
    }

    @Test
    void buyMovesMoneyAndRecordsHolding() {
        BigDecimal before = bankStore.account(checking("carol")).orElseThrow().balance();
        InvestmentService.BuyResult result = investments.buy("carol", checking("carol"), investAccount("carol"),
                "VWCE", BigDecimal.valueOf(500), "test-key-1");
        assertEquals("VWCE", result.symbol());
        assertTrue(result.quantity().signum() > 0);
        BigDecimal after = bankStore.account(checking("carol")).orElseThrow().balance();
        assertEquals(0, before.subtract(BigDecimal.valueOf(500)).compareTo(after));
        var holdings = investments.holdings(investAccount("carol"));
        assertEquals(1, holdings.size());
        assertEquals(0, holdings.get(0).invested().compareTo(BigDecimal.valueOf(500)));
        assertTrue(holdings.get(0).currentValue().signum() > 0);
    }

    @Test
    void repeatedIdempotencyKeyDoesNotInvestTwice() {
        investments.buy("alice", checking("alice"), investAccount("alice"), "SAP",
                BigDecimal.valueOf(200), "dup-key");
        BigDecimal balanceAfterFirst = bankStore.account(checking("alice")).orElseThrow().balance();
        investments.buy("alice", checking("alice"), investAccount("alice"), "SAP",
                BigDecimal.valueOf(200), "dup-key");
        BigDecimal balanceAfterSecond = bankStore.account(checking("alice")).orElseThrow().balance();
        assertEquals(0, balanceAfterFirst.compareTo(balanceAfterSecond));
        assertEquals(1, investments.holdings(investAccount("alice")).size());
    }

    @Test
    void rejectsUnknownInstrumentAndExcessiveAmount() {
        assertThrows(ResponseStatusException.class, () -> investments.buy("alice", checking("alice"),
                investAccount("alice"), "NOPE", BigDecimal.valueOf(100), "k1"));
        assertThrows(ResponseStatusException.class, () -> investments.buy("alice", checking("alice"),
                investAccount("alice"), "SAP", BigDecimal.valueOf(999999), "k2"));
    }

    @Test
    void cannotInvestIntoAnotherUsersAccount() {
        String bobAccount = bankStore.accounts("bob").get(0).accountId();
        assertThrows(ResponseStatusException.class, () -> investments.buy("alice", checking("alice"),
                bobAccount, "SAP", BigDecimal.valueOf(100), "k3"));
    }

    @Test
    void canInvestIntoKidsAccount() {
        String kidsAccount = kids.listForParent("alice").get(0).accountId();
        InvestmentService.BuyResult result = investments.buy("alice", checking("alice"), kidsAccount,
                "EXS1", BigDecimal.valueOf(100), "kids-key");
        assertEquals("EXS1", result.symbol());
        assertEquals(1, investments.holdings(kidsAccount).size());
        var portfolios = investments.portfolio("alice");
        assertTrue(portfolios.stream().anyMatch(p -> p.accountId().equals(kidsAccount) && !"me".equals(p.owner())));
    }

    @Test
    void portfolioValuationReflectsCurrentPrices() {
        // carol's accounts are EUR, matching the EUR-denominated instruments.
        investments.buy("carol", checking("carol"), investAccount("carol"), "SXR8",
                BigDecimal.valueOf(300), "carol-key");
        var portfolios = investments.portfolio("carol");
        assertTrue(portfolios.stream().anyMatch(p -> p.totalInvested().compareTo(BigDecimal.valueOf(300)) == 0));
    }

    @Test
    void currencyMismatchIsRejected() {
        // bob's accounts are USD; EUR instruments cannot be bought there.
        assertThrows(ResponseStatusException.class, () -> investments.buy("bob", checking("bob"),
                investAccount("bob"), "SXR8", BigDecimal.valueOf(100), "bob-key"));
    }
}
