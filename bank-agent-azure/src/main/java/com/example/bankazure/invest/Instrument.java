package com.example.bankazure.invest;

import java.math.BigDecimal;

/** A tradable instrument (stock or ETF) with its current price and daily change. */
public record Instrument(
        String symbol,
        String name,
        String kind,
        String sector,
        String currency,
        BigDecimal price,
        double dayChangePct) {
}
