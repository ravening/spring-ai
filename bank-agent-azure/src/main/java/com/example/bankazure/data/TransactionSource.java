package com.example.bankazure.data;

import java.time.LocalDate;
import java.util.List;

public interface TransactionSource {

    List<BankTransaction> transactionsBetween(String userId, LocalDate from, LocalDate to);
}
