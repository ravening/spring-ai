package com.example.bankazure.proactive;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.function.Function;
import java.util.stream.Collectors;

import com.example.bankazure.data.BankTransaction;
import com.example.bankazure.proactive.AiMerchantClassifier.Request;
import com.example.bankazure.proactive.AiMerchantClassifier.Result;
import com.example.bankazure.proactive.MerchantClassificationStore.CachedClassification;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

@Service
public class TransactionClassificationService {

    private static final Logger log = LoggerFactory.getLogger(TransactionClassificationService.class);

    private final RuleBasedMerchantClassifier rules;
    private final AiMerchantClassifier ai;
    private final MerchantClassificationStore store;
    private final MerchantClassificationProperties properties;
    private final ProactiveUserSettingsService settings;

    public TransactionClassificationService(
            RuleBasedMerchantClassifier rules,
            AiMerchantClassifier ai,
            MerchantClassificationStore store,
            MerchantClassificationProperties properties,
            ProactiveUserSettingsService settings) {
        this.rules = rules;
        this.ai = ai;
        this.store = store;
        this.properties = properties;
        this.settings = settings;
    }

    public List<ClassifiedTransaction> classify(String userId, List<BankTransaction> transactions) {
        boolean aiEnabled = properties.aiEnabled() && settings.settings(userId).aiClassificationEnabled();
        List<ClassifiedTransaction> results = new ArrayList<>(Collections.nCopies(transactions.size(), null));
        Map<String, List<Integer>> pending = new LinkedHashMap<>();
        Map<String, BankTransaction> pendingTransactions = new LinkedHashMap<>();

        for (int i = 0; i < transactions.size(); i++) {
            BankTransaction transaction = transactions.get(i);
            Optional<ClassifiedTransaction> rule = rules.classify(transaction);
            if (rule.isPresent()) {
                results.set(i, rule.get());
                continue;
            }
            String key = MerchantClassificationStore.key(transaction);
            Optional<CachedClassification> cached = store.find(userId, key);
            if (cached.isPresent()) {
                results.set(i, fromAi(transaction,
                        new Result(key, cached.get().category(), cached.get().group(), cached.get().confidence())));
            } else if (!aiEnabled) {
                results.set(i, unknown(transaction, ClassificationSource.RULE));
            } else {
                pending.computeIfAbsent(key, ignored -> new ArrayList<>()).add(i);
                pendingTransactions.putIfAbsent(key, transaction);
            }
        }

        List<String> keys = List.copyOf(pending.keySet());
        for (int start = 0; start < keys.size(); start += properties.maxBatchSize()) {
            List<String> batchKeys = keys.subList(start, Math.min(keys.size(), start + properties.maxBatchSize()));
            List<Request> requests = batchKeys.stream()
                    .map(key -> {
                        BankTransaction transaction = pendingTransactions.get(key);
                        return new Request(key, transaction.merchant(), transaction.description());
                    })
                    .toList();
            Map<String, Result> aiResults;
            try {
                aiResults = ai.classify(requests).stream()
                        .collect(Collectors.toMap(Result::id, Function.identity(), (first, second) -> first));
            } catch (Exception ex) {
                log.warn("AI merchant classification failed: {}", ex.getMessage());
                aiResults = Map.of();
            }
            for (String key : batchKeys) {
                BankTransaction transaction = pendingTransactions.get(key);
                Result result = aiResults.get(key);
                ClassifiedTransaction classification = fromAi(transaction, result);
                if (result != null) {
                    store.save(userId, key, new CachedClassification(
                            classification.category().name(), classification.group().name(), classification.confidence()));
                }
                for (int index : pending.get(key)) {
                    results.set(index, new ClassifiedTransaction(transactions.get(index),
                            classification.category(), classification.group(),
                            classification.source(), classification.confidence()));
                }
            }
        }

        for (int i = 0; i < results.size(); i++) {
            if (results.get(i) == null) {
                results.set(i, unknown(transactions.get(i), aiEnabled ? ClassificationSource.AI : ClassificationSource.RULE));
            }
        }
        return List.copyOf(results);
    }

    private ClassifiedTransaction fromAi(BankTransaction transaction, Result result) {
        if (result == null) {
            return unknown(transaction, ClassificationSource.AI);
        }
        double confidence = Double.isFinite(result.confidence())
                ? Math.max(0.0, Math.min(1.0, result.confidence())) : 0.0;
        MerchantCategory category = parse(MerchantCategory.class, result.category(), MerchantCategory.UNKNOWN);
        SpendingGroup group = parse(SpendingGroup.class, result.group(), SpendingGroup.UNKNOWN);
        if (confidence < properties.minimumConfidence()) {
            category = MerchantCategory.UNKNOWN;
            group = SpendingGroup.UNKNOWN;
        }
        return new ClassifiedTransaction(transaction, category, group, ClassificationSource.AI, confidence);
    }

    private static ClassifiedTransaction unknown(BankTransaction transaction, ClassificationSource source) {
        return new ClassifiedTransaction(transaction, MerchantCategory.UNKNOWN,
                SpendingGroup.UNKNOWN, source, 0.0);
    }

    private static <E extends Enum<E>> E parse(Class<E> type, String value, E fallback) {
        if (value == null) {
            return fallback;
        }
        try {
            return Enum.valueOf(type, value.trim().toUpperCase(java.util.Locale.ROOT));
        } catch (IllegalArgumentException ex) {
            return fallback;
        }
    }
}
