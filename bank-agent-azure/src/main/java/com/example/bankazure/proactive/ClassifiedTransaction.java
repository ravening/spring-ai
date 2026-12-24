package com.example.bankazure.proactive;

import com.example.bankazure.data.BankTransaction;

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
