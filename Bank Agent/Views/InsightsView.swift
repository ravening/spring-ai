//
//  InsightsView.swift
//  Bank Agent
//
//  Stored proactive-agent insights with category filter chips, collapsible
//  spending trend charts (Swift Charts) and rich detail boxes.
//

import SwiftUI
import Charts

private struct InsightTypeMeta {
    let icon: String
    let label: String
}

private let insightTypeOrder = [
    "SPENDING", "WEEKLY_SPENDING", "YEARLY_SPENDING", "UPCOMING",
    "PORTFOLIO", "MONTHLY", "MARKET", "KIDS",
]

private let insightTypeMeta: [String: InsightTypeMeta] = [
    "SPENDING": InsightTypeMeta(icon: "creditcard", label: "Spending"),
    "WEEKLY_SPENDING": InsightTypeMeta(icon: "leaf", label: "Weekly digest"),
    "YEARLY_SPENDING": InsightTypeMeta(icon: "calendar", label: "Yearly summary"),
    "UPCOMING": InsightTypeMeta(icon: "calendar.badge.clock", label: "Upcoming payments"),
    "PORTFOLIO": InsightTypeMeta(icon: "chart.line.uptrend.xyaxis", label: "Investments"),
    "MONTHLY": InsightTypeMeta(icon: "doc.text", label: "Monthly insight"),
    "MARKET": InsightTypeMeta(icon: "globe.europe.africa", label: "Market"),
    "KIDS": InsightTypeMeta(icon: "figure.and.child.holdinghands", label: "Kids"),
]

private struct InsightProjection {
    let available: Bool
    let reason: String?
    let symbol: String
    let currency: String
    let invested: Double
    let beginningValue: Double
    let beginningGain: Double
    let beginningPct: Double
    let transactionValue: Double
    let transactionGain: Double
    let transactionPct: Double
}

private struct InsightDetail {
    let unknownText: String?
    let projections: [InsightProjection]
    let disclaimer: String?
}

// MARK: - Spending trends

private struct MonthlySpendingBar: Identifiable, Equatable {
    let month: String
    let label: String
    let value: Double
    let currency: String

    var id: String { "\(month)-\(currency)" }
}

private struct CategorySpendingBar: Identifiable, Equatable {
    let category: String
    let label: String
    let value: Double
    let currency: String

    var id: String { "\(category)-\(currency)" }
}

private struct SpendingTrends {
    var monthly: [MonthlySpendingBar] = []
    var categories: [CategorySpendingBar] = []

    var isEmpty: Bool { monthly.isEmpty && categories.isEmpty }
}

private struct MonthlyEntry {
    let createdAt: Int64
    let id: Int
    let currency: String
    let value: Double
}

private struct CategorySnapshot {
    let createdAt: Int64
    let id: Int
    let categories: [String: [String: Double]]
}

