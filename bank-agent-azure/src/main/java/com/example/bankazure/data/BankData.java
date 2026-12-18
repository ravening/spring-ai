package com.example.bankazure.data;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.Random;
import java.util.concurrent.ConcurrentHashMap;

import com.example.bankazure.users.UserDirectory;

import org.springframework.stereotype.Component;

/**
 * Deterministic in-memory demo data for the seeded bank customers. Data is generated
 * from a per-user seed, so every restart produces the same accounts, transactions and
 * cards. Balances are derived from the transactions so they stay consistent.
 */
@Component
public class BankData implements TransactionSource {

    private static final Map<String, String[]> MERCHANTS = Map.ofEntries(
            Map.entry("GROCERIES", new String[] { "Rewe", "Edeka", "Aldi Sued", "Lidl" }),
            Map.entry("DINING", new String[] { "Cafe Kranzler", "Restaurant Lutter", "Burgermeister", "Pizza Napoli", "Fries and Waffles", "Vapiano", "Imren Grill" }),
            Map.entry("TRANSPORT", new String[] { "BVG", "Deutsche Bahn", "Shell", "Aral", "Sixt" }),
            Map.entry("UTILITIES", new String[] { "Stadtwerke", "Vattenfall", "Telekom", "Vodafone" }),
            Map.entry("ENTERTAINMENT", new String[] { "Netflix", "Spotify", "CinemaXX", "Steam" }),
            Map.entry("SHOPPING", new String[] { "Amazon", "Zalando", "IKEA", "MediaMarkt" }),
            Map.entry("HEALTH", new String[] { "Apotheke am Ring", "Dr. med. Sommer", "Fielmann" }),
            Map.entry("SUBSCRIPTIONS", new String[] { "Fitness First", "ADAC", "Medium" }),
            Map.entry("HOTELS", new String[] { "Hotel Adlon", "Motel One", "Airbnb" }),
            Map.entry("UNKNOWN", new String[] { "Rosario", "Merchant 1042" }),
            Map.entry("TRANSFER", new String[] { "Internal transfer", "Savings deposit" }));

    private static final String[] SPEND_CATEGORIES = {
            "GROCERIES", "GROCERIES", "DINING", "DINING", "TRANSPORT", "UTILITIES",
            "ENTERTAINMENT", "SHOPPING", "SHOPPING", "HEALTH", "SUBSCRIPTIONS", "HOTELS", "UNKNOWN" };

    private final UserDirectory users;
    private final Map<String, List<BankAccount>> accounts = new ConcurrentHashMap<>();
    private final Map<String, List<BankTransaction>> transactions = new ConcurrentHashMap<>();
    private final Map<String, List<BankCard>> cards = new ConcurrentHashMap<>();
    private final Map<String, List<UpcomingPayment>> upcomingPayments = new ConcurrentHashMap<>();

    public BankData(UserDirectory users) {
        this.users = users;
        users.list().forEach(user -> seed(user.id()));
    }

    public List<BankAccount> accounts(String userId) {
        requireKnownUser(userId);
        return List.copyOf(accounts.getOrDefault(userId, List.of()));
    }

    public Optional<BankAccount> account(String userId, String accountId) {
        return accounts(userId).stream()
                .filter(account -> account.accountId().equalsIgnoreCase(accountId == null ? "" : accountId.trim()))
                .findFirst();
    }

    public List<BankTransaction> transactions(String userId) {
        return transactions(userId, null, null, null, null, 0);
    }

