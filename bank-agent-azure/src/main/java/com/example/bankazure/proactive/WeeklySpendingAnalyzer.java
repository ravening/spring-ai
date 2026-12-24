package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.LinkedHashMap;
import java.util.Map;

import com.example.bankazure.proactive.AnalysisPeriods.Period;
import com.example.bankazure.proactive.SpendingAnalysis.MoneyTotal;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

@Component
public class WeeklySpendingAnalyzer implements Analyzer, CalendarScheduled {

    private final SpendingAnalysisService spending;
    private final AnalysisPeriods periods;
    private final int minimumJunkCount;
    private final double minimumJunkSharePct;

    public WeeklySpendingAnalyzer(
            SpendingAnalysisService spending,
            AnalysisPeriods periods,
            @Value("${bank.proactive.weekly.minimum-junk-count:3}") int minimumJunkCount,
            @Value("${bank.proactive.weekly.minimum-junk-share-pct:20}") double minimumJunkSharePct) {
        this.spending = spending;
        this.periods = periods;
        this.minimumJunkCount = Math.max(1, minimumJunkCount);
        this.minimumJunkSharePct = Math.max(0.0, minimumJunkSharePct);
    }

    @Override
    public String type() {
        return "WEEKLY_SPENDING";
    }

    @Override
    public String category() {
        return "weekly";
    }

    @Override
    public AnalysisCadence cadence() {
        return AnalysisCadence.WEEKLY;
    }

    @Override
    public Insight analyze(String userId) {
        Period period = periods.previous(userId, cadence());
        SpendingAnalysis analysis = spending.analyze(userId, period.start(), period.end());
        MoneyTotal junk = analysis.group(SpendingGroup.JUNK_FOOD);
        MoneyTotal groceries = analysis.group(SpendingGroup.GROCERIES);
        MoneyTotal health = analysis.group(SpendingGroup.HEALTH);
        boolean noKnownActivity = analysis.transactionCount() == 0
                || analysis.transactionCount() == analysis.unknownCount();

        StringBuilder body = new StringBuilder("**Weekly spending digest for ").append(period.key())
                .append("**\n").append(period.start()).append(" to ").append(period.end()).append("\n\n");
        SpendingInsightSupport.appendGroup(body, "Fast food and junk food", junk);
        SpendingInsightSupport.appendGroup(body, "Groceries", groceries);
        SpendingInsightSupport.appendGroup(body, "Health", health);
        SpendingInsightSupport.appendGroup(body, "Restaurants", analysis.group(SpendingGroup.RESTAURANTS));
        SpendingInsightSupport.appendGroup(body, "Hotels", analysis.group(SpendingGroup.HOTELS));
        SpendingInsightSupport.appendGroup(body, "Other discretionary", analysis.group(SpendingGroup.DISCRETIONARY));
        SpendingInsightSupport.appendGroup(body, "Necessities", analysis.group(SpendingGroup.NECESSITIES));
        SpendingInsightSupport.appendUnknown(body, analysis);

        if (analysis.transactionCount() == 0) {
            body.append("\nNo settled spending was found for this week.\n");
        } else {
            if (groceries.count() > 0) {
                body.append("\nYour grocery trips can support meals at home and everyday wellbeing. ")
                        .append("It is worth noticing what is working well as well as what could change.\n");
            }
            if (health.count() > 0) {
                body.append("You also made room for health purchases this week—a positive step for your future goals.\n");
            }
            if (junkNudge(analysis, junk)) {
                body.append("\nFast food and junk food made up a notable share of this week's spending. ")
                        .append("Consider redirecting a small, comfortable amount toward savings, health, ")
                        .append("or another goal that matters to you.\n");
            }
        }

        Map<String, Object> detail = new LinkedHashMap<>(SpendingInsightSupport.detail(analysis));
        detail.put("start", period.start().toString());
        detail.put("end", period.end().toString());
        detail.put("junkNudge", junkNudge(analysis, junk));
        detail.put("suppressNotification", noKnownActivity);
        String title = noKnownActivity ? "No classified spending for " + period.key()
                : "Weekly spending digest " + period.key();
        return new Insight(type(), category(), title, body.toString(), detail, period.key());
    }

    private boolean junkNudge(SpendingAnalysis analysis, MoneyTotal junk) {
        if (junk.count() < minimumJunkCount) {
            return false;
        }
        for (Map.Entry<String, BigDecimal> entry : analysis.totalByCurrency().entrySet()) {
            BigDecimal total = entry.getValue();
            if (total.signum() == 0) {
                continue;
            }
            BigDecimal junkAmount = junk.amountsByCurrency().getOrDefault(entry.getKey(), BigDecimal.ZERO);
            BigDecimal share = junkAmount.multiply(BigDecimal.valueOf(100))
                    .divide(total, 4, RoundingMode.HALF_UP);
            if (share.doubleValue() >= minimumJunkSharePct) {
                return true;
            }
        }
        return false;
    }
}
