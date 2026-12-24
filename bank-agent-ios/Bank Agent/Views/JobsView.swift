//
//  JobsView.swift
//  Bank Agent
//
//  Scheduled tasks: job list, run history, run now / pause / resume / cancel and a
//  reminder + transfer job creation form matching the REST contract.
//

import SwiftUI

@MainActor
struct JobsView: View {
    @EnvironmentObject private var app: AppContext

    @State private var jobs: [JobDto] = []
    @State private var loading = true
    @State private var showCreate = false
    @State private var details: JobDetails?
    @State private var loadingDetailsId: String?
    @State private var actingJobId: String?
    @State private var pendingCancel: JobDto?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    showCreate = true
                } label: {
                    Label("New scheduled task", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityLabel("New scheduled task")

                if loading && jobs.isEmpty {
                    ProgressView().tint(.brand).frame(maxWidth: .infinity).padding(.top, 30)
                } else if jobs.isEmpty {
                    EmptyStateView(
                        icon: "clock.arrow.circlepath",
                        title: "No scheduled tasks",
                        message: "Create a reminder or a recurring transfer, or ask the agent in chat to schedule one."
                    )
                } else {
                    ForEach(jobs) { job in
                        jobCard(job)
                    }
                }
            }
            .padding(14)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .refreshable { await load() }
        .navigationTitle("Scheduled Tasks")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $showCreate) {
            JobCreateSheet {
                Task { await load() }
            }
            .environmentObject(app)
        }
        .sheet(isPresented: Binding(
            get: { details != nil },
            set: { if !$0 { details = nil } }
        )) {
            if let details {
                detailsSheet(details)
            }
        }
        .confirmationDialog(
            "Cancel this task?",
            isPresented: Binding(get: { pendingCancel != nil }, set: { if !$0 { pendingCancel = nil } }),
            titleVisibility: .visible,
            presenting: pendingCancel
        ) { job in
            Button("Cancel task", role: .destructive) {
                pendingCancel = nil
                Task { await cancelJob(job) }
            }
            Button("Keep it", role: .cancel) { pendingCancel = nil }
        } message: { job in
            Text("The scheduled \(job.type) job \(String(job.id.prefix(8))) will be removed.")
        }
    }

    // MARK: Job cards

    private func jobCard(_ job: JobDto) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await openDetails(job) }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: typeIcon(job.type))
                            .foregroundStyle(Color.brand)
                        Text("\(job.type.capitalized) · \(String(job.id.prefix(8)))")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.primaryText)
                        Spacer()
                        statusBadge(job.status)
                    }
                    Text(scheduleLabel(job))
                        .font(.caption)
                        .foregroundStyle(Color.secondaryText)
                    Text("Last result: \(job.lastResult?.isEmpty == false ? job.lastResult! : "not run yet")")
                        .font(.caption)
                        .foregroundStyle(Color.primaryText)
                        .multilineTextAlignment(.leading)
                    Text("Runs: \(job.runCount ?? 0)\(job.lastRunAt.map { " · last \(Format.epochLabel($0))" } ?? "")")
                        .font(.caption2)
                        .foregroundStyle(Color.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(job.type) job \(String(job.id.prefix(8))), \(job.status). \(scheduleLabel(job))")

            HStack(spacing: 14) {
                Button {
                    Task { await runNow(job) }
                } label: {
                    Label("Run now", systemImage: "bolt.fill")
                }
                .disabled(actingJobId != nil)
                .accessibilityLabel("Run job now")

                Button {
                    Task { await togglePause(job) }
                } label: {
                    Label(job.status == "PAUSED" ? "Resume" : "Pause", systemImage: job.status == "PAUSED" ? "play.fill" : "pause.fill")
                }
                .disabled(actingJobId != nil)
                .accessibilityLabel(job.status == "PAUSED" ? "Resume job" : "Pause job")

                Spacer()

                if actingJobId == job.id {
                    ProgressView().controlSize(.mini)
                }

                Button(role: .destructive) {
                    pendingCancel = job
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(Color.danger)
                }
                .buttonStyle(.plain)
                .disabled(actingJobId != nil)
                .accessibilityLabel("Cancel job")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.brand)
        }
        .card(padding: 13)
    }

    private func statusBadge(_ status: String) -> some View {
        let color: Color
        switch status.uppercased() {
        case "PAUSED": color = .warning
        case "PENDING", "RUNNING": color = .brand
        default: color = .secondaryText
        }
        return Text(status)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func typeIcon(_ type: String) -> String {
        switch type {
        case "invest": return "chart.line.uptrend.xyaxis"
        case "transfer": return "arrow.left.arrow.right"
        default: return "alarm"
        }
    }

    private func scheduleLabel(_ job: JobDto) -> String {
        if let cron = job.cron, !cron.isEmpty { return "Cron: \(cron)" }
        if let runAt = job.runAt { return "Runs at \(Format.epochLabel(runAt))" }
        return "No schedule"
    }

    // MARK: Details sheet

    private func detailsSheet(_ details: JobDetails) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    let job = details.job
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(job.type.capitalized) job")
                                .font(.headline)
                                .foregroundStyle(Color.primaryText)
                            Spacer()
                            statusBadge(job.status)
                        }
                        LabeledRow(label: "Job id", value: job.id)
                        LabeledRow(label: "Schedule", value: scheduleLabel(job))
                        LabeledRow(label: "Runs", value: "\(job.runCount ?? 0)")
                        if let lastRun = job.lastRunAt {
                            LabeledRow(label: "Last run", value: Format.epochLabel(lastRun))
                        }
                        if let createdAt = job.createdAt {
                            LabeledRow(label: "Created", value: Format.epochLabel(createdAt))
                        }
                        if let lastResult = job.lastResult, !lastResult.isEmpty {
                            LabeledRow(label: "Last result", value: lastResult)
                        }
                    }
                    .card(padding: 13)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Payload")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Color.primaryText)
                        Text(prettyPayload(job.payload))
                            .font(.caption.monospaced())
                            .foregroundStyle(Color.secondaryText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .card(padding: 13)

                    HStack(spacing: 10) {
                        Button {
                            Task { await runNow(job) }
                        } label: {
                            Label("Run now", systemImage: "bolt.fill")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(actingJobId != nil)

                        Button {
                            Task { await togglePause(job) }
                        } label: {
                            Label(job.status == "PAUSED" ? "Resume" : "Pause", systemImage: job.status == "PAUSED" ? "play.fill" : "pause.fill")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(actingJobId != nil)

                        Button(role: .destructive) {
                            Task { await cancelJob(job) }
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(Color.danger)
                                .padding(.vertical, 9)
                                .padding(.horizontal, 12)
                                .background(Color.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .disabled(actingJobId != nil)
                        .accessibilityLabel("Cancel job")
                    }

                    SectionHeader("Run history")
                    if details.runs.isEmpty {
                        Text("No runs recorded yet.")
                            .font(.footnote)
                            .foregroundStyle(Color.secondaryText)
                    }
                    ForEach(details.runs) { run in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(run.status)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(run.status.uppercased() == "SUCCESS" ? Color.brand : Color.warning)
                                Spacer()
                                Text(Format.epochLabel(run.startedAt ?? run.scheduledFor))
                                    .font(.caption2)
                                    .foregroundStyle(Color.secondaryText)
                            }
                            if let result = run.result, !result.isEmpty {
                                Text(result)
                                    .font(.caption)
                                    .foregroundStyle(Color.primaryText)
                            }
                            if let finished = run.finishedAt, let started = run.startedAt {
                                Text("Duration: \(max(0, finished - started)) ms")
                                    .font(.caption2)
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                        .card(padding: 10)
                    }
                }
                .padding(14)
                .padding(.bottom, 24)
            }
            .background(Color.appBackground)
            .navigationTitle("Task details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { self.details = nil }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func prettyPayload(_ payload: String) -> String {
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: pretty, encoding: .utf8) else { return payload }
        return text
    }

    // MARK: Actions

    private func load() async {
        guard let user = app.userId else { return }
        do {
            jobs = try await app.backend.listJobs(userId: user, conversationId: nil, status: nil)
        } catch {
            app.showToast("Could not load scheduled tasks")
        }
        loading = false
    }

    private func openDetails(_ job: JobDto) async {
        guard let user = app.userId else { return }
        loadingDetailsId = job.id
        do {
            details = try await app.backend.getJob(id: job.id, userId: user)
        } catch {
            app.showToast(error.localizedDescription)
        }
        loadingDetailsId = nil
    }

    private func refreshAfterAction(jobId: String) async {
        await load()
        if details?.job.id == jobId, let user = app.userId {
            if let fresh = try? await app.backend.getJob(id: jobId, userId: user) {
                details = fresh
            } else {
                details = nil
            }
        }
    }

    private func runNow(_ job: JobDto) async {
        guard let user = app.userId else { return }
        actingJobId = job.id
        do {
            let updated = try await app.backend.runJobNow(id: job.id, userId: user)
            app.showToast("Job executed: \(updated.lastResult ?? "done")")
            await refreshAfterAction(jobId: job.id)
        } catch {
            app.showToast(error.localizedDescription)
        }
        actingJobId = nil
    }

    private func togglePause(_ job: JobDto) async {
        guard let user = app.userId else { return }
        let next = job.status == "PAUSED" ? "PENDING" : "PAUSED"
        actingJobId = job.id
        do {
            _ = try await app.backend.patchJob(id: job.id, userId: user, patch: ["status": next])
            app.showToast(next == "PAUSED" ? "Job paused" : "Job resumed")
            await refreshAfterAction(jobId: job.id)
        } catch {
            app.showToast(error.localizedDescription)
        }
        actingJobId = nil
    }

    private func cancelJob(_ job: JobDto) async {
        guard let user = app.userId else { return }
        actingJobId = job.id
        do {
            try await app.backend.cancelJob(id: job.id, userId: user)
            app.showToast("Job cancelled")
            if details?.job.id == job.id { details = nil }
            await load()
        } catch {
            app.showToast(error.localizedDescription)
        }
        actingJobId = nil
    }
}

// MARK: - Create sheet

@MainActor
private struct JobCreateSheet: View {
    @EnvironmentObject private var app: AppContext
    @Environment(\.dismiss) private var dismiss
    let onCreated: () -> Void

    @State private var type = "reminder"
    @State private var schedule = "once"
    @State private var reminderText = ""
    @State private var runAt = Date().addingTimeInterval(3600)
    @State private var cron = ""
    @State private var amount = "50"
    @State private var note = ""

    @State private var accounts: [AccountRow] = []
    @State private var fromAccountId = ""
    @State private var toUserId = ""
    @State private var toAccounts: [AccountRow] = []
    @State private var toAccountId = ""
    @State private var busy = false

    private var fromAccount: AccountRow? {
        accounts.first(where: { $0.accountId == fromAccountId })
    }

    private var otherUsers: [BankUser] {
        app.users.filter { $0.id != app.userId }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Task type", selection: $type) {
                        Text("Reminder").tag("reminder")
                        Text("Transfer").tag("transfer")
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Task type")

                    if type == "reminder" {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Reminder text")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.secondaryText)
                            TextField("Pay rent", text: $reminderText, axis: .vertical)
                                .lineLimit(2...4)
                                .fieldStyle()
                                .accessibilityLabel("Reminder text")
                        }
                    } else {
                        transferFields
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Schedule")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.secondaryText)
                        Picker("Schedule", selection: $schedule) {
                            Text("Once").tag("once")
                            Text("Recurring").tag("recurring")
                        }
                        .pickerStyle(.segmented)
                        .accessibilityLabel("Schedule type")

                        if schedule == "once" {
                            DatePicker("Run at", selection: $runAt, in: Date()...)
                                .font(.subheadline)
                                .accessibilityLabel("Run at")
                        } else {
                            TextField("0 0 9 1 * *", text: $cron)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .fieldStyle()
                                .accessibilityLabel("Cron expression")
                            Text("Spring cron expression, e.g. `0 0 9 1 * *` for 09:00 on the 1st of each month.")
                                .font(.caption)
                                .foregroundStyle(Color.secondaryText)
                        }
                    }

                    Button {
                        guard !busy else { return }
                        busy = true
                        Task {
                            let created = await createJob()
                            busy = false
                            if created { dismiss() }
                        }
                    } label: {
                        if busy {
                            ProgressView().tint(.white)
                        } else {
                            Text("Create task")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                    .accessibilityLabel("Create task")
                }
                .padding(18)
            }
            .background(Color.appBackground)
            .navigationTitle("New scheduled task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await loadDefaults() }
            .onChange(of: toUserId) { _, _ in
                Task { await loadRecipientAccounts() }
            }
        }
        .presentationDetents([.large])
    }

    private var transferFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("From account")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Picker("From account", selection: $fromAccountId) {
                    ForEach(accounts) { account in
                        Text("\(account.name) · \(Format.money(account.balance, currency: account.currency))").tag(account.accountId)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("From account")
            }
            HStack {
                Text("Recipient")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Picker("Recipient", selection: $toUserId) {
                    ForEach(otherUsers) { user in
                        Text(user.displayName).tag(user.id)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("Recipient")
            }
            HStack {
                Text("To account")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Picker("To account", selection: $toAccountId) {
                    ForEach(toAccounts) { account in
                        Text("\(account.name) · \(account.type.capitalized)").tag(account.accountId)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityLabel("To account")
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Amount\(fromAccount.map { " (\($0.currency))" } ?? "")")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                TextField("50.00", text: $amount)
                    .keyboardType(.decimalPad)
                    .fieldStyle()
                    .accessibilityLabel("Amount")
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Note (optional)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                TextField("Dinner split", text: $note)
                    .fieldStyle()
                    .accessibilityLabel("Transfer note")
            }
        }
    }

    private func loadDefaults() async {
        guard let user = app.userId else { return }
        if let list = try? await app.backend.listAccounts(userId: user) {
            accounts = list
            if fromAccountId.isEmpty || !list.contains(where: { $0.accountId == fromAccountId }) {
                fromAccountId = list.first(where: { $0.type == "CHECKING" })?.accountId ?? list.first?.accountId ?? ""
            }
        }
        if toUserId.isEmpty {
            toUserId = otherUsers.first?.id ?? ""
        }
        await loadRecipientAccounts()
    }

    private func loadRecipientAccounts() async {
        guard !toUserId.isEmpty else {
            toAccounts = []
            toAccountId = ""
            return
        }
        let list = (try? await app.backend.listAccounts(userId: toUserId)) ?? []
        toAccounts = list
        if !list.contains(where: { $0.accountId == toAccountId }) {
            toAccountId = list.first(where: { $0.type == "CHECKING" })?.accountId ?? list.first?.accountId ?? ""
        }
    }

    private func createJob() async -> Bool {
        guard let user = app.userId else { return false }
        var payload: [String: Any]
        if type == "reminder" {
            let text = reminderText.trimmed
            guard !text.isEmpty else {
                app.showToast("Enter the reminder text")
                return false
            }
            payload = ["text": text]
        } else {
            let amountText = amount.replacingOccurrences(of: ",", with: ".").trimmed
            guard let value = Double(amountText), value > 0 else {
                app.showToast("Enter a positive amount")
                return false
            }
            guard !fromAccountId.isEmpty, !toUserId.isEmpty, !toAccountId.isEmpty else {
                app.showToast("Choose the accounts for the transfer")
                return false
            }
            payload = [
                "fromAccountId": fromAccountId,
                "toUserId": toUserId,
                "toAccountId": toAccountId,
                "amount": String(format: "%.2f", value),
                "currency": fromAccount?.currency ?? "EUR",
                "note": note.trimmed,
            ]
        }

        var body: [String: Any] = ["type": type, "payload": AppConfig.jsonString(payload)]
        if schedule == "once" {
            body["runAt"] = Int64(runAt.timeIntervalSince1970 * 1000)
        } else {
            let expression = cron.trimmed
            guard !expression.isEmpty else {
                app.showToast("Enter a cron expression or choose Once")
                return false
            }
            body["cron"] = expression
        }

        do {
            _ = try await app.backend.createJob(userId: user, body: body)
            app.showToast("Scheduled task created")
            onCreated()
            return true
        } catch {
            app.showToast(error.localizedDescription)
            return false
        }
    }
}
