package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.YearMonth;
import java.util.LinkedHashMap;
import java.util.Map;

import com.example.bankazure.data.BankData;
import com.example.bankazure.data.IncomeSummary;
import com.example.bankazure.proactive.AnalysisPeriods.Period;
import org.springframework.stereotype.Component;

@Component
public class MonthlyInsightAnalyzer implements Analyzer, CalendarScheduled {

    private final BankData bankData;
    private final SpendingAnalysisService spendingAnalysis;
    private final AnalysisPeriods periods;

    public MonthlyInsightAnalyzer(BankData bankData, SpendingAnalysisService spendingAnalysis,
            AnalysisPeriods periods) {
        this.bankData = bankData;
        this.spendingAnalysis = spendingAnalysis;
        this.periods = periods;
    }

    @Override
    public String type() {
        return "MONTHLY";
    }

    @Override
    public String category() {
        return "monthly";
    }

    @Override
    public AnalysisCadence cadence() {
        return AnalysisCadence.MONTHLY;
    }

    @Override
    public Insight analyze(String userId) {
        Period period = periods.previous(userId, cadence());
        YearMonth month = YearMonth.from(period.start());
        IncomeSummary income = bankData.incomeSummary(userId, month, null);
        SpendingAnalysis spending = spendingAnalysis.analyze(userId, period.start(), period.end());
        BigDecimal spent = spending.totalForCurrency(income.currency());
        BigDecimal surplus = income.total().subtract(spent).setScale(2, RoundingMode.HALF_UP);
        boolean yearEnd = month.getMonthValue() >= 10;

        StringBuilder body = new StringBuilder();
        body.append("**Monthly money insight for ").append(month).append("**\n\n");
        body.append("- Income: **").append(income.total().toPlainString()).append(' ').append(income.currency())
                .append("** (").append(income.transactionCount()).append(" payments)\n");
        body.append("- Spending: **").append(SpendingInsightSupport.money(spent)).append(' ')
                .append(income.currency()).append("** across ")
                .append(spending.transactionCountForCurrency(income.currency())).append(" transactions\n");
        body.append("- Surplus in income currency: **").append(surplus.toPlainString()).append(' ')
                .append(income.currency()).append("**\n");
        SpendingInsightSupport.appendGroup(body, "Fast food and junk food", spending.group(SpendingGroup.JUNK_FOOD));
        SpendingInsightSupport.appendGroup(body, "Groceries", spending.group(SpendingGroup.GROCERIES));
        SpendingInsightSupport.appendGroup(body, "Health", spending.group(SpendingGroup.HEALTH));
        SpendingInsightSupport.appendGroup(body, "Restaurants", spending.group(SpendingGroup.RESTAURANTS));
        SpendingInsightSupport.appendGroup(body, "Hotels", spending.group(SpendingGroup.HOTELS));
        SpendingInsightSupport.appendUnknown(body, spending);

        Map<String, BigDecimal> otherCurrencies = new LinkedHashMap<>(spending.totalByCurrency());
        otherCurrencies.remove(income.currency());
        if (!otherCurrencies.isEmpty()) {
            body.append("- Other currency totals: ")
                    .append(SpendingInsightSupport.amounts(otherCurrencies)).append("\n");
        }
        if (surplus.signum() > 0) {
            BigDecimal suggestedSip = surplus.divide(BigDecimal.valueOf(2), 2, RoundingMode.HALF_UP);
            body.append("\nYou saved **").append(surplus.toPlainString()).append(' ').append(income.currency())
                    .append("** last month. As an educational example, consider putting about **")
                    .append(suggestedSip.toPlainString()).append(' ').append(income.currency())
                    .append("** into a monthly plan and keeping the rest as a buffer.\n");
            if (yearEnd) {
                body.append("\nYear-end is also a useful time to review whether a one-time contribution ")
                        .append("fits your emergency fund and long-term goals.\n");
            }
        } else {
            body.append("\nSpending met or exceeded income in the income currency. Review the category totals ")
                    .append("and choose one small, realistic change rather than aiming for perfection.\n");
        }

        Map<String, Object> detail = new LinkedHashMap<>(SpendingInsightSupport.detail(spending));
        detail.put("month", month.toString());
        detail.put("start", period.start().toString());
        detail.put("end", period.end().toString());
        detail.put("income", income.total().toPlainString());
        detail.put("spending", spent.toPlainString());
        detail.put("surplus", surplus.toPlainString());
        detail.put("currency", income.currency());
        return new Insight(type(), category(), "Monthly insight " + month + ": surplus " + surplus.toPlainString()
                + " " + income.currency(), body.toString(), detail, period.key());
    }
}
