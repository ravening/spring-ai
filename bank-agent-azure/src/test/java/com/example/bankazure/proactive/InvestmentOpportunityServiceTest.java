package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Map;

import com.example.bankazure.data.BankTransaction;
import com.example.bankazure.invest.InstrumentCatalog;
import com.example.bankazure.proactive.InvestmentOpportunityService.ProjectionResult;
import com.example.bankazure.proactive.SpendingAnalysis.MoneyTotal;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class InvestmentOpportunityServiceTest {

    private static final LocalDate START = LocalDate.of(2025, 1, 1);
    private static final LocalDate END = LocalDate.of(2025, 12, 31);
    private static final LocalDate FIRST_PURCHASE = LocalDate.of(2025, 1, 15);
    private static final LocalDate SECOND_PURCHASE = LocalDate.of(2025, 6, 15);

    @Test
    void computesLumpSumAndTransactionDateScenarios() {
        InvestmentOpportunityService service = new InvestmentOpportunityService(catalog(), clock());
        List<ProjectionResult> results = service.project(
                analysis("EUR"), SpendingGroup.JUNK_FOOD, "VWCE", START, END);

        assertEquals(1, results.size());
        ProjectionResult result = results.get(0);
        assertTrue(result.available());
        assertMoney("150.00", result.invested());
        assertMoney("180.00", result.beginningOfYearValue());
        assertMoney("30.00", result.beginningOfYearGain());
        assertMoney("20.00", result.beginningOfYearReturnPct());
        assertMoney("195.00", result.transactionDateValue());
        assertMoney("45.00", result.transactionDateGain());
        assertMoney("30.00", result.transactionDateReturnPct());
    }

    @Test
    void currencyMismatchDoesNotProduceProjection() {
        InvestmentOpportunityService service = new InvestmentOpportunityService(catalog(), clock());
        ProjectionResult result = service.project(
                analysis("USD"), SpendingGroup.JUNK_FOOD, "VWCE", START, END).get(0);
        assertFalse(result.available());
        assertEquals("USD", result.currency());
    }

    private static InstrumentCatalog catalog() {
        return new InstrumentCatalog() {
            @Override
            public BigDecimal priceOn(String symbol, LocalDate date, LocalDate asOf) {
                if (date.equals(START) || date.equals(FIRST_PURCHASE)) {
                    return BigDecimal.valueOf(100);
                }
                if (date.equals(SECOND_PURCHASE)) {
                    return BigDecimal.valueOf(80);
                }
                if (date.equals(END)) {
                    return BigDecimal.valueOf(120);
                }
                throw new IllegalArgumentException("Unexpected date " + date);
            }
        };
    }

    private static Clock clock() {
        return Clock.fixed(Instant.parse("2026-01-01T10:00:00Z"), ZoneOffset.UTC);
    }

    private static SpendingAnalysis analysis(String currency) {
        BankTransaction first = new BankTransaction("1", "A", FIRST_PURCHASE,
                BigDecimal.valueOf(-100), currency, "Pizza", "DINING", "pizza");
        BankTransaction second = new BankTransaction("2", "A", SECOND_PURCHASE,
                BigDecimal.valueOf(-50), currency, "Burger", "DINING", "burger");
        List<ClassifiedTransaction> transactions = List.of(
                new ClassifiedTransaction(first, MerchantCategory.FAST_FOOD,
                        SpendingGroup.JUNK_FOOD, ClassificationSource.RULE, 1.0),
                new ClassifiedTransaction(second, MerchantCategory.FAST_FOOD,
                        SpendingGroup.JUNK_FOOD, ClassificationSource.RULE, 1.0));
        MoneyTotal junk = new MoneyTotal(2, Map.of(currency, BigDecimal.valueOf(150)));
        return new SpendingAnalysis(Map.of("JUNK_FOOD", junk), Map.of("FAST_FOOD", junk),
                Map.of(currency, BigDecimal.valueOf(150)), 2, 0, Map.of(), transactions);
    }

    private static void assertMoney(String expected, BigDecimal actual) {
        assertEquals(0, new BigDecimal(expected).compareTo(actual),
                () -> "expected " + expected + " but got " + actual);
    }
}