/// Builds chart series from the stored insight details (`detail` JSON):
/// monthly totals from MONTHLY/SPENDING details and the category breakdown from
/// the most recent detail that carries category totals.
private enum SpendingTrendBuilder {
    static func build(from insights: [ProactiveInsight]) -> SpendingTrends {
        var monthlyEntries: [String: MonthlyEntry] = [:]
        var snapshots: [CategorySnapshot] = []

        for insight in insights {
            guard let object = jsonObject(insight.detail) else { continue }

            if let month = stringValue(object["month"]),
               let value = doubleValue(object["spending"]) ?? doubleValue(object["spent"]),
               value > 0 {
                let currency = stringValue(object["currency"]) ?? "EUR"
                let candidate = MonthlyEntry(
                    createdAt: insight.createdAt,
                    id: insight.id,
                    currency: currency,
                    value: value
                )
                if let existing = monthlyEntries[month] {
                    let isNewer = candidate.createdAt > existing.createdAt
                        || (candidate.createdAt == existing.createdAt && candidate.id > existing.id)
                    if isNewer { monthlyEntries[month] = candidate }
                } else {
                    monthlyEntries[month] = candidate
                }
            }

            if let rawCategories = object["categories"] as? [String: Any] {
                let parsed = parseCategories(rawCategories)
                if !parsed.isEmpty {
                    snapshots.append(CategorySnapshot(
                        createdAt: insight.createdAt,
                        id: insight.id,
                        categories: parsed
                    ))
                }
            }
        }

        // Monthly bar chart: use the dominant currency across stored monthly totals.
        var monthlyCurrencyTotals: [String: Double] = [:]
        for entry in monthlyEntries.values {
            monthlyCurrencyTotals[entry.currency, default: 0] += entry.value
        }
        let monthlyCurrency = monthlyCurrencyTotals.sorted {
            $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key
        }.first?.key ?? ""

        var monthlyBars: [MonthlySpendingBar] = []
        if !monthlyCurrency.isEmpty {
            let recentMonths = monthlyEntries.keys.sorted().suffix(12)
            for month in recentMonths {
                guard let entry = monthlyEntries[month], entry.currency == monthlyCurrency else { continue }
                monthlyBars.append(MonthlySpendingBar(
                    month: month,
                    label: monthLabel(month),
                    value: entry.value,
                    currency: entry.currency
                ))
            }
        }

        // Category breakdown: latest insight snapshot with category totals.
        var categoryBars: [CategorySpendingBar] = []
        if let latest = snapshots.sorted(by: {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id
        }).first {
            var categoryCurrencyTotals: [String: Double] = [:]
            for amounts in latest.categories.values {
                for (currency, amount) in amounts {
                    categoryCurrencyTotals[currency, default: 0] += amount
                }
            }
            let currency = categoryCurrencyTotals.sorted {
                $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key
            }.first?.key ?? ""
            if !currency.isEmpty {
                for (category, amounts) in latest.categories {
                    guard let value = amounts[currency], value > 0 else { continue }
                    categoryBars.append(CategorySpendingBar(
                        category: category,
                        label: categoryLabel(category),
                        value: value,
                        currency: currency
                    ))
                }
                categoryBars.sort {
                    $0.value != $1.value
                        ? $0.value > $1.value
                        : $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
                }
            }
        }

        return SpendingTrends(monthly: monthlyBars, categories: categoryBars)
    }

