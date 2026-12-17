package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.LinkedHashMap;
import java.util.Map;

import com.example.bankazure.data.BankData;
import com.example.bankazure.data.IncomeSummary;
import com.example.bankazure.data.SpendingSummary;
import org.springframework.stereotype.Component;

/**
 * Monthly insight (1st of the month): income vs. spending and a concrete suggestion —
 * start/raise a monthly SIP, or plan a one-time lumpsum at year end.
 */
@Component
public class MonthlyInsightAnalyzer implements Analyzer {

    private final BankData bankData;

    public MonthlyInsightAnalyzer(BankData bankData) {
        this.bankData = bankData;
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
    public Insight analyze(String userId) {
        YearMonth month = YearMonth.now().minusMonths(1);
        IncomeSummary income = bankData.incomeSummary(userId, month, null);
        SpendingSummary spending = bankData.spendingSummary(userId, month, null);
        BigDecimal surplus = income.total().subtract(spending.total()).setScale(2, RoundingMode.HALF_UP);
        boolean yearEnd = month.getMonthValue() >= 10;

        StringBuilder body = new StringBuilder();
        body.append("**Monthly money insight for ").append(month).append("**\n\n");
        body.append("- Income: **").append(income.total().toPlainString()).append(' ').append(income.currency())
                .append("** (").append(income.transactionCount()).append(" payments)\n");
        body.append("- Spending: **").append(spending.total().toPlainString()).append(' ').append(spending.currency())
                .append("** (").append(spending.transactionCount()).append(" transactions)\n");
        body.append("- Surplus: **").append(surplus.toPlainString()).append(' ').append(income.currency())
                .append("**\n\n");
        if (surplus.signum() > 0) {
            BigDecimal suggestedSip = surplus.divide(BigDecimal.valueOf(2), 0, RoundingMode.HALF_UP)
                    .max(BigDecimal.valueOf(50));
            body.append("You saved **").append(surplus.toPlainString()).append(' ').append(income.currency())
                    .append("** last month. Suggestion: put about **").append(suggestedSip.toPlainString())
                    .append(" ").append(income.currency()).append("** into a monthly SIP (e.g. a diversified ETF) ")
                    .append("and keep the rest as buffer.\n");
            if (yearEnd) {
                body.append("\nIt is also a good time for a one-time lumpsum from your savings into the ")
                        .append("same or another instrument before the year ends.\n");
            }
        } else {
            body.append("Last month spending met or exceeded income — no room for a SIP right now. ")
                    .append("Focus on the top spending category first; the daily spending check will flag it.\n");
        }

        Map<String, Object> detail = new LinkedHashMap<>();
        detail.put("month", month.toString());
        detail.put("income", income.total().toPlainString());
        detail.put("spending", spending.total().toPlainString());
        detail.put("surplus", surplus.toPlainString());
        detail.put("currency", income.currency());
        return new Insight(type(), category(), "Monthly insight " + month + ": surplus " + surplus.toPlainString()
                + " " + income.currency(), body.toString(), detail, month.toString());
    }
}
