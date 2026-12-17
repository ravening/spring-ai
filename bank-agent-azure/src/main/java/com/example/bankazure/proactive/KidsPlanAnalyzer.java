package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.temporal.WeekFields;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

import com.example.bankazure.kids.KidsAccount;
import com.example.bankazure.kids.KidsAccountService;
import com.example.bankazure.kids.KidsAccountService.ProjectionPoint;
import org.springframework.stereotype.Component;

/**
 * Weekly kids-plan insight: for every minor, project how a monthly amount compounds
 * until they turn 18 (chart points in the detail), and suggest dividend-friendly
 * instruments for the long horizon.
 */
@Component
public class KidsPlanAnalyzer implements Analyzer {

    private final KidsAccountService kids;

    public KidsPlanAnalyzer(KidsAccountService kids) {
        this.kids = kids;
    }

    @Override
    public String type() {
        return "KIDS";
    }

    @Override
    public String category() {
        return "kids";
    }

    @Override
    public Insight analyze(String userId) {
        List<KidsAccount> accounts = kids.listForParent(userId);
        LocalDate today = LocalDate.now();
        StringBuilder body = new StringBuilder("**Investing for your kids**\n\n");
        List<Map<String, Object>> chart = new ArrayList<>();
        if (accounts.isEmpty()) {
            body.append("You have no custodial kids account yet. Open one from the Kids tab — it stays ")
                    .append("parent-controlled until your child turns 18.\n");
        }
        for (KidsAccount account : accounts) {
            int yearsLeft = Math.max(1, 18 - account.age(today));
            List<ProjectionPoint> points = kids.projection(BigDecimal.valueOf(100), yearsLeft, 7.0);
            ProjectionPoint finalPoint = points.get(points.size() - 1);
            body.append("- ").append(account.childName()).append(" (").append(account.age(today))
                    .append(" years, account ").append(account.accountId()).append(", balance ")
                    .append(account.balance().setScale(2, RoundingMode.HALF_UP).toPlainString()).append(' ')
                    .append(account.currency()).append(")\n");
            body.append("  Investing **100 ").append(account.currency()).append("/month** at 7%/year could grow to about **")
                    .append(finalPoint.value().setScale(2, RoundingMode.HALF_UP).toPlainString())
                    .append(" by age 18** (").append(yearsLeft).append(" years).\n");
            Map<String, Object> series = new LinkedHashMap<>();
            series.put("child", account.childName());
            series.put("years", points.stream().map(p -> Map.of("year", p.year(), "value", p.value().toPlainString())).toList());
            chart.add(series);
        }
        body.append("\nFor a long horizon like this, dividend-paying stocks or a DAX ETF (e.g. **EXS1**) ")
                .append("reinvesting dividends can compound nicely — the chart above shows the effect.\n");

        Map<String, Object> detail = new LinkedHashMap<>();
        detail.put("accounts", accounts.size());
        detail.put("chart", chart);
        LocalDate now = LocalDate.now();
        String period = now.getYear() + "-W" + String.format(Locale.ROOT, "%02d",
                now.get(WeekFields.of(Locale.ROOT).weekOfYear()));
        return new Insight(type(), category(), "Kids investment plan update", body.toString(), detail, period);
    }
}
