package com.example.bankazure.proactive;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import com.example.bankazure.proactive.AnalysisPeriods.Period;
import com.example.bankazure.proactive.InvestmentOpportunityService.ProjectionResult;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

@Component
public class YearlySpendingAnalyzer implements Analyzer, CalendarScheduled {

    static final String DISCLAIMER = "Spending is not an investment loss. Projections are hypothetical, "
            + "use deterministic demo prices, exclude fees, taxes and dividends, and do not guarantee future returns.";

    private final SpendingAnalysisService spending;
    private final AnalysisPeriods periods;
    private final InvestmentOpportunityService opportunities;
    private final String projectionSymbol;

    public YearlySpendingAnalyzer(
            SpendingAnalysisService spending,
            AnalysisPeriods periods,
            InvestmentOpportunityService opportunities,
            @Value("${bank.proactive.yearly.projection-symbol:VWCE}") String projectionSymbol) {
        this.spending = spending;
        this.periods = periods;
        this.opportunities = opportunities;
        this.projectionSymbol = projectionSymbol;
    }

    @Override
    public String type() {
        return "YEARLY_SPENDING";
    }

    @Override
    public String category() {
        return "yearly";
    }

    @Override
    public AnalysisCadence cadence() {
        return AnalysisCadence.YEARLY;
    }

    @Override
    public Insight analyze(String userId) {
        Period period = periods.previous(userId, cadence());
        SpendingAnalysis analysis = spending.analyze(userId, period.start(), period.end());
        List<ProjectionResult> projections = opportunities.project(
                analysis, SpendingGroup.JUNK_FOOD, projectionSymbol, period.start(), period.end());
        boolean noKnownActivity = analysis.transactionCount() == 0
                || analysis.transactionCount() == analysis.unknownCount();

        StringBuilder body = new StringBuilder("**Yearly spending and opportunity summary for ")
                .append(period.key()).append("**\n\n");
        SpendingInsightSupport.appendGroup(body, "Fast food and junk food", analysis.group(SpendingGroup.JUNK_FOOD));
        SpendingInsightSupport.appendGroup(body, "Groceries", analysis.group(SpendingGroup.GROCERIES));
        SpendingInsightSupport.appendGroup(body, "Health", analysis.group(SpendingGroup.HEALTH));
        SpendingInsightSupport.appendGroup(body, "Restaurants", analysis.group(SpendingGroup.RESTAURANTS));
        SpendingInsightSupport.appendGroup(body, "Hotels", analysis.group(SpendingGroup.HOTELS));
        SpendingInsightSupport.appendGroup(body, "Other discretionary", analysis.group(SpendingGroup.DISCRETIONARY));
        SpendingInsightSupport.appendGroup(body, "Necessities", analysis.group(SpendingGroup.NECESSITIES));
        SpendingInsightSupport.appendUnknown(body, analysis);

        if (!projections.isEmpty()) {
            body.append("\n**Hypothetical investment comparison**\n");
            for (ProjectionResult projection : projections) {
                if (!projection.available()) {
                    body.append("- ").append(projection.currency()).append(": ")
                            .append(projection.reason()).append("\n");
                    continue;
                }
                body.append("- ").append(projection.symbol()).append(" in ").append(projection.currency())
                        .append(": relevant spending ")
                        .append(SpendingInsightSupport.money(projection.invested())).append(' ')
                        .append(projection.currency()).append("\n")
                        .append("  - January 1 lump sum: ")
                        .append(SpendingInsightSupport.money(projection.beginningOfYearValue())).append(' ')
                        .append(projection.currency()).append(" (")
                        .append(SpendingInsightSupport.money(projection.beginningOfYearGain())).append(", ")
                        .append(projection.beginningOfYearReturnPct().toPlainString()).append("%)\n")
                        .append("  - Invested on each purchase date: ")
                        .append(SpendingInsightSupport.money(projection.transactionDateValue())).append(' ')
                        .append(projection.currency()).append(" (")
                        .append(SpendingInsightSupport.money(projection.transactionDateGain())).append(", ")
                        .append(projection.transactionDateReturnPct().toPlainString()).append("%)\n");
            }
            body.append("\n").append(DISCLAIMER).append("\n");
        }
        if (analysis.transactionCount() == 0) {
            body.append("\nNo settled spending was found for this year.\n");
        } else if (!noKnownActivity) {
            body.append("\nUse this summary as inspiration rather than judgment. A small automatic saving ")
                    .append("or investment plan can turn future discretionary-spending changes into progress ")
                    .append("toward your own goals.\n");
        }

        Map<String, Object> detail = new LinkedHashMap<>(SpendingInsightSupport.detail(analysis));
        detail.put("year", period.key());
        detail.put("start", period.start().toString());
        detail.put("end", period.end().toString());
        detail.put("projectionSymbol", projectionSymbol);
        detail.put("projections", projectionDetails(projections));
        detail.put("disclaimer", DISCLAIMER);
        detail.put("suppressNotification", noKnownActivity);
        String title = noKnownActivity ? "No classified spending for " + period.key()
                : "Yearly spending and opportunity summary " + period.key();
        return new Insight(type(), category(), title, body.toString(), detail, period.key());
    }

    private static List<Map<String, Object>> projectionDetails(List<ProjectionResult> projections) {
        List<Map<String, Object>> result = new ArrayList<>();
        for (ProjectionResult projection : projections) {
            Map<String, Object> detail = new LinkedHashMap<>();
            detail.put("available", projection.available());
            detail.put("reason", projection.reason());
            detail.put("symbol", projection.symbol());
            detail.put("currency", projection.currency());
            if (projection.available()) {
                detail.put("invested", projection.invested());
                detail.put("startPrice", projection.startPrice());
                detail.put("endPrice", projection.endPrice());
                detail.put("beginningOfYearValue", projection.beginningOfYearValue());
                detail.put("beginningOfYearGain", projection.beginningOfYearGain());
                detail.put("beginningOfYearReturnPct", projection.beginningOfYearReturnPct());
                detail.put("transactionDateValue", projection.transactionDateValue());
                detail.put("transactionDateGain", projection.transactionDateGain());
                detail.put("transactionDateReturnPct", projection.transactionDateReturnPct());
            }
            result.add(detail);
        }
        return result;
    }
}