    public List<BankTransaction> transactions(String userId, String accountId, LocalDate from, LocalDate to,
            String category, int limit) {
        requireKnownUser(userId);
        int max = limit <= 0 ? 100 : Math.min(limit, 100);
        String accountFilter = accountId == null || accountId.isBlank() ? null : accountId.trim();
        String categoryFilter = category == null || category.isBlank() ? null : category.trim().toUpperCase(Locale.ROOT);
        return transactions.getOrDefault(userId, List.of()).stream()
                .filter(txn -> accountFilter == null || txn.accountId().equalsIgnoreCase(accountFilter))
                .filter(txn -> from == null || !txn.date().isBefore(from))
                .filter(txn -> to == null || !txn.date().isAfter(to))
                .filter(txn -> categoryFilter == null || txn.category().equalsIgnoreCase(categoryFilter))
                .sorted(Comparator.comparing(BankTransaction::date).reversed()
                        .thenComparing(BankTransaction::transactionId))
                .limit(max)
                .toList();
    }

    @Override
    public List<BankTransaction> transactionsBetween(String userId, LocalDate from, LocalDate to) {
        requireKnownUser(userId);
        if (from == null || to == null || to.isBefore(from)) {
            throw new IllegalArgumentException("A valid inclusive date range is required");
        }
        return transactions.getOrDefault(userId, List.of()).stream()
                .filter(txn -> !txn.date().isBefore(from) && !txn.date().isAfter(to))
                .sorted(Comparator.comparing(BankTransaction::date)
                        .thenComparing(BankTransaction::transactionId))
                .toList();
    }

    public List<BankTransaction> search(String userId, String keyword, int limit) {
        requireKnownUser(userId);
        String needle = keyword == null ? "" : keyword.trim().toLowerCase(Locale.ROOT);
        if (needle.isEmpty()) {
            return List.of();
        }
        int max = limit <= 0 ? 10 : Math.min(limit, 50);
        return transactions.getOrDefault(userId, List.of()).stream()
                .filter(txn -> (txn.merchant() + " " + txn.description() + " " + txn.category() + " "
                        + txn.accountId()).toLowerCase(Locale.ROOT).contains(needle))
                .limit(max)
                .toList();
    }

    public SpendingSummary spendingSummary(String userId, YearMonth month, String accountId) {
        YearMonth target = month == null ? YearMonth.now() : month;
        String currency = currencyOf(userId, accountId);
        List<BankTransaction> txns = transactions(userId, accountId,
                target.atDay(1), target.atEndOfMonth(), null, 100).stream()
                .filter(BankTransaction::isSpending)
                .toList();
        BigDecimal total = BigDecimal.ZERO;
        Map<String, BigDecimal> byCategory = new LinkedHashMap<>();
        for (BankTransaction txn : txns) {
            total = total.add(txn.amount().abs());
            byCategory.merge(txn.category(), txn.amount().abs(), BigDecimal::add);
        }
        Map<String, BigDecimal> sorted = new LinkedHashMap<>();
        byCategory.entrySet().stream()
                .sorted(Map.Entry.<String, BigDecimal>comparingByValue().reversed())
                .forEach(e -> sorted.put(e.getKey(), e.getValue()));
        return new SpendingSummary(total.setScale(2, RoundingMode.HALF_UP), currency, txns.size(), sorted);
    }

    public IncomeSummary incomeSummary(String userId, YearMonth month, String accountId) {
        YearMonth target = month == null ? YearMonth.now() : month;
        String currency = currencyOf(userId, accountId);
        List<BankTransaction> txns = transactions(userId, accountId,
                target.atDay(1), target.atEndOfMonth(), null, 100).stream()
                .filter(BankTransaction::isIncome)
                .toList();
        BigDecimal total = BigDecimal.ZERO;
        Map<String, BigDecimal> bySource = new LinkedHashMap<>();
        for (BankTransaction txn : txns) {
            total = total.add(txn.amount());
            bySource.merge(txn.merchant(), txn.amount(), BigDecimal::add);
        }
        Map<String, BigDecimal> sorted = new LinkedHashMap<>();
        bySource.entrySet().stream()
                .sorted(Map.Entry.<String, BigDecimal>comparingByValue().reversed())
                .forEach(e -> sorted.put(e.getKey(), e.getValue()));
        return new IncomeSummary(total.setScale(2, RoundingMode.HALF_UP), currency, txns.size(), sorted);
    }

