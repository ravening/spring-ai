package com.example.bankazure.invest;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Random;

import org.springframework.stereotype.Component;

/**
 * Deterministic demo market: a fixed catalog of stocks and ETFs. Prices drift
 * deterministically per day from a per-symbol seed, so restarts and tests are
 * reproducible and the proactive agent can show trends without a live feed.
 */
@Component
public class InstrumentCatalog {

    private static final List<Instrument> INSTRUMENTS = List.of(
            new Instrument("SAP", "SAP SE", "STOCK", "Technology", "EUR", bd(232.40), 0.8),
            new Instrument("SIE", "Siemens AG", "STOCK", "Industrials", "EUR", bd(178.10), 0.4),
            new Instrument("ALV", "Allianz SE", "STOCK", "Financials", "EUR", bd(291.75), -0.3),
            new Instrument("DTE", "Deutsche Telekom", "STOCK", "Telecom", "EUR", bd(24.60), 0.2),
            new Instrument("MBG", "Mercedes-Benz Group", "STOCK", "Consumer", "EUR", bd(63.20), -0.6),
            new Instrument("VWCE", "Vanguard FTSE All-World UCITS ETF", "ETF", "Diversified", "EUR", bd(112.85), 0.5),
            new Instrument("EUNL", "iShares Core MSCI World UCITS ETF", "ETF", "Diversified", "EUR", bd(98.40), 0.5),
            new Instrument("EXS1", "iShares Core DAX UCITS ETF", "ETF", "Germany", "EUR", bd(86.15), 0.3),
            new Instrument("SXR8", "iShares Core S&P 500 UCITS ETF", "ETF", "USA", "EUR", bd(102.30), 0.9),
            new Instrument("ZPRX", "Xtrackers MSCI World Small Cap UCITS ETF", "ETF", "Diversified", "EUR", bd(54.70), 0.1));

    private final Map<String, Instrument> bySymbol = new LinkedHashMap<>();

    public InstrumentCatalog() {
        for (Instrument instrument : INSTRUMENTS) {
            bySymbol.put(instrument.symbol(), instrument);
        }
    }

    public List<Instrument> list() {
        return List.copyOf(bySymbol.values());
    }

    public Optional<Instrument> find(String symbol) {
        if (symbol == null || symbol.isBlank()) {
            return Optional.empty();
        }
        return Optional.ofNullable(bySymbol.get(symbol.trim().toUpperCase(java.util.Locale.ROOT)));
    }

    /** Current price for a symbol; unknown symbols price at zero. */
    public BigDecimal price(String symbol) {
        return find(symbol).map(Instrument::price).orElse(BigDecimal.ZERO);
    }

    /** Sector overview: average daily change per sector, best sector first. */
    public List<Map.Entry<String, Double>> sectorOverview() {
        Map<String, Double> bySector = new LinkedHashMap<>();
        Map<String, Integer> counts = new LinkedHashMap<>();
        for (Instrument instrument : bySymbol.values()) {
            bySector.merge(instrument.sector(), instrument.dayChangePct(), Double::sum);
            counts.merge(instrument.sector(), 1, Integer::sum);
        }
        return bySector.entrySet().stream()
                .map(e -> Map.entry(e.getKey(), e.getValue() / counts.get(e.getKey())))
                .sorted(Map.Entry.<String, Double>comparingByValue(Comparator.reverseOrder()))
                .toList();
    }

    /**
     * Deterministic historical price for a symbol {@code days} ago, derived from the
     * symbol seed so every restart produces the same series (used for charts/reports).
     */
    public BigDecimal historicalPrice(String symbol, int daysAgo) {
        Instrument instrument = find(symbol).orElseThrow(
                () -> new IllegalArgumentException("Unknown instrument " + symbol));
        Random rnd = new Random(symbol.hashCode() * 31L + 7L);
        double drift = 0.0004 + rnd.nextDouble() * 0.0006; // slight upward long-term drift
        double factor = Math.pow(1.0 + drift + instrument.dayChangePct() / 100.0 / 365.0, -daysAgo);
        return instrument.price().multiply(BigDecimal.valueOf(factor)).setScale(2, RoundingMode.HALF_UP);
    }

    public BigDecimal priceOn(String symbol, LocalDate date, LocalDate asOf) {
        long daysAgo = ChronoUnit.DAYS.between(date, asOf);
        if (daysAgo < 0 || daysAgo > Integer.MAX_VALUE) {
            throw new IllegalArgumentException("Historical price date must not be after the as-of date");
        }
        return historicalPrice(symbol, (int) daysAgo);
    }

    /** Daily percentage change series for the last {@code days} days (oldest first). */
    public List<BigDecimal> priceSeries(String symbol, int days) {
        int n = Math.max(1, days);
        return java.util.stream.IntStream.rangeClosed(1, n)
                .map(i -> n - i)
                .mapToObj(i -> historicalPrice(symbol, i))
                .toList();
    }

    private static BigDecimal bd(double value) {
        return BigDecimal.valueOf(value).setScale(2, RoundingMode.HALF_UP);
    }

    /** Convenience for charts/reports: (date, price) pairs for the last {@code days} days, oldest first. */
    public List<Map.Entry<LocalDate, BigDecimal>> priceHistory(String symbol, int days) {
        int n = Math.max(1, days);
        LocalDate today = LocalDate.now();
        List<BigDecimal> series = priceSeries(symbol, n);
        List<Map.Entry<LocalDate, BigDecimal>> history = new java.util.ArrayList<>();
        for (int i = 0; i < series.size(); i++) {
            history.add(Map.entry(today.minusDays(n - 1 - i), series.get(i)));
        }
        return history;
    }
}
