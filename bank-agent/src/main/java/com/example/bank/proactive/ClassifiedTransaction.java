package com.example.bank.proactive;

import com.example.bank.data.BankTransaction;

public record ClassifiedTransaction(
        BankTransaction transaction,
        MerchantCategory category,
        SpendingGroup group,
        ClassificationSource source,
        double confidence) {

    public boolean included() {
        return transaction.isSpending() && group != SpendingGroup.EXCLUDED;
    }
}
