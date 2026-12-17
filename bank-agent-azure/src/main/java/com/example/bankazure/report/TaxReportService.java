package com.example.bankazure.report;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.Year;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import com.example.bankazure.bank.BankStore;
import com.example.bankazure.data.BankData;
import com.example.bankazure.data.BankTransaction;
import com.example.bankazure.invest.InvestmentService;
import com.example.bankazure.invest.InvestmentService.AccountPortfolio;
import com.example.bankazure.invest.InvestmentService.Holding;
import com.example.bankazure.invest.InvestmentService.OrderRow;
import com.example.bankazure.kids.KidsAccount;
import com.example.bankazure.kids.KidsAccountService;
import com.example.bankazure.users.UserDirectory;
import jakarta.annotation.PostConstruct;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

/**
 * Builds yearly tax-purpose summaries as CSV or PDF (dependency-free writer).
 * Scopes: 'bank' (regular account income/spending), 'invest' (holdings, orders,
 * unrealized gains) and 'kids' (custodial accounts and their investments). Files are
 * stored in H2 so both the local and the Azure module behave identically.
 */
@Service
public class TaxReportService {

    public record ReportRow(String id, String userId, String filename, String format, String scope,
            int year, long sizeBytes, long createdAt) {
    }

    private final JdbcTemplate jdbc;
    private final BankData bankData;
    private final BankStore bankStore;
    private final InvestmentService investments;
    private final KidsAccountService kids;
    private final UserDirectory users;

    public TaxReportService(JdbcTemplate jdbc, BankData bankData, BankStore bankStore,
            InvestmentService investments, KidsAccountService kids, UserDirectory users) {
        this.jdbc = jdbc;
        this.bankData = bankData;
        this.bankStore = bankStore;
        this.investments = investments;
        this.kids = kids;
        this.users = users;
    }

    @PostConstruct
    void createTables() {
        jdbc.execute("""
                CREATE TABLE IF NOT EXISTS generated_reports (
                    id VARCHAR(64) PRIMARY KEY,
                    user_id VARCHAR(64) NOT NULL,
                    filename VARCHAR(200) NOT NULL,
                    format VARCHAR(8) NOT NULL,
                    scope VARCHAR(16) NOT NULL,
                    report_year INT NOT NULL,
                    content_type VARCHAR(64) NOT NULL,
                    content BLOB NOT NULL,
                    created_at BIGINT NOT NULL
                )
                """);
        jdbc.execute("CREATE INDEX IF NOT EXISTS idx_reports_user ON generated_reports (user_id, created_at)");
    }

