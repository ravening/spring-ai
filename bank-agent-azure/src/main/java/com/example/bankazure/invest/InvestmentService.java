package com.example.bankazure.invest;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import com.example.bankazure.bank.BankStore;
import com.example.bankazure.bank.BankStore.AccountRow;
import com.example.bankazure.bank.BankStore.TransferResult;
import com.example.bankazure.kids.KidsAccountService;
import com.example.bankazure.users.UserDirectory;
import jakarta.annotation.PostConstruct;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

/**
 * Investment ledger. A buy moves real money from a funding account into the target
 * account (the customer's own investment account or a custodial kids account) via
 * BankStore, then records the order and updates the holding. Orders carry a unique
 * key per job occurrence, so a retried job run can never invest twice.
 */
@Service
public class InvestmentService {

    public record Holding(String accountId, String symbol, BigDecimal quantity, BigDecimal avgPrice,
            BigDecimal invested, BigDecimal currentValue, BigDecimal profitLoss) {
    }

    public record AccountPortfolio(String accountId, String accountName, String owner,
            BigDecimal cashBalance, String currency, List<Holding> holdings,
            BigDecimal totalInvested, BigDecimal totalValue, BigDecimal totalProfitLoss) {
    }

    public record BuyResult(String orderId, String symbol, BigDecimal amount, String currency,
            BigDecimal price, BigDecimal quantity, BigDecimal fromBalance, boolean duplicate) {
    }

    public record OrderRow(String id, String userId, String accountId, String symbol, BigDecimal amount,
            BigDecimal price, BigDecimal quantity, String currency, long createdAt) {
    }

    private final JdbcTemplate jdbc;
    private final BankStore bankStore;
    private final InstrumentCatalog instruments;
    private final UserDirectory users;
    private final KidsAccountService kids;
    private final BigDecimal maxOrderAmount;

    public InvestmentService(JdbcTemplate jdbc, BankStore bankStore, InstrumentCatalog instruments,
            UserDirectory users, KidsAccountService kids,
            @org.springframework.beans.factory.annotation.Value("${bank.invest.max-order-amount:10000}")
            BigDecimal maxOrderAmount) {
        this.jdbc = jdbc;
        this.bankStore = bankStore;
        this.instruments = instruments;
        this.users = users;
        this.kids = kids;
        this.maxOrderAmount = maxOrderAmount == null || maxOrderAmount.signum() <= 0
                ? BigDecimal.valueOf(10000) : maxOrderAmount;
    }

    @PostConstruct
    public void createTables() {
        jdbc.execute("""
                CREATE TABLE IF NOT EXISTS investment_orders (
                    id VARCHAR(64) PRIMARY KEY,
                    idempotency_key VARCHAR(160) NOT NULL UNIQUE,
                    user_id VARCHAR(64) NOT NULL,
                    account_id VARCHAR(64) NOT NULL,
                    symbol VARCHAR(16) NOT NULL,
                    amount DECIMAL(19,2) NOT NULL,
                    price DECIMAL(19,4) NOT NULL,
                    quantity DECIMAL(19,8) NOT NULL,
                    currency VARCHAR(8) NOT NULL,
                    created_at BIGINT NOT NULL
                )
                """);
        jdbc.execute("CREATE INDEX IF NOT EXISTS idx_invest_orders_user ON investment_orders (user_id, created_at)");
        jdbc.execute("""
                CREATE TABLE IF NOT EXISTS holdings (
                    account_id VARCHAR(64) NOT NULL,
                    symbol VARCHAR(16) NOT NULL,
                    quantity DECIMAL(19,8) NOT NULL,
                    invested DECIMAL(19,2) NOT NULL,
                    PRIMARY KEY (account_id, symbol)
                )
                """);
    }

    public BigDecimal maxOrderAmount() {
        return maxOrderAmount;
    }

