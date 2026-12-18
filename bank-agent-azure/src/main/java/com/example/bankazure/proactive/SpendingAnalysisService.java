package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import com.example.bankazure.data.BankTransaction;
import com.example.bankazure.data.TransactionSource;
import org.springframework.stereotype.Service;

@Service
public class SpendingAnalysisService {

    private final TransactionSource transactions;
    private final TransactionClassificationService classifier;

    public SpendingAnalysisService(TransactionSource transactions, TransactionClassificationService classifier) {
        this.transactions = transactions;
        this.classifier = classifier;
    }

    public SpendingAnalysis analyze(String userId, LocalDate from, LocalDate to) {
        List<BankTransaction> source = transactions.transactionsBetween(userId, from, to);
        List<ClassifiedTransaction> classified = classifier.classify(userId, source);
        Map<String, Accumulator> groups = new LinkedHashMap<>();
        Map<String, Accumulator> categories = new LinkedHashMap<>();
        Map<String, BigDecimal> totals = new LinkedHashMap<>();
        Map<String, BigDecimal> unknown = new LinkedHashMap<>();
        int count = 0;
        int unknownCount = 0;

        for (ClassifiedTransaction item : classified) {
            if (!item.included()) {
                continue;
            }
            BankTransaction transaction = item.transaction();
            BigDecimal amount = transaction.amount().abs().setScale(2, RoundingMode.HALF_UP);
            String currency = transaction.currency();
            count++;
            totals.merge(currency, amount, BigDecimal::add);
            groups.computeIfAbsent(item.group().name(), ignored -> new Accumulator()).add(currency, amount);
            categories.computeIfAbsent(item.category().name(), ignored -> new Accumulator()).add(currency, amount);
            if (item.group() == SpendingGroup.UNKNOWN) {
                unknownCount++;
                unknown.merge(currency, amount, BigDecimal::add);
            }
        }

        return new SpendingAnalysis(
                finish(groups), finish(categories), money(totals), count, unknownCount,
                money(unknown), List.copyOf(classified));
    }

    private static Map<String, SpendingAnalysis.MoneyTotal> finish(Map<String, Accumulator> input) {
        Map<String, SpendingAnalysis.MoneyTotal> result = new LinkedHashMap<>();
        input.forEach((key, value) -> result.put(key,
                new SpendingAnalysis.MoneyTotal(value.count, money(value.amounts))));
        return Map.copyOf(result);
    }

    private static Map<String, BigDecimal> money(Map<String, BigDecimal> input) {
        Map<String, BigDecimal> result = new LinkedHashMap<>();
        input.forEach((currency, amount) -> result.put(currency, amount.setScale(2, RoundingMode.HALF_UP)));
        return Map.copyOf(result);
    }

    private static final class Accumulator {
        private int count;
        private final Map<String, BigDecimal> amounts = new LinkedHashMap<>();

        private void add(String currency, BigDecimal amount) {
            count++;
            amounts.merge(currency, amount, BigDecimal::add);
        }
    }
}
