package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.Clock;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;

import com.example.bankazure.invest.Instrument;
import com.example.bankazure.invest.InstrumentCatalog;
import org.springframework.stereotype.Service;

@Service
public class InvestmentOpportunityService {

    public record ProjectionResult(
            boolean available,
            String reason,
            String symbol,
            String currency,
            BigDecimal invested,
            BigDecimal startPrice,
            BigDecimal endPrice,
            BigDecimal beginningOfYearValue,
            BigDecimal beginningOfYearGain,
            BigDecimal beginningOfYearReturnPct,
            BigDecimal transactionDateValue,
            BigDecimal transactionDateGain,
            BigDecimal transactionDateReturnPct) {
    }

    private final InstrumentCatalog instruments;
    private final Clock clock;

    public InvestmentOpportunityService(InstrumentCatalog instruments, Clock clock) {
        this.instruments = instruments;
        this.clock = clock;
    }

    public List<ProjectionResult> project(
            SpendingAnalysis analysis,
            SpendingGroup group,
            String symbol,
            LocalDate start,
            LocalDate end) {
        String normalizedSymbol = symbol == null || symbol.isBlank() ? "VWCE" : symbol.trim().toUpperCase(java.util.Locale.ROOT);
        List<ProjectionResult> results = new ArrayList<>();
        LocalDate asOf = LocalDate.now(clock);
        if (end.isAfter(asOf)) {
            asOf = end;
        }
        LocalDate priceDate = asOf;

        for (String currency : analysis.group(group).amountsByCurrency().keySet()) {
            BigDecimal invested = analysis.groupTotal(group, currency);
            Instrument instrument = instruments.find(normalizedSymbol).orElse(null);
            if (instrument == null) {
                results.add(unavailable(normalizedSymbol, currency, "Unknown comparison instrument"));
                continue;
            }
            if (!instrument.currency().equals(currency)) {
                results.add(unavailable(normalizedSymbol, currency,
                        "No matching-currency comparison instrument is configured"));
                continue;
            }

            BigDecimal startPrice = instruments.priceOn(normalizedSymbol, start, priceDate);
            BigDecimal endPrice = instruments.priceOn(normalizedSymbol, end, priceDate);
            if (startPrice.signum() <= 0 || endPrice.signum() <= 0) {
                results.add(unavailable(normalizedSymbol, currency, "Historical prices are unavailable"));
                continue;
            }

            BigDecimal beginningValue = invested.multiply(endPrice)
                    .divide(startPrice, 8, RoundingMode.HALF_UP).setScale(2, RoundingMode.HALF_UP);
            BigDecimal transactionValue = BigDecimal.ZERO;
            for (ClassifiedTransaction item : analysis.transactions()) {
                if (!item.included() || item.group() != group
                        || !currency.equals(item.transaction().currency())) {
                    continue;
                }
                BigDecimal purchasePrice = instruments.priceOn(
                        normalizedSymbol, item.transaction().date(), priceDate);
                if (purchasePrice.signum() <= 0) {
                    continue;
                }
                transactionValue = transactionValue.add(item.transaction().amount().abs()
                        .multiply(endPrice).divide(purchasePrice, 8, RoundingMode.HALF_UP));
            }
            transactionValue = transactionValue.setScale(2, RoundingMode.HALF_UP);
            results.add(new ProjectionResult(true, null, normalizedSymbol, currency, invested,
                    startPrice, endPrice, beginningValue, gain(beginningValue, invested), returnPct(beginningValue, invested),
                    transactionValue, gain(transactionValue, invested), returnPct(transactionValue, invested)));
        }
        return List.copyOf(results);
    }

    private static ProjectionResult unavailable(String symbol, String currency, String reason) {
        return new ProjectionResult(false, reason, symbol, currency, null, null, null,
                null, null, null, null, null, null);
    }

    private static BigDecimal gain(BigDecimal value, BigDecimal invested) {
        return value.subtract(invested).setScale(2, RoundingMode.HALF_UP);
    }

    private static BigDecimal returnPct(BigDecimal value, BigDecimal invested) {
        if (invested.signum() == 0) {
            return BigDecimal.ZERO.setScale(2);
        }
        return gain(value, invested).multiply(BigDecimal.valueOf(100))
                .divide(invested, 4, RoundingMode.HALF_UP).setScale(2, RoundingMode.HALF_UP);
    }
}
