//
//  AccountsView.swift
//  Bank Agent
//
//  Authoritative accounts, an immediate transfer form with idempotency key and the
//  transfer receipt (old → new balances, duplicate flag) plus recent transfers.
//

import SwiftUI

@MainActor
struct AccountsView: View {
    @EnvironmentObject private var app: AppContext

    @State private var accounts: [AccountRow] = []
    @State private var transfers: [TransferRow] = []
    @State private var loading = true

    @State private var fromAccountId = ""
    @State private var toUserId = ""
    @State private var toAccounts: [AccountRow] = []
    @State private var toAccountId = ""
    @State private var amount = "50"
    @State private var note = ""
    @State private var idempotencyKey = UUID().uuidString
    @State private var submitting = false
    @State private var result: TransferResultDto?
    @State private var payees: [TransferPayee] = []
    @State private var selectedPayeeId = "none"
    @State private var pendingDeletePayee: TransferPayee?
    @State private var submittedToUserId = ""
    @State private var submittedRecipientName = ""
    @State private var submittedAccountName = ""
    @State private var submittedNote = ""

    private var fromAccount: AccountRow? {
        accounts.first(where: { $0.accountId == fromAccountId })
    }

    private var otherUsers: [BankUser] {
        app.users.filter { $0.id != app.userId }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if loading && accounts.isEmpty {
                    ProgressView().tint(.brand).frame(maxWidth: .infinity).padding(.top, 40)
                }

                SectionHeader("Accounts")
                if accounts.isEmpty && !loading {
                    Text("No accounts found for this customer.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondaryText)
                }
                ForEach(accounts) { account in
                    accountCard(account)
                }

                SectionHeader("New transfer")
                transferForm

                if let result {
                    resultCard(result)
                }

                SectionHeader("Recent transfers")
                if transfers.isEmpty {
                    Text("No transfers yet.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondaryText)
                }
                ForEach(transfers) { transfer in
                    transferRow(transfer)
                }
            }
            .padding(14)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .refreshable { await load() }
        .navigationTitle("Accounts & Transfers")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog(
            "Delete saved payee?",
            isPresented: Binding(
                get: { pendingDeletePayee != nil },
                set: { if !$0 { pendingDeletePayee = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletePayee
        ) { payee in
            Button("Delete", role: .destructive) {
                deletePayee(payee)
            }
            Button("Cancel", role: .cancel) { pendingDeletePayee = nil }
        } message: { payee in
            Text("“\(payee.label)” will be removed from your saved payees.")
        }
    }

    // MARK: Accounts

    private func accountCard(_ account: AccountRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(account.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primaryText)
                Spacer()
                Text(account.type.capitalized)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.brand)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.brandSoft, in: Capsule())
            }
            Text(Format.money(account.balance, currency: account.currency))
                .font(.title3.weight(.bold))
                .foregroundStyle(Color.primaryText)
            Text(account.iban)
                .font(.caption.monospaced())
                .foregroundStyle(Color.secondaryText)
                .textSelection(.enabled)
        }
        .card(padding: 13)
    }

    // MARK: Transfer form

    private var transferForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            payeePicker

