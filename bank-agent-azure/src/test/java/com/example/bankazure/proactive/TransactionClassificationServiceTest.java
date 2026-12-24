package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Function;

import com.example.bankazure.data.BankTransaction;
import com.example.bankazure.proactive.AiMerchantClassifier.Request;
import com.example.bankazure.proactive.AiMerchantClassifier.Result;
import com.example.bankazure.users.UserDirectory;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

class TransactionClassificationServiceTest {

    private final AtomicInteger aiCalls = new AtomicInteger();
    private Function<List<Request>, List<Result>> handler;
    private TransactionClassificationService service;
    private ProactiveUserSettingsService settings;

    @BeforeEach
    void setUp() {
        String url = "jdbc:h2:mem:mc_" + UUID.randomUUID() + ";DB_CLOSE_DELAY=-1";
        JdbcTemplate jdbc = new JdbcTemplate(new DriverManagerDataSource(url, "sa", ""));
        UserDirectory users = new UserDirectory();
        ProactiveStore proactiveStore = new ProactiveStore(jdbc);
        proactiveStore.createTables();
        MerchantClassificationStore classificationStore = new MerchantClassificationStore(jdbc);
        classificationStore.createTables();
        settings = new ProactiveUserSettingsService(proactiveStore, users, "UTC", true);
        aiCalls.set(0);
        handler = requests -> List.of();
        AiMerchantClassifier ai = requests -> {
            aiCalls.incrementAndGet();
            return handler.apply(requests);
        };
        service = new TransactionClassificationService(
                new RuleBasedMerchantClassifier(), ai, classificationStore,
                new MerchantClassificationProperties(true, 0.75, 25), settings);
    }

    @Test
    void rulesHandleKnownMerchantsWithoutAi() {
        handler = requests -> {
            throw new AssertionError("AI should not be called");
        };
        List<ClassifiedTransaction> results = service.classify("alice", List.of(
                txn("1", "Rewe", "GROCERIES", "groceries at Rewe", -20),
                txn("2", "Pizza Napoli", "DINING", "dinner", -15),
                txn("3", "Restaurant Lutter", "DINING", "dinner", -30),
                txn("4", "Internal transfer", "TRANSFER", "savings", -50)));

        assertEquals(SpendingGroup.GROCERIES, results.get(0).group());
        assertEquals(SpendingGroup.JUNK_FOOD, results.get(1).group());
        assertEquals(SpendingGroup.RESTAURANTS, results.get(2).group());
        assertEquals(SpendingGroup.EXCLUDED, results.get(3).group());
        assertEquals(0, aiCalls.get());
    }

    @Test
    void aiFallbackIsDeduplicatedCachedAndKeepsOriginalTransactions() {
        handler = requests -> {
            assertEquals(1, requests.size());
            Request request = requests.get(0);
            return List.of(new Result(request.id(), "GROCERY", "GROCERIES", 0.9));
        };
        BankTransaction first = txn("1", "Rosario", "UNKNOWN", "card purchase", -10);
        BankTransaction second = txn("2", "Rosario", "UNKNOWN", "card purchase", -20);

        List<ClassifiedTransaction> results = service.classify("alice", List.of(first, second));

        assertEquals(1, aiCalls.get());
        assertEquals(SpendingGroup.GROCERIES, results.get(0).group());
        assertEquals(SpendingGroup.GROCERIES, results.get(1).group());
        assertEquals("1", results.get(0).transaction().transactionId());
        assertEquals("2", results.get(1).transaction().transactionId());
        assertEquals(0, results.get(0).transaction().amount().compareTo(BigDecimal.valueOf(-10)));
        assertEquals(0, results.get(1).transaction().amount().compareTo(BigDecimal.valueOf(-20)));

        service.classify("alice", List.of(first));
        assertEquals(1, aiCalls.get());
    }

    @Test
    void lowConfidenceAndFailuresRemainUnknown() {
        handler = requests -> List.of(new Result(
                requests.get(0).id(), "FAST_FOOD", "JUNK_FOOD", 0.4));
        ClassifiedTransaction low = service.classify("alice",
                List.of(txn("1", "Mystery", "UNKNOWN", "purchase", -10))).get(0);
        assertEquals(SpendingGroup.UNKNOWN, low.group());
        assertEquals(MerchantCategory.UNKNOWN, low.category());

        handler = requests -> {
            throw new IllegalStateException("unavailable");
        };
        ClassifiedTransaction failed = service.classify("alice",
                List.of(txn("2", "Different", "UNKNOWN", "purchase", -10))).get(0);
        assertEquals(SpendingGroup.UNKNOWN, failed.group());
    }

    @Test
    void userCanDisableAiClassification() {
        settings.update("alice", new ProactiveUserSettingsService.Settings("UTC", false));
        handler = requests -> {
            throw new AssertionError("AI should be disabled");
        };
        ClassifiedTransaction result = service.classify("alice",
                List.of(txn("1", "Rosario", "UNKNOWN", "purchase", -10))).get(0);
        assertEquals(SpendingGroup.UNKNOWN, result.group());
        assertEquals(ClassificationSource.RULE, result.source());
        assertEquals(0, aiCalls.get());
    }

    @Test
    void cacheIsScopedPerUser() {
        handler = requests -> List.of(new Result(
                requests.get(0).id(), "GROCERY", "GROCERIES", 0.95));
        BankTransaction transaction = txn("1", "Rosario", "UNKNOWN", "purchase", -10);
        service.classify("alice", List.of(transaction));
        service.classify("bob", List.of(transaction));
        assertEquals(2, aiCalls.get());
        assertTrue(aiCalls.get() >= 2);
    }

    private static BankTransaction txn(String id, String merchant, String category,
            String description, double amount) {
        return new BankTransaction(id, "ACC-1", LocalDate.of(2025, 1, 15),
                BigDecimal.valueOf(amount), "EUR", merchant, category, description);
    }
}
