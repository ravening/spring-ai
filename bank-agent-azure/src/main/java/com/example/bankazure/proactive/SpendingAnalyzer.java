package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.LinkedHashMap;
import java.util.Map;

import com.example.bankazure.data.BankData;
import com.example.bankazure.data.SpendingSummary;
import org.springframework.stereotype.Component;

/** Daily spending check: this month vs. the trailing average, with an invest-surplus nudge. */
@Component
public class SpendingAnalyzer implements Analyzer {

    private final BankData bankData;

    public SpendingAnalyzer(BankData bankData) {
        this.bankData = bankData;
    }

    @Override
    public String type() {
        return "SPENDING";
    }

    @Override
    public String category() {
        return "spending";
    }

    @Override
    public Insight analyze(String userId) {
        YearMonth now = YearMonth.now();
        SpendingSummary current = bankData.spendingSummary(userId, now, null);
        BigDecimal previous = BigDecimal.ZERO;
        int months = 0;
        for (int m = 1; m <= 2; m++) {
            SpendingSummary summary = bankData.spendingSummary(userId, now.minusMonths(m), null);
            if (summary.transactionCount() > 0) {
                previous = previous.add(summary.total());
                months++;
            }
        }
        BigDecimal avg = months == 0 ? current.total() : previous.divide(BigDecimal.valueOf(months), 2, RoundingMode.HALF_UP);
        BigDecimal deltaPct = avg.signum() == 0 ? BigDecimal.ZERO
                : current.total().subtract(avg).divide(avg, 4, RoundingMode.HALF_UP)
                        .multiply(BigDecimal.valueOf(100)).setScale(1, RoundingMode.HALF_UP);
        String topCategory = current.byCategory().isEmpty() ? "-" : current.byCategory().keySet().iterator().next();
        BigDecimal topAmount = current.byCategory().getOrDefault(topCategory, BigDecimal.ZERO);

        String period = LocalDate.now().toString();
        boolean up = deltaPct.compareTo(BigDecimal.TEN) > 0;
        String title = up ? "Spending is up this month" : "Spending looks steady";
        StringBuilder body = new StringBuilder();
        body.append("**Spending check for ").append(now).append("**\n\n");
        body.append("- Spent so far this month: **").append(current.total().toPlainString()).append(' ')
                .append(current.currency()).append("** across ").append(current.transactionCount()).append(" transactions\n");
        body.append("- Average of the previous ").append(months).append(" months: ")
                .append(avg.toPlainString()).append(' ').append(current.currency()).append('\n');
        body.append("- Difference: ").append(deltaPct.signum() >= 0 ? "+" : "").append(deltaPct).append("%\n");
        body.append("- Top category: ").append(topCategory).append(" (").append(topAmount.toPlainString())
                .append(' ').append(current.currency()).append(")\n");
        if (up) {
            body.append("\nYou are spending more than your recent average. If this continues, consider moving ")
                    .append("the difference into your savings or an ETF instead of letting it sit in checking.\n");
        } else {
            body.append("\nGood control — spending is in line with (or below) your recent average. ")
                    .append("Any surplus is a good candidate for a monthly investment plan.\n");
        }

        Map<String, Object> detail = new LinkedHashMap<>();
        detail.put("month", now.toString());
        detail.put("spent", current.total().toPlainString());
        detail.put("average", avg.toPlainString());
        detail.put("deltaPct", deltaPct.toPlainString());
        detail.put("topCategory", topCategory);
        detail.put("currency", current.currency());
        return new Insight(type(), category(), title, body.toString(), detail, period);
    }
}
