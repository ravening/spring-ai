package com.example.bankazure.kids;

import java.math.BigDecimal;
import java.time.LocalDate;

/**
 * A custodial (KITS) account: opened by a parent for a child, controlled by the
 * parent until the child turns 18.
 */
public record KidsAccount(
        String accountId,
        String parentUserId,
        String childName,
        LocalDate birthDate,
        BigDecimal balance,
        String currency,
        boolean adult) {

    public int age(LocalDate today) {
        return java.time.Period.between(birthDate, today).getYears();
    }
}
