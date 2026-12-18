package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.stream.Collectors;

import com.example.bankazure.proactive.SpendingAnalysis.MoneyTotal;

final class SpendingInsightSupport {

    private SpendingInsightSupport() {
    }

    static void appendGroup(StringBuilder body, String label, MoneyTotal total) {
        if (total == null || total.count() == 0) {
            return;
        }
        body.append("- ").append(label).append(": **").append(amounts(total.amountsByCurrency()))
                .append("** across ").append(total.count()).append(" transactions\n");
    }

    static void appendUnknown(StringBuilder body, SpendingAnalysis analysis) {
        if (analysis.unknownCount() == 0) {
            return;
        }
        body.append("- Unclassified: ").append(analysis.unknownCount()).append(" transactions totaling ")
                .append(amounts(analysis.unknownByCurrency()))
                .append("; these are excluded from category comparisons\n");
    }

    static Map<String, Object> detail(SpendingAnalysis analysis) {
        Map<String, Object> detail = new LinkedHashMap<>();
        detail.put("transactionCount", analysis.transactionCount());
        detail.put("totalByCurrency", analysis.totalByCurrency());
        detail.put("unknownCount", analysis.unknownCount());
        detail.put("unknownByCurrency", analysis.unknownByCurrency());
        detail.put("groups", totals(analysis.byGroup()));
        detail.put("categories", totals(analysis.byCategory()));
        return detail;
    }

    static String amounts(Map<String, BigDecimal> amounts) {
        if (amounts.isEmpty()) {
            return "0.00";
        }
        return amounts.entrySet().stream()
                .map(entry -> money(entry.getValue()) + " " + entry.getKey())
                .collect(Collectors.joining(", "));
    }

    static String money(BigDecimal amount) {
        return amount.setScale(2, RoundingMode.HALF_UP).toPlainString();
    }

    private static Map<String, Object> totals(Map<String, MoneyTotal> input) {
        Map<String, Object> result = new LinkedHashMap<>();
        input.forEach((key, value) -> {
            Map<String, Object> total = new LinkedHashMap<>();
            total.put("count", value.count());
            total.put("amountsByCurrency", value.amountsByCurrency());
            result.put(key, total);
        });
        return result;
    }
}
