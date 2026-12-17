package com.example.bankazure.data;

import java.math.BigDecimal;
import java.time.LocalDate;

/** A recurring obligation (rent, utilities, subscriptions) with its next due date. */
public record UpcomingPayment(
        String id,
        String accountId,
        String payee,
        String category,
        BigDecimal amount,
        String currency,
        LocalDate nextDueDate,
        String frequency) {
}
