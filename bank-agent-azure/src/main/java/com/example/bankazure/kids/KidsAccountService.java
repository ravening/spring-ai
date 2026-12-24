package com.example.bankazure.kids;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

import com.example.bankazure.bank.BankStore;
import com.example.bankazure.bank.BankStore.AccountRow;
import com.example.bankazure.bank.BankStore.TransferResult;
import com.example.bankazure.users.UserDirectory;
import jakarta.annotation.PostConstruct;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

/**
 * Custodial kids accounts. Each kids account is a real bank_accounts row (type KITS,
 * owned by the parent) plus a row in kits_accounts with the child metadata. Deposits
 * move real money from a parent account; withdrawals are blocked until the child is
 * 18 (the account is parent-controlled until then).
 */
@Service
public class KidsAccountService {

    public record ProjectionPoint(int year, BigDecimal value) {
    }

    private final JdbcTemplate jdbc;
    private final BankStore bankStore;
    private final UserDirectory users;

    public KidsAccountService(JdbcTemplate jdbc, BankStore bankStore, UserDirectory users) {
        this.jdbc = jdbc;
        this.bankStore = bankStore;
        this.users = users;
    }

    @PostConstruct
    public void createTables() {
        jdbc.execute("""
                CREATE TABLE IF NOT EXISTS kits_accounts (
                    account_id VARCHAR(64) PRIMARY KEY,
                    parent_user_id VARCHAR(64) NOT NULL,
                    child_name VARCHAR(120) NOT NULL,
                    birth_date DATE NOT NULL
                )
                """);
        jdbc.execute("CREATE INDEX IF NOT EXISTS idx_kits_parent ON kits_accounts (parent_user_id)");
        seedOnce();
    }

    /** Seed one demo kids account for alice so the feature is visible immediately. */
    private synchronized void seedOnce() {
        Long count = jdbc.queryForObject("SELECT COUNT(*) FROM kits_accounts", Long.class);
        if (count != null && count > 0) {
            return;
        }
        createForUser("alice", "Emma Anderson", LocalDate.now().minusYears(8));
    }