    public List<BankCard> cards(String userId) {
        requireKnownUser(userId);
        return List.copyOf(cards.getOrDefault(userId, List.of()));
    }

    /** Recurring obligations (rent, utilities, subscriptions) with their next due date. */
    public List<UpcomingPayment> upcomingPayments(String userId) {
        requireKnownUser(userId);
        return List.copyOf(upcomingPayments.getOrDefault(userId, List.of()));
    }

    /** Upcoming payments due within {@code days} from today, soonest first. */
    public List<UpcomingPayment> upcomingPayments(String userId, int days) {
        LocalDate horizon = LocalDate.now().plusDays(Math.max(0, days));
        return upcomingPayments(userId).stream()
                .filter(p -> !p.nextDueDate().isAfter(horizon))
                .sorted(Comparator.comparing(UpcomingPayment::nextDueDate))
                .toList();
    }

    public String profile(String userId) {
        var user = users.resolve(userId);
        List<BankAccount> userAccounts = accounts(userId);
        Map<String, BigDecimal> balancePerCurrency = new LinkedHashMap<>();
        for (BankAccount account : userAccounts) {
            balancePerCurrency.merge(account.currency(), account.balance(), BigDecimal::add);
        }
        StringBuilder sb = new StringBuilder();
        sb.append("Customer: ").append(user.displayName()).append(" (userId=").append(user.id()).append(")\n");
        sb.append("Segment: ").append(user.segment()).append(" | home branch: ").append(user.homeBranch()).append('\n');
        sb.append("Accounts: ").append(userAccounts.size()).append('\n');
        balancePerCurrency.forEach((currency, balance) ->
                sb.append("- total balance in ").append(currency).append(": ")
                        .append(balance.setScale(2, RoundingMode.HALF_UP)).append('\n'));
        sb.append("Cards: ").append(cards(userId).size());
        return sb.toString().trim();
    }

    public static YearMonth parseMonth(String month) {
        if (month == null || month.isBlank() || month.trim().equalsIgnoreCase("this month")) {
            return YearMonth.now();
        }
        return YearMonth.parse(month.trim());
    }

    public static LocalDate parseDate(String date) {
        if (date == null || date.isBlank()) {
            return null;
        }
        return LocalDate.parse(date.trim());
    }

    private void requireKnownUser(String userId) {
        users.resolve(userId);
    }

    private String currencyOf(String userId, String accountId) {
        if (accountId != null && !accountId.isBlank()) {
            return account(userId, accountId).map(BankAccount::currency)
                    .orElse(accounts(userId).get(0).currency());
        }
        return accounts(userId).get(0).currency();
    }