    /**
     * Invests {@code amount} of the funding account into {@code symbol} on the target
     * account. The target must be the user's own account or one of their kids accounts.
     */
    public BuyResult buy(String userId, String fromAccountId, String targetAccountId, String symbol,
            BigDecimal amount, String idempotencyKey) {
        users.resolve(userId);
        String sym = symbol == null ? "" : symbol.trim().toUpperCase(java.util.Locale.ROOT);
        Instrument instrument = instruments.find(sym).orElseThrow(() ->
                new ResponseStatusException(HttpStatus.BAD_REQUEST, "Unknown instrument '" + symbol + "'"));
        BigDecimal value = amount.setScale(2, RoundingMode.HALF_UP);
        if (value.signum() <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Amount must be positive");
        }
        if (value.compareTo(maxOrderAmount) > 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Amount exceeds the per-order cap of " + maxOrderAmount.toPlainString());
        }
        String target = resolveTarget(userId, targetAccountId);
        AccountRow from = bankStore.account(fromAccountId).filter(a -> a.userId().equals(userId))
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.BAD_REQUEST, "Funding account not found"));
        AccountRow to = bankStore.account(target)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.BAD_REQUEST, "Target account not found"));
        if (!instrument.currency().equals(from.currency())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Instrument currency " + instrument.currency() + " does not match account currency " + from.currency());
        }

        String key = idempotencyKey == null || idempotencyKey.isBlank()
                ? "invest:" + userId + ":" + UUID.randomUUID() : idempotencyKey;
        Optional<BuyResult> existing = findOrder(key);
        if (existing.isPresent()) {
            return existing.get();
        }

        BigDecimal price = instrument.price();
        if (price.signum() <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "No price available for " + sym);
        }
        TransferResult transfer = bankStore.transfer(userId, from.accountId(), userId, to.accountId(),
                value, from.currency(), "Investment in " + sym, "invest-order:" + key);
        BigDecimal quantity = value.divide(price, 8, RoundingMode.HALF_UP);
        String orderId = "ORD-" + UUID.randomUUID().toString().replace("-", "").substring(0, 12).toUpperCase();
        long now = System.currentTimeMillis();
        jdbc.update("""
                INSERT INTO investment_orders
                    (id, idempotency_key, user_id, account_id, symbol, amount, price, quantity, currency, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, orderId, key, userId, target, sym, value, price, quantity, from.currency(), now);
        upsertHolding(target, sym, quantity, value);
        return new BuyResult(orderId, sym, value, from.currency(), price, quantity,
                transfer.senderNewBalance(), false);
    }

    /** Holdings grouped per account, valued at current prices, plus a combined total. */
    public List<AccountPortfolio> portfolio(String userId) {
        users.resolve(userId);
        List<AccountRow> accounts = bankStore.accounts(userId);
        List<AccountPortfolio> result = new ArrayList<>();
        for (AccountRow account : accounts) {
            List<Holding> holdings = holdings(account.accountId());
            if (holdings.isEmpty() && !"INVESTMENT".equals(account.type()) && !kids.isKidsAccount(account.accountId())) {
                continue;
            }
            BigDecimal invested = holdings.stream().map(Holding::invested).reduce(BigDecimal.ZERO, BigDecimal::add);
            BigDecimal current = holdings.stream().map(Holding::currentValue).reduce(BigDecimal.ZERO, BigDecimal::add);
            String owner = kids.isKidsAccount(account.accountId())
                    ? kids.get(account.accountId()).map(k -> k.childName()).orElse("kid") : "me";
            result.add(new AccountPortfolio(account.accountId(), account.name(), owner, account.balance(),
                    account.currency(), holdings, invested, current, current.subtract(invested)));
        }
        return result;
    }

    public List<Holding> holdings(String accountId) {
        return jdbc.query("""
                SELECT account_id, symbol, quantity, invested FROM holdings WHERE account_id = ?
                """, (rs, rowNum) -> {
                    String symbol = rs.getString("symbol");
                    BigDecimal quantity = rs.getBigDecimal("quantity");
                    BigDecimal invested = rs.getBigDecimal("invested");
                    BigDecimal price = instruments.price(symbol);
                    BigDecimal currentValue = quantity.multiply(price).setScale(2, RoundingMode.HALF_UP);
                    BigDecimal avgPrice = quantity.signum() == 0 ? BigDecimal.ZERO
                            : invested.divide(quantity, 4, RoundingMode.HALF_UP);
                    return new Holding(rs.getString("account_id"), symbol, quantity, avgPrice, invested,
                            currentValue, currentValue.subtract(invested));
                }, accountId).stream()
                .sorted(Comparator.comparing(Holding::symbol))
                .toList();
    }

    public List<OrderRow> orders(String userId, int limit) {
        int max = limit <= 0 ? 50 : Math.min(limit, 200);
        return jdbc.query("""
                SELECT id, user_id, account_id, symbol, amount, price, quantity, currency, created_at
                FROM investment_orders WHERE user_id = ? ORDER BY created_at DESC LIMIT ?
                """, (rs, rowNum) -> new OrderRow(rs.getString("id"), rs.getString("user_id"),
                        rs.getString("account_id"), rs.getString("symbol"), rs.getBigDecimal("amount"),
                        rs.getBigDecimal("price"), rs.getBigDecimal("quantity"), rs.getString("currency"),
                        rs.getLong("created_at")), userId, max);
    }

    public Optional<BuyResult> findOrder(String idempotencyKey) {
        return jdbc.query("""
                SELECT id, symbol, amount, currency, price, quantity, created_at FROM investment_orders
                WHERE idempotency_key = ?
                """, (rs, rowNum) -> new BuyResult(rs.getString("id"), rs.getString("symbol"),
                        rs.getBigDecimal("amount"), rs.getString("currency"), rs.getBigDecimal("price"),
                        rs.getBigDecimal("quantity"), BigDecimal.ZERO, true), idempotencyKey)
                .stream().findFirst();
    }

    private String resolveTarget(String userId, String targetAccountId) {
        if (targetAccountId == null || targetAccountId.isBlank()) {
            return bankStore.accounts(userId).stream()
                    .filter(a -> "INVESTMENT".equals(a.type()))
                    .map(AccountRow::accountId)
                    .findFirst()
                    .orElseThrow(() -> new ResponseStatusException(HttpStatus.BAD_REQUEST,
                            "No target account given and no INVESTMENT account found"));
        }
        AccountRow row = bankStore.account(targetAccountId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.BAD_REQUEST, "Target account not found"));
        if (!row.userId().equals(userId)) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN, "Target account belongs to another user");
        }
        return row.accountId();
    }

    private void upsertHolding(String accountId, String symbol, BigDecimal quantity, BigDecimal amount) {
        List<BigDecimal[]> rows = jdbc.query(
                "SELECT quantity, invested FROM holdings WHERE account_id = ? AND symbol = ?",
                (rs, rowNum) -> new BigDecimal[] { rs.getBigDecimal("quantity"), rs.getBigDecimal("invested") },
                accountId, symbol);
        if (rows.isEmpty()) {
            jdbc.update("INSERT INTO holdings (account_id, symbol, quantity, invested) VALUES (?, ?, ?, ?)",
                    accountId, symbol, quantity, amount);
        } else {
            BigDecimal newQuantity = rows.get(0)[0].add(quantity);
            BigDecimal newInvested = rows.get(0)[1].add(amount);
            jdbc.update("UPDATE holdings SET quantity = ?, invested = ? WHERE account_id = ? AND symbol = ?",
                    newQuantity, newInvested, accountId, symbol);
        }
    }

    /** Combined family view: own portfolios plus every kids account portfolio. */
    public Map<String, Object> familySummary(String userId) {
        List<AccountPortfolio> portfolios = portfolio(userId);
        BigDecimal invested = portfolios.stream().map(AccountPortfolio::totalInvested)
                .reduce(BigDecimal.ZERO, BigDecimal::add);
        BigDecimal value = portfolios.stream().map(AccountPortfolio::totalValue)
                .reduce(BigDecimal.ZERO, BigDecimal::add);
        Map<String, Object> summary = new LinkedHashMap<>();
        summary.put("userId", userId);
        summary.put("accounts", portfolios.size());
        summary.put("totalInvested", invested.setScale(2, RoundingMode.HALF_UP).toPlainString());
        summary.put("totalValue", value.setScale(2, RoundingMode.HALF_UP).toPlainString());
        summary.put("totalProfitLoss", value.subtract(invested).setScale(2, RoundingMode.HALF_UP).toPlainString());
        return summary;
    }
}
