package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.util.List;
import java.util.Map;

public record SpendingAnalysis(
        Map<String, MoneyTotal> byGroup,
        Map<String, MoneyTotal> byCategory,
        Map<String, BigDecimal> totalByCurrency,
        int transactionCount,
        int unknownCount,
        Map<String, BigDecimal> unknownByCurrency,
        List<ClassifiedTransaction> transactions) {

    public record MoneyTotal(int count, Map<String, BigDecimal> amountsByCurrency) {
    }

    public MoneyTotal group(SpendingGroup group) {
        return byGroup.getOrDefault(group.name(), new MoneyTotal(0, Map.of()));
    }

    public BigDecimal totalForCurrency(String currency) {
        return totalByCurrency.getOrDefault(currency, BigDecimal.ZERO.setScale(2));
    }

    public BigDecimal groupTotal(SpendingGroup group, String currency) {
        return group(group).amountsByCurrency().getOrDefault(currency, BigDecimal.ZERO.setScale(2));
    }

    public int transactionCountForCurrency(String currency) {
        return (int) transactions.stream()
                .filter(item -> item.included() && currency.equals(item.transaction().currency()))
                .count();
    }
}