    private void seed(String userId) {
        Random rnd = new Random(userId.hashCode() * 31L + 7L);
        LocalDate today = LocalDate.now();

        String currency = userId.equals("bob") ? "USD" : "EUR";
        String checkingId = "ACC-" + userId.toUpperCase(Locale.ROOT) + "-CHECK";
        String secondId = "ACC-" + userId.toUpperCase(Locale.ROOT) + (userId.equals("carol") ? "-INVEST" : "-SAVINGS");
        String secondType = userId.equals("carol") ? "INVESTMENT" : "SAVINGS";
        String secondName = userId.equals("carol") ? "Investment account" : "Savings account";

        List<BankTransaction> txns = new ArrayList<>();
        int[] seq = { 1 };

        BigDecimal salary = switch (userId) {
            case "carol" -> bd(6800 + rnd.nextInt(400));
            case "bob" -> bd(5200 + rnd.nextInt(300));
            default -> bd(4100 + rnd.nextInt(300));
        };
        String employer = userId.equals("carol") ? "Client invoices" : "Employer GmbH";

        YearMonth firstMonth = YearMonth.of(today.getYear() - 1, 1);
        YearMonth thisMonth = YearMonth.from(today);
        for (YearMonth month = firstMonth; !month.isAfter(thisMonth); month = month.plusMonths(1)) {
            txns.add(txn(seq, checkingId, month.atDay(1), salary, currency, employer, "INCOME",
                    userId.equals("carol") ? "Monthly client invoice" : "Monthly salary"));
        }
        if (userId.equals("carol")) {
            txns.add(txn(seq, checkingId, today.minusDays(9), bd(900 + rnd.nextInt(500)), currency,
                    "Side project payout", "INCOME", "Freelance payout"));
        }

        for (YearMonth month = firstMonth; !month.isAfter(thisMonth); month = month.plusMonths(1)) {
            int maxDay = month.equals(thisMonth) ? today.getDayOfMonth() : month.lengthOfMonth();
            for (int i = 0; i < 14 + rnd.nextInt(6); i++) {
                LocalDate date = month.atDay(1 + rnd.nextInt(maxDay));
                addSpending(txns, seq, rnd, rnd.nextBoolean() ? checkingId : secondId, date, currency);
            }
            addSpending(txns, seq, rnd, checkingId, month.atDay(Math.min(2, maxDay)),
                    currency, "GROCERIES", "Rewe");
            addSpending(txns, seq, rnd, checkingId, month.atDay(Math.min(3, maxDay)),
                    currency, "DINING", "Pizza Napoli");
            addSpending(txns, seq, rnd, checkingId, month.atDay(Math.min(4, maxDay)),
                    currency, "HEALTH", "Apotheke am Ring");
            if (month.getMonthValue() % 3 == 0) {
                addSpending(txns, seq, rnd, checkingId, month.atDay(Math.min(5, maxDay)),
                        currency, "UNKNOWN", "Rosario");
            }
            if (month.getMonthValue() % 4 == 0) {
                addSpending(txns, seq, rnd, checkingId, month.atDay(Math.min(6, maxDay)),
                        currency, "HOTELS", "Motel One");
            }
            LocalDate savingsDate = month.atDay(2);
            if (!savingsDate.isAfter(today)) {
                txns.add(txn(seq, secondId, savingsDate, bd(-200), currency,
                        "Internal transfer", "TRANSFER", "Monthly savings deposit"));
            }
        }

        txns.sort(Comparator.comparing(BankTransaction::date).reversed()
                .thenComparing(BankTransaction::transactionId).reversed());

        BigDecimal checkingBalance = bd(3500 + rnd.nextInt(1500));
        BigDecimal secondBalance = bd(12000 + rnd.nextInt(8000));
        for (BankTransaction txn : txns) {
            if (txn.accountId().equals(checkingId)) {
                checkingBalance = checkingBalance.add(txn.amount());
            }
            else {
                secondBalance = secondBalance.add(txn.amount());
            }
        }

        List<BankAccount> userAccounts = List.of(
                new BankAccount(checkingId, "Everyday Checking", "CHECKING", currency,
                        checkingBalance.setScale(2, RoundingMode.HALF_UP), fakeIban(userId, 1)),
                new BankAccount(secondId, secondName, secondType, currency,
                        secondBalance.setScale(2, RoundingMode.HALF_UP), fakeIban(userId, 2)));

        // Compute from the local list: the maps are only populated below, so calling
        // spendingSummary(...) here would read empty maps and crash on currencyOf.
        YearMonth currentMonth = YearMonth.now();
        BigDecimal spentThisMonth = txns.stream()
                .filter(t -> t.accountId().equals(checkingId))
                .filter(BankTransaction::isSpending)
                .filter(t -> YearMonth.from(t.date()).equals(currentMonth))
                .map(t -> t.amount().abs())
                .reduce(BigDecimal.ZERO, BigDecimal::add)
                .setScale(2, RoundingMode.HALF_UP);
        List<BankCard> userCards = List.of(
                new BankCard("CARD-" + userId.toUpperCase(Locale.ROOT) + "-1", "**** " + (1000 + rnd.nextInt(9000)),
                        "DEBIT", "ACTIVE", bd(3000), spentThisMonth),
                new BankCard("CARD-" + userId.toUpperCase(Locale.ROOT) + "-2", "**** " + (1000 + rnd.nextInt(9000)),
                        "CREDIT", "ACTIVE", bd(5000), bd(0)));

        accounts.put(userId, userAccounts);
        transactions.put(userId, List.copyOf(txns));
        cards.put(userId, userCards);
        upcomingPayments.put(userId, List.copyOf(seedUpcomingPayments(userId, checkingId, currency, today, rnd)));
    }

