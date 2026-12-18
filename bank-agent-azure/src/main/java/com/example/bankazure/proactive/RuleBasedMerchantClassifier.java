package com.example.bankazure.proactive;

import java.util.List;
import java.util.Locale;
import java.util.Optional;

import com.example.bankazure.data.BankTransaction;
import org.springframework.stereotype.Component;

@Component
public class RuleBasedMerchantClassifier {

    private static final List<String> JUNK_KEYWORDS = List.of(
            "pizza", "fries", "waffle", "beer", "burger", "fast food", "mcdonald", "kfc",
            "domino", "hot dog", "milkshake", "candy", "soda");

    private static final List<String> HEALTH_KEYWORDS = List.of(
            "fitness", "gym", "pharmacy", "apotheke", "doctor", "dr. med", "dental");

    public Optional<ClassifiedTransaction> classify(BankTransaction transaction) {
        String originalCategory = transaction.category() == null
                ? "" : transaction.category().trim().toUpperCase(Locale.ROOT);
        if (!transaction.isSpending() || originalCategory.equals("INCOME")
                || originalCategory.equals("TRANSFER")) {
            return Optional.of(result(transaction, MerchantCategory.TRANSFER,
                    SpendingGroup.EXCLUDED, 1.0));
        }

        String text = (String.valueOf(transaction.merchant()) + " "
                + String.valueOf(transaction.description())).toLowerCase(Locale.ROOT);
        if (JUNK_KEYWORDS.stream().anyMatch(text::contains)) {
            return Optional.of(result(transaction, MerchantCategory.FAST_FOOD, SpendingGroup.JUNK_FOOD, 0.99));
        }
        if (HEALTH_KEYWORDS.stream().anyMatch(text::contains)) {
            return Optional.of(result(transaction, MerchantCategory.HEALTH, SpendingGroup.HEALTH, 0.98));
        }

        return switch (originalCategory) {
            case "GROCERIES" -> Optional.of(result(transaction, MerchantCategory.GROCERY,
                    SpendingGroup.GROCERIES, 0.99));
            case "DINING" -> Optional.of(result(transaction, MerchantCategory.RESTAURANT,
                    SpendingGroup.RESTAURANTS, 0.95));
            case "HEALTH" -> Optional.of(result(transaction, MerchantCategory.HEALTH,
                    SpendingGroup.HEALTH, 0.99));
            case "HOTELS" -> Optional.of(result(transaction, MerchantCategory.HOTEL,
                    SpendingGroup.HOTELS, 0.98));
            case "TRANSPORT" -> Optional.of(result(transaction, MerchantCategory.TRANSPORT,
                    SpendingGroup.NECESSITIES, 0.95));
            case "UTILITIES" -> Optional.of(result(transaction, MerchantCategory.UTILITIES,
                    SpendingGroup.NECESSITIES, 0.99));
            case "ENTERTAINMENT" -> Optional.of(result(transaction, MerchantCategory.ENTERTAINMENT,
                    SpendingGroup.DISCRETIONARY, 0.95));
            case "SHOPPING" -> Optional.of(result(transaction, MerchantCategory.SHOPPING,
                    SpendingGroup.DISCRETIONARY, 0.95));
            case "SUBSCRIPTIONS" -> Optional.of(result(transaction, MerchantCategory.SUBSCRIPTION,
                    SpendingGroup.DISCRETIONARY, 0.95));
            default -> Optional.empty();
        };
    }

    private static ClassifiedTransaction result(BankTransaction transaction, MerchantCategory category,
            SpendingGroup group, double confidence) {
        return new ClassifiedTransaction(transaction, category, group, ClassificationSource.RULE, confidence);
    }
}
