//
//  FamilyPortfolioView.swift
//  Bank Agent
//
//  Household investment summary grouped per member with an allocation chart.
//

import SwiftUI
import Charts

private struct AllocationSlice: Identifiable {
    let symbol: String
    let value: Double
    var id: String { symbol }
}

private struct MemberGroup: Identifiable {
    let id: String
    let name: String
    let portfolios: [AccountPortfolio]
    let totalValue: Double
    let totalInvested: Double
    let totalProfitLoss: Double
    let currency: String
}

@MainActor
struct FamilyPortfolioView: View {
    @EnvironmentObject private var app: AppContext

    @State private var summary: FamilySummary?
    @State private var portfolios: [AccountPortfolio] = []
    @State private var loading = true

    private var groups: [MemberGroup] {
        let grouped = Dictionary(grouping: portfolios, by: { $0.owner })
        return grouped.map { owner, items in
            let value = items.reduce(0) { $0 + $1.totalValue }
            let invested = items.reduce(0) { $0 + $1.totalInvested }
            let currency = items.first?.currency ?? "EUR"
            let name = owner == "me" ? (app.currentUser?.displayName ?? "You") : owner
            return MemberGroup(
                id: owner,
                name: owner == "me" ? "\(name) (you)" : name,
                portfolios: items.sorted { $0.accountId < $1.accountId },
                totalValue: value,
                totalInvested: invested,
                totalProfitLoss: value - invested,
                currency: currency
            )
        }
        .sorted { lhs, rhs in
            if lhs.id == "me" { return true }
            if rhs.id == "me" { return false }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private var allocation: [AllocationSlice] {
        var totals: [String: Double] = [:]
        for portfolio in portfolios {
            for holding in portfolio.holdings where holding.currentValue > 0 {
                totals[holding.symbol, default: 0] += holding.currentValue
            }
        }
        return totals.map { AllocationSlice(symbol: $0.key, value: $0.value) }
            .sorted { $0.value > $1.value }
    }

    private var palette: [Color] {
        [.brand, .orange, .blue, .purple, .teal, .pink, .yellow, .indigo]
    }

    private var colorMap: [String: Color] {
        var map: [String: Color] = [:]
        for (index, slice) in allocation.enumerated() {
            map[slice.symbol] = palette[index % palette.count]
        }
        return map
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if loading && portfolios.isEmpty {
                    ProgressView().tint(.brand).frame(maxWidth: .infinity).padding(.top, 40)
                } else if portfolios.isEmpty {
                    EmptyStateView(
                        icon: "person.3",
                        title: "No family investments yet",
                        message: "Holdings from your own portfolio and custodial kids accounts appear here."
                    )
                } else {
                    householdCard
                    if !allocation.isEmpty {
                        allocationCard
                    }
                    SectionHeader("Members")
                    ForEach(groups) { group in
                        memberCard(group)
                    }
                }
            }
            .padding(14)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .refreshable { await load() }
        .navigationTitle("Family Portfolio")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var householdCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Household summary")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.secondaryText)
            Text(Format.money(summary?.totalValue ?? 0, currency: "EUR"))
                .font(.title.weight(.bold))
                .foregroundStyle(Color.primaryText)
            Text("Invested \(Format.money(summary?.totalInvested ?? 0, currency: "EUR")) · P/L \(Format.signedMoney(summary?.totalProfitLoss ?? 0, currency: "EUR"))")
                .font(.footnote)
                .foregroundStyle(Color.primaryText)
            Text("\(summary?.accounts ?? portfolios.count) account(s) across \(groups.count) member(s)")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
        }
        .card(padding: 16)
    }

    private var allocationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Allocation by holding")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.secondaryText)
            Chart(allocation) { slice in
                SectorMark(
                    angle: .value("Value", slice.value),
                    innerRadius: .ratio(0.58),
                    angularInset: 1.5
                )
                .cornerRadius(4)
                .foregroundStyle(colorMap[slice.symbol] ?? .brand)
            }
            .chartLegend(.hidden)
            .frame(height: 190)
            .accessibilityLabel("Allocation chart by holding")

            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(allocation.enumerated()), id: \.element.id) { _, slice in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(colorMap[slice.symbol] ?? .brand)
                            .frame(width: 9, height: 9)
                        Text(slice.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.primaryText)
                        Spacer()
                        Text(Format.money(slice.value, currency: "EUR"))
                            .font(.caption)
                            .foregroundStyle(Color.primaryText)
                        Text(shareLabel(slice.value))
                            .font(.caption2)
                            .foregroundStyle(Color.secondaryText)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        }
        .card(padding: 14)
    }

    private func memberCard(_ group: MemberGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(group.name, systemImage: group.id == "me" ? "person.fill" : "figure.child")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primaryText)
                Spacer()
                Text(Format.money(group.totalValue, currency: group.currency))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primaryText)
            }
            Text("Accounts: \(group.portfolios.count) · Invested \(Format.money(group.totalInvested, currency: group.currency)) · P/L \(Format.signedMoney(group.totalProfitLoss, currency: group.currency))")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)

            ForEach(group.portfolios) { portfolio in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(portfolio.accountName)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.primaryText)
                        Spacer()
                        Text(Format.money(portfolio.totalValue, currency: portfolio.currency))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.primaryText)
                    }
                    if portfolio.holdings.isEmpty {
                        Text("No holdings yet")
                            .font(.caption)
                            .foregroundStyle(Color.secondaryText)
                    }
                    ForEach(portfolio.holdings) { holding in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(holding.symbol)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.brand)
                            Text("\(Format.quantity(holding.quantity)) units · value \(Format.money(holding.currentValue)) · P/L \(Format.signedMoney(holding.profitLoss))")
                                .font(.caption)
                                .foregroundStyle(Color.primaryText)
                        }
                    }
                }
                .padding(10)
                .background(Color.appBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .card(padding: 14)
    }

    private func shareLabel(_ value: Double) -> String {
        let total = allocation.reduce(0) { $0 + $1.value }
        guard total > 0 else { return "" }
        return String(format: "%.0f%%", value / total * 100)
    }

    private func load() async {
        guard let user = app.userId else { return }
        do {
            async let summaryTask = app.backend.getFamilySummary(userId: user)
            async let portfolioTask = app.backend.getPortfolio(userId: user)
            let (family, list) = try await (summaryTask, portfolioTask)
            summary = family
            portfolios = list
        } catch {
            app.showToast("Could not load the family portfolio")
        }
        loading = false
    }
}