    private List<UpcomingPayment> seedUpcomingPayments(String userId, String checkingId, String currency,
            LocalDate today, Random rnd) {
        List<UpcomingPayment> payments = new ArrayList<>();
        int[] seq = { 1 };
        // Rent on the 3rd, utilities mid-month, subscriptions at month end.
        LocalDate rentDay = today.withDayOfMonth(3);
        if (rentDay.isBefore(today)) {
            rentDay = rentDay.plusMonths(1);
        }
        payments.add(new UpcomingPayment("UP-" + userId.toUpperCase(Locale.ROOT) + "-" + seq[0]++, checkingId,
                "Landlord", "RENT", bd(userId.equals("carol") ? 1450 : 950), currency, rentDay, "MONTHLY"));
        LocalDate utilitiesDay = today.withDayOfMonth(15);
        if (utilitiesDay.isBefore(today)) {
            utilitiesDay = utilitiesDay.plusMonths(1);
        }
        payments.add(new UpcomingPayment("UP-" + userId.toUpperCase(Locale.ROOT) + "-" + seq[0]++, checkingId,
                "Stadtwerke", "UTILITIES", bd(120 + rnd.nextInt(60)), currency, utilitiesDay, "MONTHLY"));
        LocalDate subsDay = today.withDayOfMonth(Math.min(25, today.lengthOfMonth()));
        if (subsDay.isBefore(today)) {
            subsDay = subsDay.plusMonths(1);
        }
        payments.add(new UpcomingPayment("UP-" + userId.toUpperCase(Locale.ROOT) + "-" + seq[0]++, checkingId,
                "Netflix", "SUBSCRIPTIONS", bd(15.99), currency, subsDay, "MONTHLY"));
        payments.add(new UpcomingPayment("UP-" + userId.toUpperCase(Locale.ROOT) + "-" + seq[0]++, checkingId,
                "Fitness First", "SUBSCRIPTIONS", bd(49.90), currency, subsDay.plusDays(2), "MONTHLY"));
        return payments;
    }

    private void addSpending(List<BankTransaction> txns, int[] seq, Random rnd, String accountId,
            LocalDate date, String currency) {
        String category = SPEND_CATEGORIES[rnd.nextInt(SPEND_CATEGORIES.length)];
        String[] merchants = MERCHANTS.get(category);
        String merchant = merchants[rnd.nextInt(merchants.length)];
        addSpending(txns, seq, rnd, accountId, date, currency, category, merchant);
    }

    private void addSpending(List<BankTransaction> txns, int[] seq, Random rnd, String accountId,
            LocalDate date, String currency, String category, String merchant) {
        BigDecimal amount = bd(-(8 + rnd.nextInt(180)) - rnd.nextInt(100) / 100.0);
        txns.add(txn(seq, accountId, date, amount, currency, merchant, category,
                category.toLowerCase(Locale.ROOT) + " at " + merchant));
    }

    private BankTransaction txn(int[] seq, String accountId, LocalDate date, BigDecimal amount,
            String currency, String merchant, String category, String description) {
        return new BankTransaction("TXN-" + seq[0]++, accountId, date, amount.setScale(2, RoundingMode.HALF_UP),
                currency, merchant, category, description);
    }

    private static BigDecimal bd(double value) {
        return BigDecimal.valueOf(value).setScale(2, RoundingMode.HALF_UP);
    }

    private static String fakeIban(String userId, int n) {
        return "DE" + (10 + n) + "370004" + String.format("%010d", Math.abs((userId + n).hashCode()) % 10_000_000_000L);
    }
}