    public KidsAccount createForUser(String parentUserId, String childName, LocalDate birthDate) {
        users.resolve(parentUserId);
        if (childName == null || childName.isBlank()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "childName is required");
        }
        if (birthDate == null || birthDate.isAfter(LocalDate.now())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "birthDate must be in the past");
        }
        String accountId = "ACC-" + parentUserId.toUpperCase(java.util.Locale.ROOT) + "-KITS-"
                + childName.trim().toUpperCase(java.util.Locale.ROOT).replaceAll("[^A-Z0-9]", "");
        AccountRow template = bankStore.accounts(parentUserId).get(0);
        jdbc.update("""
                MERGE INTO bank_accounts (account_id, user_id, name, type, currency, balance, iban)
                KEY(account_id) VALUES (?, ?, ?, 'KITS', ?, 0, ?)
                """, accountId, parentUserId, "Kids account - " + childName.trim(), template.currency(),
                "DE99370004" + String.format("%010d", Math.abs(accountId.hashCode()) % 10_000_000_000L));
        jdbc.update("""
                MERGE INTO kits_accounts (account_id, parent_user_id, child_name, birth_date)
                KEY(account_id) VALUES (?, ?, ?, ?)
                """, accountId, parentUserId, childName.trim(), java.sql.Date.valueOf(birthDate));
        return get(accountId).orElseThrow();
    }

    public List<KidsAccount> listForParent(String parentUserId) {
        users.resolve(parentUserId);
        return jdbc.query("""
                SELECT k.account_id, k.parent_user_id, k.child_name, k.birth_date, a.balance, a.currency
                FROM kits_accounts k JOIN bank_accounts a ON a.account_id = k.account_id
                WHERE k.parent_user_id = ? ORDER BY k.child_name
                """, (rs, rowNum) -> toKidsAccount(rs), parentUserId);
    }

    public Optional<KidsAccount> get(String accountId) {
        return jdbc.query("""
                SELECT k.account_id, k.parent_user_id, k.child_name, k.birth_date, a.balance, a.currency
                FROM kits_accounts k JOIN bank_accounts a ON a.account_id = k.account_id
                WHERE k.account_id = ?
                """, (rs, rowNum) -> toKidsAccount(rs), accountId).stream().findFirst();
    }

    public boolean isKidsAccount(String accountId) {
        return get(accountId).isPresent();
    }

    /** Parent-only access check; also used when an investment targets a kids account. */
    public KidsAccount requireOwned(String parentUserId, String accountId) {
        KidsAccount account = get(accountId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Kids account not found"));
        if (!account.parentUserId().equals(parentUserId)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Kids account belongs to another parent");
        }
        return account;
    }

    /** Moves money from a parent account into the kids account (parent-controlled deposit). */
    public TransferResult deposit(String parentUserId, String fromAccountId, String kidsAccountId, BigDecimal amount) {
        KidsAccount kids = requireOwned(parentUserId, kidsAccountId);
        AccountRow from = bankStore.account(fromAccountId)
                .filter(a -> a.userId().equals(parentUserId))
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.BAD_REQUEST, "Funding account not found"));
        if (amount == null || amount.signum() <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Amount must be positive");
        }
        return bankStore.transfer(parentUserId, from.accountId(), parentUserId, kids.accountId(), amount,
                from.currency(), "Deposit to kids account " + kids.childName(),
                "kits-deposit:" + parentUserId + ":" + kidsAccountId + ":" + System.currentTimeMillis());
    }

    /** Withdrawals are blocked until the child turns 18. */
    public TransferResult withdraw(String parentUserId, String kidsAccountId, String toAccountId, BigDecimal amount) {
        KidsAccount kids = requireOwned(parentUserId, kidsAccountId);
        if (!kids.adult()) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,
                    "Kids account is parent-controlled until " + kids.childName() + " turns 18");
        }
        AccountRow to = bankStore.account(toAccountId)
                .filter(a -> a.userId().equals(parentUserId))
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.BAD_REQUEST, "Destination account not found"));
        return bankStore.transfer(parentUserId, kids.accountId(), parentUserId, to.accountId(), amount,
                kids.currency(), "Withdrawal from kids account " + kids.childName(),
                "kits-withdraw:" + parentUserId + ":" + kidsAccountId + ":" + System.currentTimeMillis());
    }

    /**
     * Compound-growth projection for parents: monthly contribution at an assumed
     * annual return, compounded monthly, returned as one point per year.
     */
    public List<ProjectionPoint> projection(BigDecimal monthlyAmount, int years, double annualReturnPct) {
        BigDecimal monthly = monthlyAmount.setScale(2, RoundingMode.HALF_UP);
        double monthlyRate = annualReturnPct / 100.0 / 12.0;
        BigDecimal value = BigDecimal.ZERO;
        List<ProjectionPoint> points = new ArrayList<>();
        int horizon = Math.max(1, Math.min(years, 60));
        for (int year = 1; year <= horizon; year++) {
            for (int m = 0; m < 12; m++) {
                value = value.multiply(BigDecimal.valueOf(1 + monthlyRate))
                        .add(monthly)
                        .setScale(2, RoundingMode.HALF_UP);
            }
            points.add(new ProjectionPoint(year, value));
        }
        return points;
    }

    private KidsAccount toKidsAccount(java.sql.ResultSet rs) throws java.sql.SQLException {
        LocalDate birthDate = rs.getDate("birth_date").toLocalDate();
        boolean adult = LocalDate.now().minusYears(18).isAfter(birthDate)
                || LocalDate.now().minusYears(18).isEqual(birthDate);
        return new KidsAccount(rs.getString("account_id"), rs.getString("parent_user_id"),
                rs.getString("child_name"), birthDate, rs.getBigDecimal("balance"), rs.getString("currency"), adult);
    }
}
