package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.time.Clock;
import java.util.List;
import java.util.UUID;

import com.example.bankazure.bank.BankStore;
import com.example.bankazure.data.BankData;
import com.example.bankazure.invest.InstrumentCatalog;
import com.example.bankazure.invest.InvestmentService;
import com.example.bankazure.kids.KidsAccountService;
import com.example.bankazure.users.UserDirectory;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class AnalyzersTest {

    private UserDirectory users;
    private BankData bankData;
    private KidsAccountService kids;
    private InvestmentService investments;
    private InstrumentCatalog instruments;
    private SpendingAnalysisService spending;
    private AnalysisPeriods periods;
    private InvestmentOpportunityService opportunities;
    private List<Analyzer> analyzers;

    @BeforeEach
    void setUp() {
        String url = "jdbc:h2:mem:an_" + UUID.randomUUID() + ";DB_CLOSE_DELAY=-1";
        JdbcTemplate jdbc = new JdbcTemplate(new DriverManagerDataSource(url, "sa", ""));
        users = new UserDirectory();
        bankData = new BankData(users);
        BankStore bankStore = new BankStore(jdbc, bankData, users);
        bankStore.createTables();
        kids = new KidsAccountService(jdbc, bankStore, users);
        kids.createTables();
        instruments = new InstrumentCatalog();
        investments = new InvestmentService(jdbc, bankStore, instruments, users, kids, BigDecimal.valueOf(10000));
        investments.createTables();

        ProactiveStore proactiveStore = new ProactiveStore(jdbc);
        proactiveStore.createTables();
        MerchantClassificationStore classificationStore = new MerchantClassificationStore(jdbc);
        classificationStore.createTables();
        ProactiveUserSettingsService settings = new ProactiveUserSettingsService(
                proactiveStore, users, "UTC", false);
        TransactionClassificationService classifier = new TransactionClassificationService(
                new RuleBasedMerchantClassifier(), requests -> List.of(), classificationStore,
                new MerchantClassificationProperties(false, 0.75, 25), settings);
        spending = new SpendingAnalysisService(bankData, classifier);
        Clock clock = Clock.systemUTC();
        periods = new AnalysisPeriods(clock, settings);
        opportunities = new InvestmentOpportunityService(instruments, clock);

        analyzers = List.of(
                new SpendingAnalyzer(bankData),
                new UpcomingPaymentsAnalyzer(bankData, bankStore),
                new PortfolioAnalyzer(investments),
                new MonthlyInsightAnalyzer(bankData, spending, periods),
                new MarketAnalyzer(instruments),
                new KidsPlanAnalyzer(kids),
                new WeeklySpendingAnalyzer(spending, periods, 3, 20),
                new YearlySpendingAnalyzer(spending, periods, opportunities, "VWCE"));
    }

    @Test
    void everyAnalyzerProducesInsightForEveryUser() {
        for (String userId : List.of("alice", "bob", "carol")) {
            for (Analyzer analyzer : analyzers) {
                Insight insight = analyzer.analyze(userId);
                assertEquals(analyzer.type(), insight.type());
                assertFalse(insight.title().isBlank(), analyzer.type() + " title");
                assertFalse(insight.body().isBlank(), analyzer.type() + " body");
                assertFalse(insight.periodKey().isBlank(), analyzer.type() + " period");
                assertFalse(insight.category().isBlank(), analyzer.type() + " category");
            }
        }
    }

    @Test
    void spendingInsightContainsAmounts() {
        Insight insight = new SpendingAnalyzer(bankData).analyze("alice");
        assertTrue(insight.body().contains("Spent so far this month"));
        assertTrue(insight.detail().containsKey("deltaPct"));
    }

    @Test
    void weeklyInsightContainsClassifiedGroups() {
        Insight insight = new WeeklySpendingAnalyzer(spending, periods, 3, 20).analyze("alice");
        assertEquals("WEEKLY_SPENDING", insight.type());
        assertTrue(insight.detail().containsKey("groups"));
        assertTrue(insight.detail().containsKey("unknownCount"));
    }

    @Test
    void yearlyInsightContainsHypotheticalProjectionAndDisclaimer() {
        Insight insight = new YearlySpendingAnalyzer(spending, periods, opportunities, "VWCE").analyze("alice");
        assertEquals("YEARLY_SPENDING", insight.type());
        assertTrue(insight.body().contains("Hypothetical investment comparison"));
        assertTrue(insight.body().contains(YearlySpendingAnalyzer.DISCLAIMER));
        assertTrue(insight.detail().containsKey("projections"));
    }

    @Test
    void kidsAnalyzerProjectsUntil18() {
        Insight insight = new KidsPlanAnalyzer(kids).analyze("alice");
        assertTrue(insight.body().contains("Emma"));
        assertTrue(insight.body().contains("age 18"));
    }

    @Test
    void marketAnalyzerPicksGrowingSector() {
        Insight insight = new MarketAnalyzer(instruments).analyze("alice");
        assertTrue(insight.detail().containsKey("bestSector"));
        assertTrue(insight.body().contains("Growing sector"));
    }
}
