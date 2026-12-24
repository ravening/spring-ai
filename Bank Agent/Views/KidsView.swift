//
//  KidsView.swift
//  Bank Agent
//
//  Custodial kids accounts with a compounding projection chart (Swift Charts) and
//  deposits from the primary checking account.
//

import SwiftUI
import Charts

@MainActor
struct KidsView: View {
    @EnvironmentObject private var app: AppContext

    @State private var accounts: [KidsAccount] = []
    @State private var projection: [ProjectionPoint] = []
    @State private var selected: KidsAccount?
    @State private var showOpenSheet = false
    @State private var childName = ""
    @State private var birthDate = "2018-01-01"
    @State private var depositAmount = "100"
    @State private var loading = true
    @State private var busy = false
    @State private var depositing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    showOpenSheet = true
                } label: {
                    Label("Open kids account", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityLabel("Open kids account")

                if loading && accounts.isEmpty {
                    ProgressView().tint(.brand).frame(maxWidth: .infinity).padding(.top, 30)
                } else if accounts.isEmpty {
                    EmptyStateView(
                        icon: "figure.and.child.holdinghands",
                        title: "No kids accounts yet",
                        message: "Open one for your child — you control it until they turn 18."
                    )
                } else {
                    ForEach(accounts) { account in
                        accountCard(account)
                    }
                }

                if let selected {
                    detailSection(selected)
                }
            }
            .padding(14)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .refreshable { await load() }
        .navigationTitle("Kids")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $showOpenSheet) {
            openSheet
        }
    }

    // MARK: Account cards

    private func accountCard(_ account: KidsAccount) -> some View {
        Button {
            Task { await open(account) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Label(account.childName, systemImage: "figure.child")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.primaryText)
                    Spacer()
                    Text(account.adult ? "adult" : "parent-controlled until 18")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(account.adult ? Color.brand : Color.warning)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((account.adult ? Color.brandSoft : Color.warning.opacity(0.14)), in: Capsule())
                }
                Text("Balance: \(Format.money(account.balance, currency: account.currency)) · born \(account.birthDate)")
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
                if selected?.accountId == account.accountId {
                    Text("Selected — see projection below")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.brand)
                }
            }
            .card(padding: 14)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Kids account for \(account.childName), balance \(Format.money(account.balance, currency: account.currency))")
    }

    // MARK: Detail + chart

    private func detailSection(_ account: KidsAccount) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("\(account.childName) — projection of 100/month at 7%/year")

            if projection.isEmpty {
                Text("Projection unavailable right now.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
            } else {
                Chart(projection) { point in
                    AreaMark(
                        x: .value("Years", point.year),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.brand.opacity(0.28), Color.brand.opacity(0.03)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("Years", point.year),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(Color.brand)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .interpolationMethod(.catmullRom)
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let year = value.as(Int.self) {
                                Text("\(year)y")
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(height: 190)
                .padding(10)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Compounding projection chart for \(account.childName)")

                if let last = projection.last {
                    Text("In \(projection.count) years (age 18): about \(Format.money(last.value, currency: account.currency))")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.primaryText)
                }
            }

            HStack(spacing: 10) {
                TextField("100", text: $depositAmount)
                    .keyboardType(.decimalPad)
                    .fieldStyle()
                    .frame(maxWidth: 120)
                    .accessibilityLabel("Deposit amount")
                Button {
                    guard !depositing else { return }
                    Task { await deposit(account) }
                } label: {
                    if depositing {
                        ProgressView().tint(.white)
                    } else {
                        Text("Deposit")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(depositing)
                .accessibilityLabel("Deposit to kids account")
            }
            Text("Deposits come from your primary checking account.")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
        }
    }

    // MARK: Open sheet

    private var openSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Open a custodial kids account")
                    .font(.headline)
                    .foregroundStyle(Color.primaryText)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Child's name")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondaryText)
                    TextField("Emma", text: $childName)
                        .fieldStyle()
                        .accessibilityLabel("Child name")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Birth date (yyyy-MM-dd)")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondaryText)
                    TextField("2018-01-01", text: $birthDate)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.numbersAndPunctuation)
                        .fieldStyle()
                        .accessibilityLabel("Birth date")
                }

                Button {
                    guard !busy else { return }
                    Task { await create() }
                } label: {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Text("Open account")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
                .accessibilityLabel("Create kids account")

                Spacer()
            }
            .padding(18)
            .background(Color.appBackground)
            .navigationTitle("Kids account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { showOpenSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Actions

    private func load() async {
        guard let user = app.userId else { return }
        do {
            let fresh = try await app.backend.listKidsAccounts(userId: user)
            accounts = fresh
            if let current = selected, let updated = fresh.first(where: { $0.accountId == current.accountId }) {
                selected = updated
            } else if let current = selected, !fresh.contains(where: { $0.accountId == current.accountId }) {
                selected = nil
                projection = []
            }
        } catch {
            app.showToast("Could not load kids accounts")
        }
        loading = false
    }

    private func open(_ account: KidsAccount) async {
        selected = account
        projection = []
        guard let user = app.userId else { return }
        let age = yearsOld(birthDate: account.birthDate)
        let years = max(1, 18 - age)
        do {
            projection = try await app.backend.kidsProjection(
                userId: user,
                accountId: account.accountId,
                monthlyAmount: 100,
                years: years,
                annualReturnPct: 7
            )
        } catch {
            projection = []
        }
    }

    private func create() async {
        guard let user = app.userId else { return }
        let name = childName.trimmed
        guard !name.isEmpty else {
            app.showToast("Enter the child's name")
            return
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard formatter.date(from: birthDate.trimmed) != nil else {
            app.showToast("Use the date format yyyy-MM-dd")
            return
        }
        busy = true
        do {
            _ = try await app.backend.createKidsAccount(userId: user, childName: name, birthDate: birthDate.trimmed)
            app.showToast("Kids account opened — parent-controlled until 18")
            showOpenSheet = false
            childName = ""
            await load()
        } catch {
            app.showToast("Could not open the account — \(error.localizedDescription)")
        }
        busy = false
    }

    private func deposit(_ account: KidsAccount) async {
        guard let user = app.userId else { return }
        let text = depositAmount.replacingOccurrences(of: ",", with: ".").trimmed
        guard let amount = Double(text), amount > 0 else {
            app.showToast("Enter a positive deposit amount")
            return
        }
        depositing = true
        do {
            let list = try await app.backend.listAccounts(userId: user)
            guard let checking = list.first(where: { $0.type == "CHECKING" }) ?? list.first else {
                app.showToast("No checking account found")
                depositing = false
                return
            }
            _ = try await app.backend.depositToKids(
                userId: user,
                accountId: account.accountId,
                fromAccountId: checking.accountId,
                amount: amount
            )
            app.showToast("Deposited \(Format.money(amount, currency: account.currency)) to \(account.childName)'s account")
            await load()
            if let updated = accounts.first(where: { $0.accountId == account.accountId }) {
                await open(updated)
            }
        } catch {
            app.showToast("Deposit failed — \(error.localizedDescription)")
        }
        depositing = false
    }

    private func yearsOld(birthDate: String) -> Int {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: birthDate) else { return 0 }
        return max(0, Calendar.current.dateComponents([.year], from: date, to: Date()).year ?? 0)
    }
}