            pickerRow(title: "From account") {
                Picker("From account", selection: $fromAccountId) {
                    ForEach(accounts) { account in
                        Text("\(account.name) · \(Format.money(account.balance, currency: account.currency))")
                            .tag(account.accountId)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("From account")
            }

            pickerRow(title: "Recipient") {
                Picker("Recipient", selection: Binding(
                    get: { toUserId },
                    set: { newValue in
                        guard newValue != toUserId else { return }
                        selectedPayeeId = "none"
                        toUserId = newValue
                        Task { await loadRecipientAccounts() }
                    }
                )) {
                    ForEach(otherUsers) { user in
                        Text(user.displayName).tag(user.id)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("Recipient")
            }

            pickerRow(title: "To account") {
                Picker("To account", selection: $toAccountId) {
                    ForEach(toAccounts) { account in
                        Text("\(account.name) · \(account.type.capitalized)").tag(account.accountId)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("To account")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Amount\(fromAccount.map { " (\($0.currency))" } ?? "")")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                TextField("50.00", text: $amount)
                    .keyboardType(.decimalPad)
                    .fieldStyle()
                    .accessibilityLabel("Transfer amount")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Note (optional)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                TextField("Dinner split", text: $note)
                    .fieldStyle()
                    .accessibilityLabel("Transfer note")
            }

            HStack {
                Text("Idempotency key: \(idempotencyKey.prefix(8))…")
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Button("New key") {
                    idempotencyKey = UUID().uuidString
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.brand)
            }

            Button {
                guard !submitting else { return }
                Task { await submitTransfer() }
            } label: {
                if submitting {
                    ProgressView().tint(.white)
                } else {
                    Text("Send transfer")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(submitting || accounts.isEmpty || otherUsers.isEmpty)
            .accessibilityLabel("Send transfer")
        }
        .card(padding: 14)
    }

    private var payeePicker: some View {
        Group {
            if payees.isEmpty {
                Text("Save a recipient as a payee after a successful transfer to reuse it here.")
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Saved payee")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.secondaryText)
                    HStack(spacing: 8) {
                        Picker("Saved payee", selection: Binding(
                            get: { selectedPayeeId },
                            set: { newValue in
                                selectedPayeeId = newValue
                                if let payee = payees.first(where: { $0.id == newValue }) {
                                    Task { await applyPayee(payee) }
                                }
                            }
                        )) {
                            Text("One-off recipient").tag("none")
                            ForEach(payees) { payee in
                                Text(payee.label).tag(payee.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.brand)
                        .accessibilityLabel("Saved payee")

                        Spacer(minLength: 8)

                        if let payee = payees.first(where: { $0.id == selectedPayeeId }) {
                            Button(role: .destructive) {
                                pendingDeletePayee = payee
                            } label: {
                                Label("Delete", systemImage: "trash")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.danger)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete payee \(payee.recipientName)")
                        }
                    }
                }
            }
        }
    }

    private func pickerRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.secondaryText)
            Spacer()
            content()
                .tint(.brand)
        }
    }

    private func resultCard(_ result: TransferResultDto) -> some View {
        let saved = matchingPayee(for: result)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: result.duplicate ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill")
                    .foregroundStyle(result.duplicate ? Color.warning : Color.brand)
                Text(result.duplicate ? "Duplicate request — no money moved" : "Transfer completed")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primaryText)
            }
            LabeledRow(label: "Amount", value: Format.money(result.amount, currency: result.currency))
            LabeledRow(label: "Transaction", value: result.txnId)
            LabeledRow(
                label: "Your balance",
                value: "\(Format.money(result.senderOldBalance)) → \(Format.money(result.senderNewBalance, currency: result.currency))"
            )
            LabeledRow(
                label: "Recipient balance",
                value: "\(Format.money(result.recipientOldBalance)) → \(Format.money(result.recipientNewBalance, currency: result.currency))"
            )
            Button {
                savePayee(from: result)
            } label: {
                Label(saved == nil ? "Save as payee" : "Payee saved", systemImage: saved == nil ? "bookmark" : "bookmark.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(saved == nil ? Color.brand : Color.secondaryText)
            }
            .buttonStyle(.plain)
            .disabled(saved != nil)
            .padding(.top, 4)
            .accessibilityLabel(saved == nil ? "Save as payee" : "Payee saved")
        }
        .card(padding: 14)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(result.duplicate ? Color.warning.opacity(0.5) : Color.brand.opacity(0.4), lineWidth: 1)
        )
    }

    private func transferRow(_ transfer: TransferRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.money(transfer.amount, currency: transfer.currency))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primaryText)
                Spacer()
                Text(Format.epochLabel(transfer.createdAt))
                    .font(.caption2)
                    .foregroundStyle(Color.secondaryText)
            }
            Text("\(accountName(transfer.fromAccountId, owner: transfer.fromUserId)) → \(accountName(transfer.toAccountId, owner: transfer.toUserId))")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            Text("Sender \(Format.money(transfer.fromOldBalance)) → \(Format.money(transfer.fromNewBalance)) · Recipient \(Format.money(transfer.toOldBalance)) → \(Format.money(transfer.toNewBalance))")
                .font(.caption2)
                .foregroundStyle(Color.secondaryText)
            if let note = transfer.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Color.primaryText)
            }
            Text(transfer.id)
                .font(.caption2.monospaced())
                .foregroundStyle(Color.secondaryText)
        }
        .card(padding: 11)
    }

    private func accountName(_ accountId: String, owner: String) -> String {
        if owner == app.userId, let match = accounts.first(where: { $0.accountId == accountId }) {
            return match.name
        }
        if let match = toAccounts.first(where: { $0.accountId == accountId }) {
            return match.name
        }
        if let user = app.users.first(where: { $0.id == owner }) {
            return "\(user.displayName) · \(accountId)"
        }
        return accountId
    }

    // MARK: Actions

    private func load() async {
        guard let user = app.userId else { return }
        payees = app.storage.getPayees(user)
        if !payees.contains(where: { $0.id == selectedPayeeId }) {
            selectedPayeeId = "none"
        }
        do {
            async let accountsTask = app.backend.listAccounts(userId: user)
            async let transfersTask = app.backend.listTransfers(userId: user)
            let (freshAccounts, freshTransfers) = try await (accountsTask, transfersTask)
            accounts = freshAccounts
            transfers = freshTransfers.sorted { $0.createdAt > $1.createdAt }
        } catch {
            app.showToast("Could not load accounts: \(error.localizedDescription)")
        }
        if fromAccountId.isEmpty || !accounts.contains(where: { $0.accountId == fromAccountId }) {
            fromAccountId = accounts.first(where: { $0.type == "CHECKING" })?.accountId ?? accounts.first?.accountId ?? ""
        }
        if toUserId.isEmpty || !otherUsers.contains(where: { $0.id == toUserId }) {
            toUserId = otherUsers.first?.id ?? ""
        }
        await loadRecipientAccounts()
        loading = false
    }

    private func loadRecipientAccounts(preferredAccountId: String? = nil) async {
        guard !toUserId.isEmpty else {
            toAccounts = []
            toAccountId = ""
            return
        }
        let targetUser = toUserId
        do {
            let list = try await app.backend.listAccounts(userId: targetUser)
            guard toUserId == targetUser else { return }
            toAccounts = list
            if let preferred = preferredAccountId, list.contains(where: { $0.accountId == preferred }) {
                toAccountId = preferred
            } else if !list.contains(where: { $0.accountId == toAccountId }) {
                toAccountId = list.first(where: { $0.type == "CHECKING" })?.accountId ?? list.first?.accountId ?? ""
            }
        } catch {
            guard toUserId == targetUser else { return }
            toAccounts = []
            toAccountId = ""
        }
    }

    private func applyPayee(_ payee: TransferPayee) async {
        selectedPayeeId = payee.id
        note = payee.note
        toUserId = payee.toUserId
        await loadRecipientAccounts(preferredAccountId: payee.toAccountId)
    }

    private func matchingPayee(for result: TransferResultDto) -> TransferPayee? {
        guard !submittedToUserId.isEmpty else { return nil }
        let noteText = submittedNote.trimmed
        return payees.first {
            $0.toUserId == submittedToUserId
                && $0.toAccountId == result.toAccountId
                && $0.note.trimmed == noteText
        }
    }

    private func savePayee(from result: TransferResultDto) {
        guard let user = app.userId, !submittedToUserId.isEmpty else { return }
        let noteText = submittedNote.trimmed
        if let existing = matchingPayee(for: result) {
            app.showToast("Payee already saved: \(existing.recipientName)")
            return
        }
        let payee = TransferPayee(
            id: UUID().uuidString.lowercased(),
            recipientName: submittedRecipientName,
            toUserId: submittedToUserId,
            toAccountId: result.toAccountId,
            accountName: submittedAccountName,
            note: noteText
        )
        payees.append(payee)
        app.storage.setPayees(user, payees)
        app.showToast("Payee saved")
    }

    private func deletePayee(_ payee: TransferPayee) {
        guard let user = app.userId else { return }
        payees.removeAll { $0.id == payee.id }
        app.storage.setPayees(user, payees)
        if selectedPayeeId == payee.id {
            selectedPayeeId = "none"
        }
        pendingDeletePayee = nil
        app.showToast("Payee deleted")
    }

    private func submitTransfer() async {
        guard let user = app.userId else { return }
        let amountText = amount.replacingOccurrences(of: ",", with: ".").trimmed
        guard let value = Double(amountText), value > 0 else {
            app.showToast("Enter a positive amount")
            return
        }
        guard !fromAccountId.isEmpty, !toUserId.isEmpty, !toAccountId.isEmpty else {
            app.showToast("Choose the accounts for the transfer")
            return
        }
        submitting = true
        let submittedRecipientId = toUserId
        let submittedAccount = toAccounts.first(where: { $0.accountId == toAccountId })
        let recipientName = app.users.first(where: { $0.id == submittedRecipientId })?.displayName ?? submittedRecipientId
        let noteText = note.trimmed
        do {
            let res = try await app.backend.createTransfer(
                userId: user,
                fromAccountId: fromAccountId,
                toUserId: submittedRecipientId,
                toAccountId: toAccountId,
                amount: amountText,
                currency: fromAccount?.currency,
                note: noteText.isEmpty ? nil : noteText,
                idempotencyKey: idempotencyKey
            )
            result = res
            submittedToUserId = submittedRecipientId
            submittedRecipientName = recipientName
            submittedAccountName = submittedAccount?.name ?? res.toAccountId
            submittedNote = noteText
            note = ""
            await load()
            app.showToast(res.duplicate ? "Duplicate request — no money moved" : "Transfer completed")
        } catch {
            app.showToast(error.localizedDescription)
        }
        submitting = false
    }
}
