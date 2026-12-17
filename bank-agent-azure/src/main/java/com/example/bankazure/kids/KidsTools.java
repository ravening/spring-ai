package com.example.bankazure.kids;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.util.List;

import com.example.bankazure.kids.KidsAccountService.ProjectionPoint;
import org.springframework.ai.tool.annotation.Tool;
import org.springframework.ai.tool.annotation.ToolParam;
import org.springframework.stereotype.Component;

/** Agent tools for custodial kids accounts and long-term compounding projections. */
@Component
public class KidsTools {

    private final KidsAccountService kids;

    public KidsTools(KidsAccountService kids) {
        this.kids = kids;
    }

    @Tool(name = "list_kids_accounts", description = "List the customer's custodial kids accounts (KITS) with child name, age, balance and whether the child is 18+. userId is injected automatically.")
    public String listKidsAccounts(
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        List<KidsAccount> accounts = kids.listForParent(userId);
        if (accounts.isEmpty()) {
            return "No kids accounts yet.";
        }
        StringBuilder sb = new StringBuilder("Kids accounts:\n");
        for (KidsAccount account : accounts) {
            sb.append("- ").append(account.accountId()).append(" | child=").append(account.childName())
                    .append(" | age=").append(account.age(LocalDate.now()))
                    .append(" | balance=").append(account.balance().setScale(2, RoundingMode.HALF_UP).toPlainString())
                    .append(' ').append(account.currency())
                    .append(account.adult() ? " | adult (parent control ended)" : " | parent-controlled until 18")
                    .append('\n');
        }
        return sb.toString().trim();
    }

    @Tool(name = "create_kids_account", description = "Open a custodial kids account for a child. Controlled by the parent until the child turns 18. userId is injected automatically.")
    public String createKidsAccount(
            @ToolParam(description = "Child's first name", required = true) String childName,
            @ToolParam(description = "Child's birth date, yyyy-MM-dd", required = true) String birthDate,
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        try {
            KidsAccount account = kids.createForUser(userId, childName, LocalDate.parse(birthDate.trim()));
            return "Opened kids account " + account.accountId() + " for " + account.childName()
                    + " (born " + account.birthDate() + "). Parent-controlled until 18.";
        } catch (Exception ex) {
            return "Could not open the kids account: " + ex.getMessage();
        }
    }

    @Tool(name = "kids_projection", description = """
            Show how a monthly investment for a child can compound over time: year-by-year
            projected value for a monthly amount at an assumed annual return (e.g. 7%).
            Use it to explain to parents how small monthly amounts grow for their kids.""")
    public String kidsProjection(
            @ToolParam(description = "Monthly amount, e.g. 100", required = true) String monthlyAmount,
            @ToolParam(description = "Years to project, e.g. 20", required = false) Integer years,
            @ToolParam(description = "Assumed annual return in percent, e.g. 7", required = false) Double annualReturnPct) {
        BigDecimal monthly = new BigDecimal(monthlyAmount.trim()).setScale(2, RoundingMode.HALF_UP);
        int horizon = years == null ? 20 : Math.max(1, Math.min(60, years));
        double rate = annualReturnPct == null ? 7.0 : annualReturnPct;
        List<ProjectionPoint> points = kids.projection(monthly, horizon, rate);
        StringBuilder sb = new StringBuilder("Projection: " + monthly.toPlainString() + "/month at "
                + rate + "% per year (compounded monthly):\n");
        for (ProjectionPoint point : points) {
            if (point.year() == 1 || point.year() % 5 == 0 || point.year() == horizon) {
                sb.append("- year ").append(point.year()).append(": ")
                        .append(point.value().setScale(2, RoundingMode.HALF_UP).toPlainString()).append('\n');
            }
        }
        BigDecimal total = points.get(points.size() - 1).value();
        BigDecimal contributed = monthly.multiply(BigDecimal.valueOf(horizon * 12L));
        sb.append("Total contributed: ").append(contributed.setScale(2, RoundingMode.HALF_UP).toPlainString())
                .append(" | projected value: ").append(total.setScale(2, RoundingMode.HALF_UP).toPlainString());
        return sb.toString().trim();
    }
}
