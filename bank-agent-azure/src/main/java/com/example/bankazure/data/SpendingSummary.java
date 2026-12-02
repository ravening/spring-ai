package com.example.bankazure.data;

import java.math.BigDecimal;
import java.util.Map;

public record SpendingSummary(BigDecimal total, String currency, int transactionCount, Map<String, BigDecimal> byCategory) {
}
