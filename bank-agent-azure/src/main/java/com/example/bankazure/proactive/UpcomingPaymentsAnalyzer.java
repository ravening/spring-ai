package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import com.example.bankazure.bank.BankStore;
import com.example.bankazure.bank.BankStore.AccountRow;
import com.example.bankazure.data.BankData;
import com.example.bankazure.data.UpcomingPayment;
import org.springframework.stereotype.Component;

/** Daily projection: upcoming payments in the next 30 days vs. current balances. */
@Component
public class UpcomingPaymentsAnalyzer implements Analyzer {

    private final BankData bankData;
    private final BankStore bankStore;

    public UpcomingPaymentsAnalyzer(BankData bankData, BankStore bankStore) {
        this.bankData = bankData;
        this.bankStore = bankStore;
    }

    @Override
    public String type() {
        return "UPCOMING";
    }

    @Override
    public String category() {
        return "upcoming";
    }

    @Override
    public Insight analyze(String userId) {
        List<UpcomingPayment> upcoming = bankData.upcomingPayments(userId, 30);
        BigDecimal total = upcoming.stream().map(UpcomingPayment::amount).reduce(BigDecimal.ZERO, BigDecimal::add);
        String currency = upcoming.isEmpty() ? "EUR" : upcoming.get(0).currency();

        StringBuilder body = new StringBuilder();
        body.append("**Upcoming payments (next 30 days)**\n\n");
        Map<String, BigDecimal> byAccount = new LinkedHashMap<>();
        for (UpcomingPayment payment : upcoming) {
            byAccount.merge(payment.accountId(), payment.amount(), BigDecimal::add);
            body.append("- ").append(payment.nextDueDate()).append(" | ").append(payment.payee())
                    .append(" | ").append(payment.amount().toPlainString()).append(' ').append(payment.currency())
                    .append(" | ").append(payment.frequency()).append('\n');
        }
        body.append("\n- Total due: **").append(total.toPlainString()).append(' ').append(currency).append("**\n");
        for (Map.Entry<String, BigDecimal> entry : byAccount.entrySet()) {
            AccountRow account = bankStore.account(entry.getKey()).orElse(null);
            if (account != null) {
                BigDecimal projected = account.balance().subtract(entry.getValue()).setScale(2, RoundingMode.HALF_UP);
                body.append("- Account ").append(account.accountId()).append(" (").append(account.name())
                        .append("): balance ").append(account.balance().toPlainString())
                        .append(" → projected **").append(projected.toPlainString()).append("** after due payments\n");
                if (projected.signum() < 0) {
                    body.append("  ⚠️ This account would go negative — move money from savings or reduce spending.\n");
                }
            }
        }
        body.append("\nTip: keep at least one month of upcoming payments as a buffer in checking.\n");

        Map<String, Object> detail = new LinkedHashMap<>();
        detail.put("totalDue", total.toPlainString());
        detail.put("currency", currency);
        detail.put("count", upcoming.size());
        detail.put("horizonDays", 30);
        return new Insight(type(), category(), "Upcoming payments: " + total.toPlainString() + " " + currency
                + " due in 30 days", body.toString(), detail, LocalDate.now().toString());
    }
}
