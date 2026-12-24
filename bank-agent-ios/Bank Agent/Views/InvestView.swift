//
//  InvestView.swift
//  Bank Agent
//
//  Portfolios per account, active investment plans (pause/resume/cancel), instrument
//  catalogue, monthly plan sheet and recent orders.
//

import SwiftUI

private struct PlanTarget: Identifiable {
    let symbol: String
    var id: String { symbol }
}

@MainActor
struct InvestView: View {
    @EnvironmentObject private var app: AppContext

    @State private var instruments: [Instrument] = []
    @State private var portfolios: [AccountPortfolio] = []
    @State private var plans: [JobDto] = []
    @State private var orders: [OrderRow] = []
    @State private var loading = true
    @State private var planTarget: PlanTarget?
    @State private var planAmount = "200"
    @State private var planDay = 1
    @State private var creating = false
    @State private var actingPlanId: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if loading && portfolios.isEmpty && instruments.isEmpty {
                    ProgressView().tint(.brand).frame(maxWidth: .infinity).padding(.top, 40)
                }

                portfolioSection
                plansSection
                instrumentsSection
                ordersSection
            }
            .padding(14)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .refreshable { await load() }
        .navigationTitle("Invest")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $planTarget) { target in
            planSheet(target)
        }
    }

    // MARK: Sections

    private var portfolioSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Your portfolio")
            if portfolios.isEmpty {
                Text("No investments yet — start a monthly plan below.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
            }
            ForEach(portfolios) { portfolio in
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(portfolio.accountName)\(portfolio.owner != "me" ? " (for \(portfolio.owner))" : "")")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.primaryText)
                    Text("Invested \(Format.money(portfolio.totalInvested, currency: portfolio.currency)) · Value \(Format.money(portfolio.totalValue, currency: portfolio.currency)) · P/L \(Format.signedMoney(portfolio.totalProfitLoss, currency: portfolio.currency))")
                        .font(.caption)
                        .foregroundStyle(Color.secondaryText)
                    ForEach(portfolio.holdings) { holding in
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(holding.symbol)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.brand)
                            Text("\(Format.quantity(holding.quantity)) @ \(Format.money(holding.avgPrice)) → \(Format.money(holding.currentValue)) (P/L \(Format.signedMoney(holding.profitLoss)))")
                                .font(.caption)
                                .foregroundStyle(Color.primaryText)
                        }
                    }
                }
                .card(padding: 12)
            }
        }
    }

    private var plansSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Active investment plans")
            if plans.isEmpty {
                Text("No active plans. Ask the agent “invest 200 every month in VWCE” or start one below.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
            }
            ForEach(plans) { plan in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Plan \(String(plan.id.prefix(8))) — \(plan.status)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.primaryText)
                        Spacer()
                        if actingPlanId == plan.id {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    Text(planSummary(plan))
                        .font(.caption)
                        .foregroundStyle(Color.secondaryText)
                    if let cron = plan.cron, !cron.isEmpty {
                        Text("Schedule: \(cron)")
                            .font(.caption2)
                            .foregroundStyle(Color.secondaryText)
                    }
                    HStack(spacing: 16) {
                        Button(plan.status == "PAUSED" ? "Resume" : "Pause") {
                            Task { await act(plan, plan.status == "PAUSED" ? "resume" : "pause") }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.brand)
                        .disabled(actingPlanId != nil)
                        .accessibilityLabel(plan.status == "PAUSED" ? "Resume plan" : "Pause plan")
                        Button("Cancel", role: .destructive) {
                            Task { await act(plan, "cancel") }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.danger)
                        .disabled(actingPlanId != nil)
                        .accessibilityLabel("Cancel plan")
                    }
                    .padding(.top, 2)
                }
                .card(padding: 12)
            }
        }
    }

    private var instrumentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Instruments")
            ForEach(instruments) { instrument in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(instrument.symbol) — \(instrument.name)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.primaryText)
                        Spacer(minLength: 8)
                        Text(Format.money(instrument.price, currency: instrument.currency))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.primaryText)
                    }
                    Text("\(instrument.kind) · \(instrument.sector) · day \(instrument.dayChangePct >= 0 ? "+" : "")\(Format.percent(instrument.dayChangePct))")
                        .font(.caption)
                        .foregroundStyle(instrument.dayChangePct >= 0 ? Color.brand : Color.danger)
                    Button("Start monthly plan") {
                        planAmount = "200"
                        planDay = 1
                        planTarget = PlanTarget(symbol: instrument.symbol)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.brand)
                    .accessibilityLabel("Start monthly plan in \(instrument.symbol)")
                }
                .card(padding: 12)
            }
        }
    }

    private var ordersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Recent orders")
            if orders.isEmpty {
                Text("No orders yet.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
            }
            ForEach(orders.prefix(5)) { order in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(order.symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.brand)
                    Text("\(Format.money(order.amount, currency: order.currency)) @ \(Format.money(order.price)) (\(Format.quantity(order.quantity)))")
                        .font(.caption)
                        .foregroundStyle(Color.primaryText)
                    Spacer()
                    Text(Format.epochLabel(order.createdAt))
                        .font(.caption2)
                        .foregroundStyle(Color.secondaryText)
                }
                .card(padding: 10)
            }
        }
    }

    private func planSummary(_ plan: JobDto) -> String {
        guard let data = plan.payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return plan.payload
        }
        let symbol = object["symbol"] as? String ?? "—"
        let amount = object["amount"] as? String ?? "—"
        let day = (object["dayOfMonth"] as? NSNumber)?.intValue
        return "\(amount) EUR every month in \(symbol)\(day.map { " on day \($0)" } ?? "")"
    }

    // MARK: Sheet

    private func planSheet(_ target: PlanTarget) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Start monthly investment in \(target.symbol)")
                    .font(.headline)
                    .foregroundStyle(Color.primaryText)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Amount per month")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondaryText)
                    TextField("200", text: $planAmount)
                        .keyboardType(.decimalPad)
                        .fieldStyle()
                        .accessibilityLabel("Amount per month")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Day of month (1–28)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondaryText)
                    Picker("Day of month", selection: $planDay) {
                        ForEach(1...28, id: \.self) { day in
                            Text("Day \(day)").tag(day)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel("Day of month")
                }

                Button {
                    guard !creating else { return }
                    Task { await createPlan(target) }
                } label: {
                    if creating {
                        ProgressView().tint(.white)
                    } else {
                        Text("Create plan")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(creating)
                .accessibilityLabel("Create investment plan")

                Text("You can also ask the agent in chat: “invest 200 every month in \(target.symbol)”.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)

                Spacer()
            }
            .padding(18)
            .background(Color.appBackground)
            .navigationTitle("Monthly plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { planTarget = nil }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Actions

    private func load() async {
        guard let user = app.userId else { return }
        async let instrumentsTask = app.backend.listInstruments(userId: user)
        async let portfolioTask = app.backend.getPortfolio(userId: user)
        async let plansTask = app.backend.listInvestPlans(userId: user)
        async let ordersTask = app.backend.listOrders(userId: user, limit: 20)
        do {
            let (inst, pf, pl, ord) = try await (instrumentsTask, portfolioTask, plansTask, ordersTask)
            instruments = inst
            portfolios = pf
            plans = pl
            orders = ord
        } catch {
            app.showToast("Could not load investments")
        }
        loading = false
    }

    private func createPlan(_ target: PlanTarget) async {
        guard let user = app.userId else { return }
        let amountText = planAmount.replacingOccurrences(of: ",", with: ".").trimmed
        guard let value = Double(amountText), value > 0 else {
            app.showToast("Enter a positive amount")
            return
        }
        let day = min(28, max(1, planDay))
        creating = true
        do {
            let accounts = try await app.backend.listAccounts(userId: user)
            let checking = accounts.first(where: { $0.type == "CHECKING" }) ?? accounts.first
            let payload: [String: Any] = [
                "symbol": target.symbol,
                "amount": amountText,
                "fromAccountId": checking?.accountId ?? "",
                "dayOfMonth": day,
            ]
            _ = try await app.backend.createJob(userId: user, body: [
                "type": "invest",
                "payload": AppConfig.jsonString(payload),
                "cron": "0 0 9 \(day) * *",
            ])
            app.showToast("SIP created: \(amountText)/month in \(target.symbol)")
            planTarget = nil
            await load()
        } catch {
            app.showToast("Could not create the plan — \(error.localizedDescription)")
        }
        creating = false
    }

    private func act(_ plan: JobDto, _ action: String) async {
        guard let user = app.userId else { return }
        actingPlanId = plan.id
        do {
            switch action {
            case "pause":
                _ = try await app.backend.pauseInvestPlan(id: plan.id, userId: user)
            case "resume":
                _ = try await app.backend.resumeInvestPlan(id: plan.id, userId: user)
            default:
                _ = try await app.backend.cancelInvestPlan(id: plan.id, userId: user)
                app.showToast("Investment plan cancelled")
            }
            await load()
        } catch {
            app.showToast("Action failed: \(error.localizedDescription)")
        }
        actingPlanId = nil
    }
}