    public ReportRow generate(String userId, int year, String format, String scope) {
        users.resolve(userId);
        String fmt = format == null || format.isBlank() ? "csv" : format.trim().toLowerCase(java.util.Locale.ROOT);
        if (!fmt.equals("csv") && !fmt.equals("pdf")) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "format must be csv or pdf");
        }
        String sc = scope == null || scope.isBlank() ? "all" : scope.trim().toLowerCase(java.util.Locale.ROOT);
        if (!List.of("bank", "invest", "kids", "all").contains(sc)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "scope must be bank, invest, kids or all");
        }
        int y = year <= 0 ? Year.now().getValue() : year;

        List<String> lines = buildLines(userId, y, sc);
        byte[] content = fmt.equals("pdf")
                ? SimplePdfWriter.write("Tax summary " + y + " (" + sc + ")", lines)
                : String.join("\n", lines).getBytes(java.nio.charset.StandardCharsets.UTF_8);
        String filename = "tax-summary-" + y + "-" + sc + "." + fmt;
        String contentType = fmt.equals("pdf") ? "application/pdf" : "text/csv";

        String id = UUID.randomUUID().toString();
        long now = System.currentTimeMillis();
        jdbc.update("""
                INSERT INTO generated_reports (id, user_id, filename, format, scope, report_year, content_type, content, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, id, userId, filename, fmt, sc, y, contentType, content, now);
        return new ReportRow(id, userId, filename, fmt, sc, y, content.length, now);
    }

    public List<ReportRow> list(String userId) {
        users.resolve(userId);
        return jdbc.query("""
                SELECT id, user_id, filename, format, scope, report_year, OCTET_LENGTH(content), created_at
                FROM generated_reports WHERE user_id = ? ORDER BY created_at DESC LIMIT 50
                """, (rs, rowNum) -> new ReportRow(rs.getString("id"), rs.getString("user_id"),
                rs.getString("filename"), rs.getString("format"), rs.getString("scope"), rs.getInt("report_year"),
                rs.getLong(7), rs.getLong("created_at")), userId);
    }

    public record ReportFile(ReportRow meta, byte[] content, String contentType) {
    }

    public ReportFile load(String userId, String reportId) {
        users.resolve(userId);
        return jdbc.query("""
                SELECT id, user_id, filename, format, scope, report_year, content_type, content, created_at
                FROM generated_reports WHERE id = ? AND user_id = ?
                """, (rs, rowNum) -> new ReportFile(
                        new ReportRow(rs.getString("id"), rs.getString("user_id"), rs.getString("filename"),
                                rs.getString("format"), rs.getString("scope"), rs.getInt("report_year"),
                                rs.getBytes("content").length, rs.getLong("created_at")),
                        rs.getBytes("content"), rs.getString("content_type")), reportId, userId)
                .stream().findFirst()
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Report not found"));
    }

    private List<String> buildLines(String userId, int year, String scope) {
        LocalDate from = LocalDate.of(year, 1, 1);
        LocalDate to = LocalDate.of(year, 12, 31);
        List<String> lines = new ArrayList<>();
        lines.add("Tax summary " + year + " for user " + userId + " (scope: " + scope + ")");
        lines.add("Generated at " + LocalDate.now());
        lines.add("");

        if (scope.equals("bank") || scope.equals("all")) {
            lines.add("SECTION,Regular bank account");
            BigDecimal income = BigDecimal.ZERO;
            BigDecimal spending = BigDecimal.ZERO;
            Map<String, BigDecimal> byCategory = new LinkedHashMap<>();
            for (BankTransaction txn : bankData.transactions(userId, null, from, to, null, 100)) {
                if (txn.isIncome()) {
                    income = income.add(txn.amount());
                } else if (txn.isSpending()) {
                    spending = spending.add(txn.amount().abs());
                    byCategory.merge(txn.category(), txn.amount().abs(), BigDecimal::add);
                }
            }
            lines.add("Total income," + money(income));
            lines.add("Total spending," + money(spending));
            lines.add("Net," + money(income.subtract(spending)));
            for (Map.Entry<String, BigDecimal> entry : byCategory.entrySet()) {
                lines.add("Spending " + entry.getKey() + "," + money(entry.getValue()));
            }
            lines.add("");
        }

        if (scope.equals("invest") || scope.equals("kids") || scope.equals("all")) {
            lines.add("SECTION,Investments");
            for (AccountPortfolio portfolio : investments.portfolio(userId)) {
                String owner = portfolio.owner();
                if (scope.equals("kids") && "me".equals(owner)) {
                    continue;
                }
                if (scope.equals("invest") && !"me".equals(owner)) {
                    continue;
                }
                lines.add("Account," + portfolio.accountId() + " (owner: " + owner + ")");
                for (Holding holding : portfolio.holdings()) {
                    lines.add("Holding," + holding.symbol() + ",qty " + holding.quantity().stripTrailingZeros().toPlainString()
                            + ",invested " + money(holding.invested()) + ",value " + money(holding.currentValue())
                            + ",unrealized P/L " + money(holding.profitLoss()));
                }
                lines.add("Account total,invested " + money(portfolio.totalInvested())
                        + ",value " + money(portfolio.totalValue())
                        + ",P/L " + money(portfolio.totalProfitLoss()));
            }
            lines.add("Orders in " + year + ":");
            for (OrderRow order : investments.orders(userId, 200)) {
                if (LocalDate.ofEpochDay(order.createdAt() / 86_400_000L).getYear() == year) {
                    lines.add("Order," + order.id() + "," + order.symbol() + "," + money(order.amount())
                            + " " + order.currency() + " @ " + order.price().toPlainString());
                }
            }
            lines.add("");
        }

        if (scope.equals("kids") || scope.equals("all")) {
            lines.add("SECTION,Kids accounts");
            for (KidsAccount account : kids.listForParent(userId)) {
                lines.add("KidsAccount," + account.accountId() + "," + account.childName()
                        + ",balance " + money(account.balance()) + " " + account.currency()
                        + (account.adult() ? ",adult" : ",minor (parent-controlled)"));
            }
            lines.add("");
        }

        lines.add("Note,Demo data: no real tax advice. Export generated for tax-summary purposes.");
        return lines;
    }

    private static String money(BigDecimal value) {
        return value.setScale(2, RoundingMode.HALF_UP).toPlainString();
    }
}