    private static func jsonObject(_ raw: String?) -> [String: Any]? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let text = value as? String, !text.trimmed.isEmpty { return text.trimmed }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text.trimmed) }
        return nil
    }

    private static func parseCategories(_ raw: [String: Any]) -> [String: [String: Double]] {
        var parsed: [String: [String: Double]] = [:]
        for (category, value) in raw {
            guard let entry = value as? [String: Any],
                  let amounts = entry["amountsByCurrency"] as? [String: Any] else { continue }
            var converted: [String: Double] = [:]
            for (currency, amount) in amounts {
                if let number = doubleValue(amount), number > 0 {
                    converted[currency] = number
                }
            }
            if !converted.isEmpty { parsed[category] = converted }
        }
        return parsed
    }

    private static func monthLabel(_ month: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.dateFormat = "yyyy-MM"
        guard let date = parser.date(from: month) else { return month }
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        return formatter.string(from: date)
    }

    private static func categoryLabel(_ raw: String) -> String {
        switch raw.uppercased() {
        case "GROCERY", "GROCERIES": return "Groceries"
        case "RESTAURANT", "RESTAURANTS": return "Restaurants"
        case "FAST_FOOD", "JUNK_FOOD": return "Fast food"
        case "HEALTH": return "Health"
        case "HOTEL", "HOTELS": return "Hotels"
        case "TRANSPORT": return "Transport"
        case "UTILITIES": return "Utilities"
        case "ENTERTAINMENT": return "Entertainment"
        case "SHOPPING": return "Shopping"
        case "SUBSCRIPTION": return "Subscriptions"
        case "TRANSFER": return "Transfers"
        case "INCOME": return "Income"
        case "NECESSITIES": return "Necessities"
        case "DISCRETIONARY": return "Other discretionary"
        case "EXCLUDED": return "Excluded"
        case "OTHER": return "Other"
        case "UNKNOWN": return "Unclassified"
        default:
            return raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func compactAmount(_ amount: Double) -> String {
        let magnitude = abs(amount)
        if magnitude >= 1_000_000 {
            return String(format: "%.1fM", amount / 1_000_000)
        }
        if magnitude >= 1_000 {
            return String(format: "%.1fk", amount / 1_000)
        }
        return String(format: "%.0f", amount)
    }
}

@MainActor
struct InsightsView: View {
    @EnvironmentObject private var app: AppContext
    @State private var items: [ProactiveInsight] = []
    @State private var monthlyBars: [MonthlySpendingBar] = []
    @State private var categoryBars: [CategorySpendingBar] = []
    @State private var filter: String?
    @State private var loading = true
    @State private var trendsExpanded = true

    private var types: [String] {
        let present = Set(items.map(\.type))
        let known = insightTypeOrder.filter { present.contains($0) }
        let extras = present.subtracting(known).sorted()
        return known + extras
    }

    private var filtered: [ProactiveInsight] {
        guard let filter else { return items }
        return items.filter { $0.type == filter }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterRow
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if loading && items.isEmpty {
                        ProgressView()
                            .tint(.brand)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else {
                        spendingTrendsSection

                        if filtered.isEmpty {
                            EmptyStateView(
                                icon: "lightbulb",
                                title: "No insights yet",
                                message: app.settings.notificationsEnabled
                                    ? "The proactive agent analyzes your account in the background and results appear here."
                                    : "Notifications are muted, but insights are still analyzed in the background and will appear here."
                            )
                            .padding(.top, 18)
                        } else {
                            ForEach(filtered) { item in
                                card(item)
                            }
                        }
                    }
                }
                .padding(14)
            }
            .refreshable { await load() }
        }
        .background(Color.appBackground)
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(label: "All", selected: filter == nil) { filter = nil }
                ForEach(types, id: \.self) { type in
                    let meta = insightTypeMeta[type] ?? InsightTypeMeta(icon: "bell", label: type)
                    Chip(label: "\(meta.label)", selected: filter == type) {
                        filter = filter == type ? nil : type
                    }
                    .accessibilityLabel(meta.label)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .background(Color.cardBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: Spending trends

    private var spendingTrendsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    trendsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.brand)
                    Text("Spending trends")
                        .font(.headline)
                        .foregroundStyle(Color.primaryText)
                    Spacer()
                    Image(systemName: trendsExpanded ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(trendsExpanded ? "Collapse spending trends" : "Expand spending trends")

            if trendsExpanded {
                let trends = SpendingTrends(monthly: monthlyBars, categories: categoryBars)
                if trends.isEmpty {
                    spendingEmptyState
                } else {
                    if !monthlyBars.isEmpty {
                        monthlySpendingChart
                    }
                    if !categoryBars.isEmpty {
                        categorySpendingChart
                    }
                }
            }
        }
        .card(padding: 14)
    }

    private var spendingEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .font(.title3)
                .foregroundStyle(Color.secondaryText)
            Text("No spending data yet")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primaryText)
            Text("Spending charts appear once insight details include monthly totals or category breakdowns.")
                .font(.footnote)
                .foregroundStyle(Color.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private var monthlySpendingChart: some View {
        let currency = monthlyBars.last?.currency ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            Text("Monthly spending")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.primaryText)
            Text("Total per month\(currency.isEmpty ? "" : " (\(currency))")")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)

            Chart(monthlyBars) { bar in
                BarMark(
                    x: .value("Month", bar.label),
                    y: .value("Spent", bar.value)
                )
                .foregroundStyle(Color.brand.gradient)
                .cornerRadius(4)
                .accessibilityLabel(bar.label)
                .accessibilityValue(Format.money(bar.value, currency: bar.currency))
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { value in
                    AxisGridLine()
                        .foregroundStyle(Color.appSeparator.opacity(0.4))
                    AxisValueLabel {
                        if let label = value.as(String.self) {
                            Text(label)
                                .font(.caption2)
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                        .foregroundStyle(Color.appSeparator.opacity(0.4))
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(SpendingTrendBuilder.compactAmount(amount))
                                .font(.caption2)
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                }
            }
            .frame(height: 180)
            .padding(.top, 4)
            .accessibilityLabel("Monthly spending bar chart")
        }
    }

    private var categorySpendingChart: some View {
        let currency = categoryBars.first?.currency ?? ""
        let chartHeight = max(140, CGFloat(categoryBars.count) * 30 + 44)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Category breakdown")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.primaryText)
            Text("Latest insight snapshot\(currency.isEmpty ? "" : " (\(currency))")")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)

            Chart(categoryBars) { bar in
                BarMark(
                    x: .value("Spent", bar.value),
                    y: .value("Category", bar.label)
                )
                .foregroundStyle(Color.brand.gradient)
                .cornerRadius(4)
                .accessibilityLabel(bar.label)
                .accessibilityValue(Format.money(bar.value, currency: bar.currency))
            }
            .chartXAxis {
                AxisMarks(position: .bottom, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                        .foregroundStyle(Color.appSeparator.opacity(0.4))
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(SpendingTrendBuilder.compactAmount(amount))
                                .font(.caption2)
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisValueLabel {
                        if let label = value.as(String.self) {
                            Text(label)
                                .font(.caption)
                                .foregroundStyle(Color.primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                }
            }
            .frame(height: chartHeight)
            .padding(.top, 4)
            .accessibilityLabel("Category breakdown bar chart")
        }
    }

    // MARK: Insight cards

    private func card(_ item: ProactiveInsight) -> some View {
        let meta = insightTypeMeta[item.type] ?? InsightTypeMeta(icon: "bell", label: item.type)
        let detail = parseDetail(item.detail)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: meta.icon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.brand)
                Text(item.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primaryText)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(Format.epochLabel(item.createdAt))
                    .font(.caption2)
                    .foregroundStyle(Color.secondaryText)
            }
            MarkdownView(content: item.body)
            if let detail {
                detailBox(detail)
            }
        }
        .card(padding: 14)
    }

    private func detailBox(_ detail: InsightDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let unknown = detail.unknownText {
                Text(unknown)
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
            }
            if !detail.projections.isEmpty {
                Text("Hypothetical scenarios")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.brand)
                ForEach(Array(detail.projections.enumerated()), id: \.offset) { _, projection in
                    if !projection.available {
                        Text("\(projection.currency): \(projection.reason ?? "Projection unavailable")")
                            .font(.caption)
                            .foregroundStyle(Color.secondaryText)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(projection.symbol) · \(projection.currency)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.primaryText)
                            Text("Relevant spending: \(Format.money(projection.invested, currency: projection.currency))")
                                .font(.caption)
                                .foregroundStyle(Color.primaryText)
                            Text("January 1 lump sum: \(Format.money(projection.beginningValue, currency: projection.currency)) (\(Format.signedMoney(projection.beginningGain, currency: projection.currency)), \(Format.percent(projection.beginningPct)))")
                                .font(.caption)
                                .foregroundStyle(Color.primaryText)
                            Text("Each purchase date: \(Format.money(projection.transactionValue, currency: projection.currency)) (\(Format.signedMoney(projection.transactionGain, currency: projection.currency)), \(Format.percent(projection.transactionPct)))")
                                .font(.caption)
                                .foregroundStyle(Color.primaryText)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            if let disclaimer = detail.disclaimer {
                Text(disclaimer)
                    .font(.caption2)
                    .foregroundStyle(Color.secondaryText)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brandSoft.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: Loading

    private func load() async {
        guard let userId = app.userId else { return }
        do {
            let loaded = try await app.backend.getInsights(userId: userId, type: nil, limit: 100)
            items = loaded
            let trends = SpendingTrendBuilder.build(from: loaded)
            monthlyBars = trends.monthly
            categoryBars = trends.categories
        } catch {
            app.showToast("Could not load insights")
        }
        loading = false
    }

    private func parseDetail(_ raw: String?) -> InsightDetail? {
        guard let raw, let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let unknownCount = (object["unknownCount"] as? NSNumber)?.intValue ?? 0
        var unknownText: String?
        if unknownCount > 0 {
            let byCurrency = object["unknownByCurrency"] as? [String: Any] ?? [:]
            let parts = byCurrency.compactMap { key, value -> String? in
                guard let number = value as? NSNumber else { return nil }
                return Format.money(number.doubleValue, currency: key)
            }.sorted()
            unknownText = "\(unknownCount) unclassified transactions (\(parts.joined(separator: ", "))) are excluded from category comparisons."
        }

        var projections: [InsightProjection] = []
        if let rawProjections = object["projections"] as? [[String: Any]] {
            for item in rawProjections {
                let available = (item["available"] as? Bool) ?? false
                let symbol = item["symbol"] as? String ?? ""
                let currency = item["currency"] as? String ?? ""
                func number(_ key: String) -> Double {
                    (item[key] as? NSNumber)?.doubleValue ?? 0
                }
                projections.append(InsightProjection(
                    available: available,
                    reason: item["reason"] as? String,
                    symbol: symbol,
                    currency: currency,
                    invested: number("invested"),
                    beginningValue: number("beginningOfYearValue"),
                    beginningGain: number("beginningOfYearGain"),
                    beginningPct: number("beginningOfYearReturnPct"),
                    transactionValue: number("transactionDateValue"),
                    transactionGain: number("transactionDateGain"),
                    transactionPct: number("transactionDateReturnPct")
                ))
            }
        }

        guard !projections.isEmpty || unknownCount > 0 else { return nil }
        return InsightDetail(
            unknownText: unknownText,
            projections: projections,
            disclaimer: object["disclaimer"] as? String
        )
    }
}
