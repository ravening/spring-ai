//
//  DemoBackend.swift
//  Bank Agent
//
//  Seeded on-device demo store. Every screen stays usable when the live backend is
//  unreachable; actions mutate the in-memory store (answers, transfers, jobs, reports).
//

import Foundation
import UIKit

actor DemoBackend: BackendService {
    nonisolated var isDemo: Bool { true }

    struct StoredConversation {
        var id: String
        var userId: String
        var title: String
        var updatedAt: Date
        var messages: [ConversationMessage]
    }

    struct HoldingSeed {
        var symbol: String
        var quantity: Double
        var invested: Double
    }

    private struct PendingRun {
        var status: RunStatus
        var startedAt: Date
    }

    private let users: [BankUser] = DemoSeed.users
    private let instruments: [Instrument] = DemoSeed.instruments
    private var conversations: [String: StoredConversation]
    private var accounts: [String: [AccountRow]]
    private var transfers: [String: [TransferRow]]
    private var transferIdempotency: [String: TransferResultDto]
    private var notifications: [String: [NotificationDto]]
    private var insights: [String: [ProactiveInsight]]
    private var preferences: [String: [String: Bool]]
    private var proactiveSettings: [String: ProactiveSettings]
    private var holdingSeeds: [String: [String: [HoldingSeed]]]
    private var orders: [String: [OrderRow]]
    private var jobs: [String: [JobDto]]
    private var jobRuns: [String: [JobRunDto]]
    private var kidsAccounts: [String: [KidsAccount]]
    private var reports: [String: [ReportRow]]
    private var reportData: [String: Data]
    private var runs: [String: PendingRun] = [:]
    private var documents: [DocumentInfo]
    private var nextNotificationId: Int
    private var nextInsightId: Int
    private var nextSequence: Int

    init() {
        let seed = DemoSeed.build()
        self.conversations = seed.conversations
        self.accounts = seed.accounts
        self.transfers = seed.transfers
        self.transferIdempotency = [:]
        self.notifications = seed.notifications
        self.insights = seed.insights
        self.preferences = seed.preferences
        self.proactiveSettings = seed.proactiveSettings
        self.holdingSeeds = seed.holdingSeeds
        self.orders = seed.orders
        self.jobs = seed.jobs
        self.jobRuns = seed.jobRuns
        self.kidsAccounts = seed.kidsAccounts
        self.reports = seed.reports
        self.reportData = [:]
        self.documents = seed.documents
        self.nextNotificationId = seed.nextNotificationId
        self.nextInsightId = seed.nextInsightId
        self.nextSequence = seed.nextSequence
    }

    // MARK: - Helpers

    private func canonicalUser(_ userId: String) -> String {
        users.contains(where: { $0.id == userId }) ? userId : (users.first?.id ?? "alice")
    }

    private func user(_ id: String) -> BankUser {
        users.first(where: { $0.id == id }) ?? users[0]
    }

    private func isoNow() -> String { DemoSeed.iso(Date()) }

    private func epochMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func jsonString(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private func parseJSON(_ text: String?) -> [String: Any] {
        guard let text, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private func stringValue(_ any: Any?) -> String? {
        if let value = any as? String { return value }
        if let value = any as? NSNumber { return value.stringValue }
        return nil
    }

    private func doubleValue(_ any: Any?) -> Double? {
        if let value = any as? Double { return value }
        if let value = any as? Int { return Double(value) }
        if let value = any as? NSNumber { return value.doubleValue }
        if let value = any as? String { return Double(value) }
        return nil
    }

    private func int64Value(_ any: Any?) -> Int64? {
        if let value = any as? Int64 { return value }
        if let value = any as? Int { return Int64(value) }
        if let value = any as? Double { return Int64(value) }
        if let value = any as? NSNumber { return value.int64Value }
        if let value = any as? String { return Int64(value) }
        return nil
    }

    private func price(for symbol: String) -> Double {
        instruments.first(where: { $0.symbol == symbol })?.price ?? 0
    }

    private func addNotification(
        userId: String,
        conversationId: String = "conv-demo",
        type: String,
        title: String,
        body: String,
        detail: [String: Any]? = nil,
        jobId: String? = nil
    ) {
        nextNotificationId += 1
        let item = NotificationDto(
            id: nextNotificationId,
            userId: userId,
            conversationId: conversationId,
            type: type,
            title: title,
            body: body,
            detail: detail.map { jsonString($0) },
            jobId: jobId,
            read: false,
            createdAt: epochMs()
        )
        notifications[userId, default: []].append(item)
    }

    private func addTransferRow(
        fromUserId: String,
        fromAccountId: String,
        toUserId: String,
        toAccountId: String,
        amount: Double,
        currency: String,
        note: String?,
        fromOld: Double,
        fromNew: Double,
        toOld: Double,
        toNew: Double
    ) -> String {
        let txnId = "TXN-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        let row = TransferRow(
            id: txnId,
            fromUserId: fromUserId,
            fromAccountId: fromAccountId,
            toUserId: toUserId,
            toAccountId: toAccountId,
            amount: amount,
            currency: currency,
            note: note,
            fromOldBalance: fromOld,
            fromNewBalance: fromNew,
            toOldBalance: toOld,
            toNewBalance: toNew,
            createdAt: epochMs()
        )
        transfers[fromUserId, default: []].insert(row, at: 0)
        if toUserId != fromUserId {
            transfers[toUserId, default: []].insert(row, at: 0)
        }
        return txnId
    }

    // MARK: - Auth / push

    func authStatus() async throws -> AuthStatus {
        AuthStatus(enabled: false, tokens: 0)
    }

    func authMe() async throws -> AuthMe {
        throw ApiError(message: "Token authentication is not enabled on this backend", status: 401)
    }

    func pushStatus() async throws -> PushStatus {
        PushStatus(enabled: false, registrations: 0)
    }

    func registerPushToken(token: String, userId: String, platform: String) async throws {}

    func unregisterPushToken(userId: String, token: String?) async throws {}

    // MARK: - Notifications

    func listNotifications(userId: String, sinceId: Int, limit: Int?, unreadOnly: Bool) async throws -> NotificationPage {
        let user = canonicalUser(userId)
        let all = notifications[user] ?? []
        var items = all.filter { $0.id > sinceId }
        if unreadOnly { items = items.filter { !$0.read } }
        items.sort { $0.id < $1.id }
        if let limit { items = Array(items.prefix(limit)) }
        let unread = all.filter { !$0.read }.count
        return NotificationPage(unreadCount: unread, items: items)
    }

    func unreadCount(userId: String) async throws -> UnreadCount {
        let user = canonicalUser(userId)
        return UnreadCount(count: (notifications[user] ?? []).filter { !$0.read }.count)
    }

    func markNotificationRead(id: Int, userId: String) async throws {
        let user = canonicalUser(userId)
        if let index = notifications[user]?.firstIndex(where: { $0.id == id }) {
            notifications[user]?[index].read = true
        }
    }

    func markAllNotificationsRead(userId: String) async throws {
        let user = canonicalUser(userId)
        notifications[user] = (notifications[user] ?? []).map { item in
            var copy = item
            copy.read = true
            return copy
        }
    }

    func deleteNotification(id: Int, userId: String) async throws {
        let user = canonicalUser(userId)
        notifications[user]?.removeAll { $0.id == id }
    }

    // MARK: - Accounts / transfers

    func listAccounts(userId: String) async throws -> [AccountRow] {
        accounts[canonicalUser(userId)] ?? []
    }

    func listTransfers(userId: String) async throws -> [TransferRow] {
        transfers[canonicalUser(userId)] ?? []
    }

    func createTransfer(
        userId: String,
        fromAccountId: String,
        toUserId: String,
        toAccountId: String,
        amount: String,
        currency: String?,
        note: String?,
        idempotencyKey: String?
    ) async throws -> TransferResultDto {
        let from = canonicalUser(userId)
        let to = canonicalUser(toUserId)
        let value = Double(amount) ?? 0
        guard value > 0 else { throw ApiError(message: "Amount must be positive", status: 400) }

        if let key = idempotencyKey, !key.isEmpty, var existing = transferIdempotency[key] {
            existing.duplicate = true
            return existing
        }

        guard let fromIndex = accounts[from]?.firstIndex(where: { $0.accountId == fromAccountId }) else {
            throw ApiError(message: "Funding account not found", status: 400)
        }
        guard let toIndex = accounts[to]?.firstIndex(where: { $0.accountId == toAccountId }) else {
            throw ApiError(message: "Recipient account not found", status: 400)
        }
        let fromAccount = accounts[from]![fromIndex]
        let toAccount = accounts[to]![toIndex]
        let resolvedCurrency = (currency?.isEmpty == false ? currency! : fromAccount.currency)
        guard fromAccount.balance >= value else {
            throw ApiError(message: "Insufficient funds on \(fromAccount.name)", status: 400)
        }
        let fromOld = fromAccount.balance
        let toOld = toAccount.balance
        accounts[from]![fromIndex].balance = fromOld - value
        accounts[to]![toIndex].balance = toOld + value

        let txnId = addTransferRow(
            fromUserId: from,
            fromAccountId: fromAccountId,
            toUserId: to,
            toAccountId: toAccountId,
            amount: value,
            currency: resolvedCurrency,
            note: note,
            fromOld: fromOld,
            fromNew: fromOld - value,
            toOld: toOld,
            toNew: toOld + value
        )
        let result = TransferResultDto(
            txnId: txnId,
            fromAccountId: fromAccountId,
            toAccountId: toAccountId,
            amount: value,
            currency: resolvedCurrency,
            senderOldBalance: fromOld,
            senderNewBalance: fromOld - value,
            recipientOldBalance: toOld,
            recipientNewBalance: toOld + value,
            duplicate: false
        )
        if let key = idempotencyKey, !key.isEmpty { transferIdempotency[key] = result }
        addNotification(
            userId: from,
            type: "TRANSFER",
            title: "Transfer sent",
            body: "You sent \(Format.money(value, currency: resolvedCurrency)) to \(user(to).displayName).",
            detail: [
                "amount": String(format: "%.2f", value),
                "currency": resolvedCurrency,
                "from": user(from).displayName,
                "oldBalance": String(format: "%.2f", fromOld),
                "newBalance": String(format: "%.2f", fromOld - value),
                "txnId": txnId,
            ]
        )
        addNotification(
            userId: to,
            type: "TRANSFER",
            title: "Incoming transfer",
            body: "You received \(Format.money(value, currency: resolvedCurrency)) from \(user(from).displayName).",
            detail: [
                "amount": String(format: "%.2f", value),
                "currency": resolvedCurrency,
                "from": user(from).displayName,
                "oldBalance": String(format: "%.2f", toOld),
                "newBalance": String(format: "%.2f", toOld + value),
                "txnId": txnId,
            ]
        )
        return result
    }

    // MARK: - Jobs

    func listJobs(userId: String, conversationId: String?, status: String?) async throws -> [JobDto] {
        var items = jobs[canonicalUser(userId)] ?? []
        if let conversationId, !conversationId.isEmpty { items = items.filter { $0.conversationId == conversationId } }
        if let status, !status.isEmpty { items = items.filter { $0.status.uppercased() == status.uppercased() } }
        return items.sorted { ($0.createdAt ?? 0) > ($1.createdAt ?? 0) }
    }

    func getJob(id: String, userId: String) async throws -> JobDetails {
        let user = canonicalUser(userId)
        guard let job = jobs[user]?.first(where: { $0.id == id }) ?? jobs.values.flatMap({ $0 }).first(where: { $0.id == id }) else {
            throw ApiError(message: "Job not found", status: 404)
        }
        return JobDetails(job: job, runs: jobRuns[id] ?? [])
    }

    func createJob(userId: String, body: [String: Any]) async throws -> JobDto {
        let user = canonicalUser(userId)
        let type = (body["type"] as? String) ?? "reminder"
        if type != "reminder" && type != "transfer" && type != "invest" {
            throw ApiError(message: "Unknown job type '\(type)' (expected reminder, transfer or invest)", status: 400)
        }
        let payload = (body["payload"] as? String) ?? jsonString(body)
        let parsed = parseJSON(payload)
        if type == "reminder", (stringValue(parsed["text"]) ?? "").trimmed.isEmpty {
            throw ApiError(message: "Reminder payload needs a non-empty 'text'", status: 400)
        }
        nextSequence += 1
        let job = JobDto(
            id: "JOB-\(String(UUID().uuidString.prefix(8)))",
            userId: user,
            conversationId: body["conversationId"] as? String,
            type: type,
            payload: payload,
            status: "PENDING",
            runAt: int64Value(body["runAt"]),
            cron: body["cron"] as? String,
            intervalMinutes: (body["intervalMinutes"] as? NSNumber)?.intValue,
            timezone: body["timezone"] as? String,
            runCount: 0,
            lastRunAt: nil,
            lastResult: nil,
            createdAt: epochMs()
        )
        jobs[user, default: []].insert(job, at: 0)
        return job
    }

    func patchJob(id: String, userId: String, patch: [String: Any]) async throws -> JobDto {
        let user = canonicalUser(userId)
        guard let index = jobs[user]?.firstIndex(where: { $0.id == id }) else {
            throw ApiError(message: "Job not found", status: 404)
        }
        var job = jobs[user]![index]
        if let status = patch["status"] as? String, !status.isEmpty { job.status = status.uppercased() }
        if let payload = patch["payload"] as? String { job.payload = payload }
        if let cron = patch["cron"] as? String { job.cron = cron }
        if let runAt = int64Value(patch["runAt"]) { job.runAt = runAt }
        if let interval = (patch["intervalMinutes"] as? NSNumber)?.intValue { job.intervalMinutes = interval }
        if let timezone = patch["timezone"] as? String { job.timezone = timezone }
        jobs[user]![index] = job
        return job
    }

    func cancelJob(id: String, userId: String) async throws {
        let user = canonicalUser(userId)
        jobs[user]?.removeAll { $0.id == id }
        for key in Array(jobs.keys) { jobs[key]?.removeAll { $0.id == id } }
    }

    func runJobNow(id: String, userId: String) async throws -> JobDto {
        let user = canonicalUser(userId)
        guard var list = jobs[user], let index = list.firstIndex(where: { $0.id == id }) else {
            throw ApiError(message: "Job not found", status: 404)
        }
        var job = list[index]
        job.lastRunAt = epochMs()
        job.runCount = (job.runCount ?? 0) + 1
        let startedAt = epochMs()
        let result = executeJob(job)
        job.lastResult = result
        list[index] = job
        jobs[user] = list
        let run = JobRunDto(
            id: "JOBRUN-\(String(UUID().uuidString.prefix(8)))",
            jobId: id,
            idempotencyKey: "demo:\(id):\(startedAt)",
            scheduledFor: startedAt,
            startedAt: startedAt,
            finishedAt: epochMs(),
            status: "SUCCESS",
            result: result
        )
        jobRuns[id, default: []].insert(run, at: 0)
        return job
    }

    private func executeJob(_ job: JobDto) -> String {
        let payload = parseJSON(job.payload)
        switch job.type {
        case "reminder":
            let text = stringValue(payload["text"]) ?? "Reminder"
            addNotification(
                userId: job.userId,
                type: "REMINDER",
                title: "Reminder",
                body: text,
                detail: ["text": text],
                jobId: job.id
            )
            return "Reminder: \(Format.truncate(text, max: 100))"
        case "invest":
            let symbol = (stringValue(payload["symbol"]) ?? "VWCE").uppercased()
            let amount = doubleValue(payload["amount"]) ?? 0
            let fromAccountId = stringValue(payload["fromAccountId"]) ?? ""
            let instrument = instruments.first(where: { $0.symbol == symbol })
            let value = amount > 0 ? amount : 0
            if value > 0, let index = accounts[job.userId]?.firstIndex(where: { $0.accountId == fromAccountId }),
               accounts[job.userId]![index].balance >= value {
                let oldBalance = accounts[job.userId]![index].balance
                accounts[job.userId]![index].balance = oldBalance - value
                addNotification(
                    userId: job.userId,
                    type: "INVEST",
                    title: "Investment executed",
                    body: "Invested \(Format.money(value, currency: instrument?.currency ?? "EUR")) in \(symbol).",
                    detail: [
                        "amount": String(format: "%.2f", value),
                        "currency": instrument?.currency ?? "EUR",
                        "from": symbol,
                    ],
                    jobId: job.id
                )
            }
            if value > 0, let target = accounts[job.userId]?.first(where: { $0.type == "INVESTMENT" }) ?? accounts[job.userId]?.first {
                nextSequence += 1
                orders[job.userId, default: []].insert(
                    OrderRow(
                        id: "ORD-\(String(UUID().uuidString.prefix(10)))",
                        userId: job.userId,
                        accountId: target.accountId,
                        symbol: symbol,
                        amount: value,
                        price: instrument?.price ?? 0,
                        quantity: (instrument?.price ?? 0) > 0 ? value / (instrument?.price ?? 1) : 0,
                        currency: instrument?.currency ?? "EUR",
                        createdAt: epochMs()
                    ),
                    at: 0
                )
            }
            return "Invested \(Format.money(value, currency: instrument?.currency ?? "EUR")) in \(symbol)"
        case "transfer":
            let fromAccountId = stringValue(payload["fromAccountId"]) ?? ""
            let toUserId = stringValue(payload["toUserId"]) ?? ""
            let toAccountId = stringValue(payload["toAccountId"]) ?? ""
            let amount = stringValue(payload["amount"]) ?? "0"
            let value = Double(amount) ?? 0
            let from = job.userId
            let to = canonicalUser(toUserId)
            guard let fromIndex = accounts[from]?.firstIndex(where: { $0.accountId == fromAccountId }),
                  let toIndex = accounts[to]?.firstIndex(where: { $0.accountId == toAccountId }) else {
                return "Transfer failed: account not found"
            }
            let fromAccount = accounts[from]![fromIndex]
            let toAccount = accounts[to]![toIndex]
            guard fromAccount.balance >= value, value > 0 else { return "Transfer failed: insufficient funds" }
            let fromOld = fromAccount.balance
            let toOld = toAccount.balance
            accounts[from]![fromIndex].balance = fromOld - value
            accounts[to]![toIndex].balance = toOld + value
            let txnId = addTransferRow(
                fromUserId: from, fromAccountId: fromAccountId,
                toUserId: to, toAccountId: toAccountId,
                amount: value, currency: fromAccount.currency,
                note: payload["note"] as? String,
                fromOld: fromOld, fromNew: fromOld - value, toOld: toOld, toNew: toOld + value
            )
            return "Transfer of \(Format.money(value, currency: fromAccount.currency)) to \(user(to).displayName) completed (txn \(txnId))"
        default:
            return "Done"
        }
    }

    // MARK: - Proactive insights

    func getInsights(userId: String, type: String?, limit: Int) async throws -> [ProactiveInsight] {
        let user = canonicalUser(userId)
        var items = insights[user] ?? []
        if let type, !type.isEmpty { items = items.filter { $0.type == type } }
        items.sort { $0.createdAt > $1.createdAt }
        return Array(items.prefix(max(1, limit)))
    }

    func getPreferences(userId: String) async throws -> [String: Bool] {
        preferences[canonicalUser(userId)] ?? DemoSeed.defaultPreferences
    }

    func updatePreferences(userId: String, changes: [String: Bool]) async throws -> [String: Bool] {
        let user = canonicalUser(userId)
        var current = preferences[user] ?? DemoSeed.defaultPreferences
        for (key, value) in changes { current[key] = value }
        preferences[user] = current
        return current
    }

    func getProactiveSettings(userId: String) async throws -> ProactiveSettings {
        proactiveSettings[canonicalUser(userId)] ?? ProactiveSettings(timezone: "UTC", aiClassificationEnabled: true)
    }

    func updateProactiveSettings(userId: String, settings: ProactiveSettings) async throws -> ProactiveSettings {
        proactiveSettings[canonicalUser(userId)] = settings
        return settings
    }

    // MARK: - Investments

    func listInstruments(userId: String) async throws -> [Instrument] {
        instruments
    }

    private func portfolioFor(_ user: String) -> [AccountPortfolio] {
        var result: [AccountPortfolio] = []
        for account in accounts[user] ?? [] {
            let seeds = holdingSeeds[user]?[account.accountId] ?? []
            let isKids = (kidsAccounts[user] ?? []).contains { $0.accountId == account.accountId }
            if seeds.isEmpty && account.type != "INVESTMENT" && !isKids { continue }
            let holdings: [Holding] = seeds.map { seed in
                let quantity = seed.quantity
                let invested = seed.invested
                let currentValue = (quantity * price(for: seed.symbol) * 100).rounded() / 100
                let avgPrice = quantity > 0 ? (invested / quantity * 10000).rounded() / 10000 : 0
                return Holding(
                    accountId: account.accountId,
                    symbol: seed.symbol,
                    quantity: quantity,
                    avgPrice: avgPrice,
                    invested: invested,
                    currentValue: currentValue,
                    profitLoss: currentValue - invested
                )
            }
            let invested = holdings.reduce(0) { $0 + $1.invested }
            let value = holdings.reduce(0) { $0 + $1.currentValue }
            let owner = isKids
                ? ((kidsAccounts[user] ?? []).first(where: { $0.accountId == account.accountId })?.childName ?? "kid")
                : "me"
            result.append(AccountPortfolio(
                accountId: account.accountId,
                accountName: account.name,
                owner: owner,
                cashBalance: account.balance,
                currency: account.currency,
                holdings: holdings,
                totalInvested: invested,
                totalValue: value,
                totalProfitLoss: value - invested
            ))
        }
        return result
    }

    func getPortfolio(userId: String) async throws -> [AccountPortfolio] {
        portfolioFor(canonicalUser(userId))
    }

    func getFamilySummary(userId: String) async throws -> FamilySummary {
        let user = canonicalUser(userId)
        let portfolios = portfolioFor(user)
        let invested = portfolios.reduce(0) { $0 + $1.totalInvested }
        let value = portfolios.reduce(0) { $0 + $1.totalValue }
        return FamilySummary(
            userId: user,
            accounts: portfolios.count,
            totalInvested: invested,
            totalValue: value,
            totalProfitLoss: value - invested
        )
    }

    func listOrders(userId: String, limit: Int) async throws -> [OrderRow] {
        let items = (orders[canonicalUser(userId)] ?? []).sorted { $0.createdAt > $1.createdAt }
        return Array(items.prefix(max(1, min(limit, 200))))
    }

    func listInvestPlans(userId: String) async throws -> [JobDto] {
        (jobs[canonicalUser(userId)] ?? []).filter { $0.type == "invest" }
    }

    func pauseInvestPlan(id: String, userId: String) async throws -> JobDto {
        try await patchJob(id: id, userId: userId, patch: ["status": "PAUSED"])
    }

    func resumeInvestPlan(id: String, userId: String) async throws -> JobDto {
        try await patchJob(id: id, userId: userId, patch: ["status": "PENDING"])
    }

    func cancelInvestPlan(id: String, userId: String) async throws -> InvestPlanCancel {
        try await cancelJob(id: id, userId: userId)
        return InvestPlanCancel(id: id, status: "CANCELLED")
    }

    // MARK: - Kids

    func listKidsAccounts(userId: String) async throws -> [KidsAccount] {
        kidsAccounts[canonicalUser(userId)] ?? []
    }

    func createKidsAccount(userId: String, childName: String, birthDate: String) async throws -> KidsAccount {
        let user = canonicalUser(userId)
        let name = childName.trimmed
        guard !name.isEmpty else { throw ApiError(message: "Child name is required", status: 400) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: birthDate.trimmed) else {
            throw ApiError(message: "Birth date must be yyyy-MM-dd", status: 400)
        }
        let age = Calendar.current.dateComponents([.year], from: date, to: Date()).year ?? 0
        nextSequence += 1
        let accountId = "ACC-K\(nextSequence)"
        let iban = "DE\(String(format: "%02d", 10 + (nextSequence % 80)))50010517\(String(format: "%010d", abs(accountId.hashValue % 1_000_000_000)))\(String(format: "%02d", nextSequence % 100))"
        let account = AccountRow(
            accountId: accountId,
            userId: user,
            name: "\(name)'s Junior Account",
            type: "KIDS",
            currency: "EUR",
            balance: 0,
            iban: iban
        )
        accounts[user, default: []].append(account)
        let kids = KidsAccount(
            accountId: accountId,
            parentUserId: user,
            childName: name,
            birthDate: birthDate.trimmed,
            balance: 0,
            currency: "EUR",
            adult: age >= 18
        )
        kidsAccounts[user, default: []].append(kids)
        return kids
    }

    func depositToKids(userId: String, accountId: String, fromAccountId: String, amount: Double) async throws -> TransferResultDto {
        let user = canonicalUser(userId)
        guard amount > 0 else { throw ApiError(message: "Amount must be positive", status: 400) }
        guard let kidsIndex = kidsAccounts[user]?.firstIndex(where: { $0.accountId == accountId }) else {
            throw ApiError(message: "Kids account not found", status: 404)
        }
        guard let fromIndex = accounts[user]?.firstIndex(where: { $0.accountId == fromAccountId }) else {
            throw ApiError(message: "Funding account not found", status: 400)
        }
        guard let toIndex = accounts[user]?.firstIndex(where: { $0.accountId == accountId }) else {
            throw ApiError(message: "Kids account row not found", status: 400)
        }
        let fromAccount = accounts[user]![fromIndex]
        let toAccount = accounts[user]![toIndex]
        guard fromAccount.balance >= amount else {
            throw ApiError(message: "Insufficient funds on \(fromAccount.name)", status: 400)
        }
        let fromOld = fromAccount.balance
        let toOld = toAccount.balance
        accounts[user]![fromIndex].balance = fromOld - amount
        accounts[user]![toIndex].balance = toOld + amount
        kidsAccounts[user]![kidsIndex].balance = toOld + amount
        let txnId = addTransferRow(
            fromUserId: user, fromAccountId: fromAccountId,
            toUserId: user, toAccountId: accountId,
            amount: amount, currency: fromAccount.currency,
            note: "Deposit to \(kidsAccounts[user]![kidsIndex].childName)'s kids account",
            fromOld: fromOld, fromNew: fromOld - amount, toOld: toOld, toNew: toOld + amount
        )
        return TransferResultDto(
            txnId: txnId,
            fromAccountId: fromAccountId,
            toAccountId: accountId,
            amount: amount,
            currency: fromAccount.currency,
            senderOldBalance: fromOld,
            senderNewBalance: fromOld - amount,
            recipientOldBalance: toOld,
            recipientNewBalance: toOld + amount,
            duplicate: false
        )
    }

    func kidsProjection(userId: String, accountId: String, monthlyAmount: Double, years: Int, annualReturnPct: Double) async throws -> [ProjectionPoint] {
        let safeYears = max(1, min(years, 40))
        let monthlyRate = annualReturnPct / 100.0 / 12.0
        var points: [ProjectionPoint] = []
        var balance = 0.0
        for year in 1...safeYears {
            var monthsDone = (year - 1) * 12
            while monthsDone < year * 12 {
                balance = balance * (1 + monthlyRate) + monthlyAmount
                monthsDone += 1
            }
            points.append(ProjectionPoint(year: year, value: (balance * 100).rounded() / 100))
        }
        return points
    }

    // MARK: - Reports

    func listReports(userId: String) async throws -> [ReportRow] {
        (reports[canonicalUser(userId)] ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    func generateTaxReport(userId: String, year: Int, format: String, scope: String) async throws -> ReportRow {
        let user = canonicalUser(userId)
        let resolvedYear = year > 0 ? year : Calendar.current.component(.year, from: Date())
        let resolvedFormat = format.lowercased().hasSuffix("pdf") ? "pdf" : "csv"
        let resolvedScope = scope.isEmpty ? "all" : scope
        let filename = "tax-report-\(resolvedYear).\(resolvedFormat)"
        let data = await buildReportData(user: user, year: resolvedYear, format: resolvedFormat, scope: resolvedScope)
        let row = ReportRow(
            id: "RPT-\(String(UUID().uuidString.prefix(8)))",
            userId: user,
            filename: filename,
            format: resolvedFormat,
            scope: resolvedScope,
            year: resolvedYear,
            sizeBytes: data.count,
            createdAt: epochMs()
        )
        reports[user, default: []].insert(row, at: 0)
        reportData[row.id] = data
        return row
    }

    func downloadReport(id: String, userId: String) async throws -> Data {
        let user = canonicalUser(userId)
        if let data = reportData[id] { return data }
        if let row = reports[user]?.first(where: { $0.id == id }) {
            let data = await buildReportData(user: user, year: row.year, format: row.format, scope: row.scope)
            reportData[id] = data
            return data
        }
        throw ApiError(message: "Report not found", status: 404)
    }

    private func reportLines(user: String, year: Int, scope: String) -> [(String, String, String)] {
        let rows = accounts[user] ?? []
        let sc = scope.lowercased()
        var lines: [(String, String, String)] = [("Tax summary \(year) (scope: \(scope))", "", "")]
        if sc == "all" || sc == "bank" {
            lines.append(("SECTION: Regular bank account", "", ""))
            for account in rows where account.type == "CHECKING" || account.type == "SAVINGS" {
                lines.append((account.name, Format.money(account.balance), account.currency))
            }
        }
        if sc == "all" || sc == "invest" || sc == "kids" {
            lines.append(("SECTION: Investments", "", ""))
            for portfolio in portfolioFor(user) {
                let isKidsPortfolio = portfolio.owner != "me"
                if sc == "invest" && isKidsPortfolio { continue }
                if sc == "kids" && !isKidsPortfolio { continue }
                lines.append(("Account \(portfolio.accountName) (owner: \(portfolio.owner))", Format.money(portfolio.totalValue), portfolio.currency))
                for holding in portfolio.holdings {
                    lines.append(("Holding \(holding.symbol) qty \(Format.quantity(holding.quantity)) · invested \(Format.money(holding.invested)) · P/L \(Format.signedMoney(holding.profitLoss))", Format.money(holding.currentValue), portfolio.currency))
                }
            }
        }
        if sc == "all" || sc == "kids" {
            lines.append(("SECTION: Kids accounts", "", ""))
            for account in kidsAccounts[user] ?? [] {
                lines.append(("\(account.childName) (born \(account.birthDate))", Format.money(account.balance), account.currency))
            }
        }
        lines.append(("Note: demo data — no real tax advice.", "", ""))
        return lines
    }

    private func buildReportData(user: String, year: Int, format: String, scope: String) async -> Data {
        let holder = self.user(user).displayName
        let lines = reportLines(user: user, year: year, scope: scope)
        if format == "pdf" {
            let page = CGRect(x: 0, y: 0, width: 595, height: 842)
            let rendered: Data = await MainActor.run {
                let renderer = UIGraphicsPDFRenderer(bounds: page)
                return renderer.pdfData { context in
                    context.beginPage()
                    let titleAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.boldSystemFont(ofSize: 22),
                        .foregroundColor: UIColor(red: 0.04, green: 0.43, blue: 0.31, alpha: 1),
                    ]
                    let bodyAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 12),
                        .foregroundColor: UIColor.darkGray,
                    ]
                    ("Bank Agent — Tax Report \(year)" as NSString).draw(at: CGPoint(x: 48, y: 64), withAttributes: titleAttrs)
                    ("Customer: \(holder) · Scope: \(scope)" as NSString).draw(at: CGPoint(x: 48, y: 98), withAttributes: bodyAttrs)
                    var y: CGFloat = 140
                    for (index, line) in lines.enumerated() {
                        let attrs: [NSAttributedString.Key: Any] = index == 0
                            ? [.font: UIFont.boldSystemFont(ofSize: 12), .foregroundColor: UIColor.black]
                            : bodyAttrs
                        "\(line.0)   \(line.1)   \(line.2)".draw(at: CGPoint(x: 48, y: y), withAttributes: attrs)
                        y += 22
                    }
                    ("Generated by Bank Agent (demo data)" as NSString).draw(
                        at: CGPoint(x: 48, y: page.height - 60),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.gray]
                    )
                }
            }
            return rendered
        }
        var csv = "Bank Agent Tax Report,\(year)\nCustomer,\(holder)\nScope,\(scope)\n\n"
        for (index, line) in lines.enumerated() {
            if index == 0 {
                csv += "\(line.0),\(line.1),\(line.2)\n"
            } else {
                csv += "\"\(line.0)\",\(line.1),\(line.2)\n"
            }
        }
        return Data(csv.utf8)
    }

    // MARK: - Users / conversations

    func listUsers() async throws -> [BankUser] {
        users
    }

    func listConversations(userId: String) async throws -> [ConversationSummary] {
        let user = canonicalUser(userId)
        let items = conversations.values
            .filter { $0.userId == user }
            .map { summarize($0) }
            .sorted { lhs, rhs in
                let l = Format.parseISODate(lhs.updatedAt) ?? .distantPast
                let r = Format.parseISODate(rhs.updatedAt) ?? .distantPast
                return l > r
            }
        return items
    }

    private func activeRunId(for conversationId: String) -> String? {
        runs.values.first(where: { $0.status.conversationId == conversationId && $0.status.status == "RUNNING" })?.status.runId
    }

    private func summarize(_ conversation: StoredConversation) -> ConversationSummary {
        let activeRun = activeRunId(for: conversation.id)
        return ConversationSummary(
            id: conversation.id,
            userId: conversation.userId,
            title: conversation.title,
            updatedAt: DemoSeed.iso(conversation.updatedAt),
            messageCount: conversation.messages.count,
            active: activeRun != nil,
            activeRunId: activeRun
        )
    }

    func createConversation(userId: String) async throws -> ConversationSummary {
        let user = canonicalUser(userId)
        let id = UUID().uuidString.lowercased()
        let conversation = StoredConversation(id: id, userId: user, title: "New conversation", updatedAt: Date(), messages: [])
        conversations[id] = conversation
        return summarize(conversation)
    }

    private func ensureConversation(id: String, userId: String, titleSeed: String? = nil) -> StoredConversation {
        if var existing = conversations[id], existing.userId == userId { return existing }
        let title: String
        if let titleSeed, !titleSeed.trimmed.isEmpty {
            title = Format.truncate(titleSeed.trimmed, max: 48)
        } else {
            title = "New conversation"
        }
        let created = StoredConversation(id: id, userId: userId, title: title, updatedAt: Date(), messages: [])
        conversations[id] = created
        return created
    }

    func getConversation(id: String, userId: String) async throws -> ConversationDetail {
        let user = canonicalUser(userId)
        let conversation = ensureConversation(id: id, userId: user)
        let activeRun = activeRunId(for: id)
        let visibleDocs = documents.filter {
            ($0.scope == "chat" && $0.conversationId == id && $0.userId == user)
                || ($0.scope == "user" && $0.userId == user)
        }
        return ConversationDetail(
            id: conversation.id,
            userId: conversation.userId,
            title: conversation.title,
            active: activeRun != nil,
            activeRunId: activeRun,
            messages: conversation.messages,
            documents: visibleDocs
        )
    }

    func deleteConversation(id: String, userId: String) async throws {
        let user = canonicalUser(userId)
        if let conversation = conversations[id], conversation.userId == user {
            if activeRunId(for: id) != nil {
                throw ApiError(message: "Conversation is still processing; wait for the current answer before deleting.", status: 409)
            }
            conversations.removeValue(forKey: id)
            documents.removeAll { $0.scope == "chat" && $0.conversationId == id }
        }
    }

    func sendMessage(userId: String, message: String, conversationId: String?) async throws -> StartRunResponse {
        let user = canonicalUser(userId)
        let run = makeRun(user: user, message: message, conversationId: conversationId, isVoice: false)
        return StartRunResponse(conversationId: run.conversationId, runId: run.runId)
    }

    private func makeRun(user: String, message: String, conversationId: String?, isVoice: Bool) -> StartRunResponse {
        let convId = (conversationId?.isEmpty == false) ? conversationId! : UUID().uuidString.lowercased()
        var conversation = ensureConversation(id: convId, userId: user, titleSeed: message)
        if conversation.title == "New conversation" || conversation.title.isEmpty {
            conversation.title = Format.truncate(message.trimmed, max: 48)
        }
        conversation.messages.append(ConversationMessage(role: "user", content: message, createdAt: isoNow()))
        conversation.updatedAt = Date()
        conversations[convId] = conversation

        let runId = "run-\(UUID().uuidString.lowercased().prefix(12))"
        let status = RunStatus(
            runId: String(runId),
            conversationId: convId,
            userId: user,
            status: "RUNNING",
            message: message,
            answer: nil,
            error: nil,
            createdAt: isoNow(),
            finishedAt: nil,
            events: [],
            toolCalls: []
        )
        runs[String(runId)] = PendingRun(status: status, startedAt: Date())
        return StartRunResponse(conversationId: convId, runId: String(runId))
    }

    func voiceChat(audioData: Data, fileName: String, mimeType: String, userId: String, conversationId: String?) async throws -> VoiceStartResponse {
        let user = canonicalUser(userId)
        let transcript = "Show my account balances"
        let started = makeRun(user: user, message: transcript, conversationId: conversationId, isVoice: true)
        return VoiceStartResponse(conversationId: started.conversationId, runId: started.runId, message: transcript)
    }

    func getRunStatus(runId: String) async throws -> RunStatus {
        guard let pending = runs[runId] else {
            throw ApiError(message: "Run not found", status: 404)
        }
        if pending.status.status == "RUNNING" && Date().timeIntervalSince(pending.startedAt) >= 0.8 {
            completeRun(runId)
        }
        guard let updated = runs[runId] else {
            throw ApiError(message: "Run not found", status: 404)
        }
        return updated.status
    }

    private func completeRun(_ runId: String) {
        guard var pending = runs[runId] else { return }
        let message = pending.status.message ?? ""
        let user = pending.status.userId
        let convId = pending.status.conversationId
        let answer = simulatedAnswer(user: user, message: message)
        let events: [AgentEvent] = [
            AgentEvent(at: isoNow(), type: "PLANNER", agent: "planner", message: "Routing request to the banking analyst", detail: nil, durationMs: 180),
            AgentEvent(at: isoNow(), type: "TOOL", agent: "analyst", message: "Querying the on-device demo ledger", detail: nil, durationMs: 42),
            AgentEvent(at: isoNow(), type: "WRITER", agent: "writer", message: "Drafting the answer", detail: nil, durationMs: 310),
            AgentEvent(at: isoNow(), type: "COMPLETED", agent: "orchestrator", message: "Answer ready", detail: nil, durationMs: 12),
        ]
        let tools: [ToolCallRecord] = [
            ToolCallRecord(
                at: isoNow(),
                agent: "analyst",
                origin: "local",
                name: "get_accounts",
                arguments: "{\"userId\":\"\(user)\"}",
                result: "ok",
                durationMs: 42,
                error: false
            ),
        ]
        pending.status.status = "COMPLETED"
        pending.status.answer = answer
        pending.status.finishedAt = isoNow()
        pending.status.events = events
        pending.status.toolCalls = tools
        runs[runId] = pending

        if var conversation = conversations[convId], conversation.userId == user {
            conversation.messages.append(ConversationMessage(role: "assistant", content: answer, createdAt: isoNow()))
            conversation.updatedAt = Date()
            conversations[convId] = conversation
            addNotification(
                userId: user,
                conversationId: convId,
                type: "INSIGHT",
                title: "Answer ready",
                body: "Your assistant finished answering in \(conversation.title).",
                detail: ["text": Format.truncate(MarkdownText.strip(answer), max: 120)]
            )
        }
    }

    private func simulatedAnswer(user userId: String, message: String) -> String {
        let lower = message.lowercased()
        let customer = user(userId)
        let userAccounts = accounts[userId] ?? []

        if lower.contains("balance") || lower.contains("account") || lower.contains("how much") {
            var lines = "## Your accounts\n\nHere is the latest position for **\(customer.displayName)**:\n\n| Account | Type | Balance |\n|---|---|---|\n"
            for account in userAccounts {
                lines += "| \(account.name) | \(account.type.capitalized) | \(Format.money(account.balance, currency: account.currency)) |\n"
            }
            let total = userAccounts.reduce(0) { $0 + $1.balance }
            lines += "\n**Total balance:** \(Format.money(total, currency: "EUR"))\n\n- Balances come from the authoritative ledger.\n- Transfers settle immediately.\n\n> Ask me to project your balance for the next 30 days."
            return lines
        }
        if lower.contains("spend") || lower.contains("spent") || lower.contains("budget") {
            return """
            ## Spending overview

            Last month you spent **\(Format.money(1842.30, currency: "EUR"))** across 34 transactions.

            | Category | Amount | vs. average |
            |---|---|---|
            | Groceries | 612.40 EUR | -4% |
            | Restaurants | 268.90 EUR | +18% |
            | Transport | 141.20 EUR | 0% |
            | Subscriptions | 79.80 EUR | +6% |

            **What stands out**
            - Dining is the fastest-growing category this month.
            - Two subscriptions renewed at a higher price.
            - Groceries stayed in line with your 3-month average.

            > If you moved the dining overspend into a monthly plan at 7% p.a. it could grow to roughly \(Format.money(4200, currency: "EUR")) in 10 years.
            """
        }
        if lower.contains("invest") || lower.contains("portfolio") || lower.contains("stock") || lower.contains("etf") {
            let portfolios = portfolioFor(userId)
            let totalValue = portfolios.reduce(0) { $0 + $1.totalValue }
            let totalInvested = portfolios.reduce(0) { $0 + $1.totalInvested }
            var lines = "## Investment portfolio\n\nYour investments are worth **\(Format.money(totalValue, currency: "EUR"))** against \(Format.money(totalInvested, currency: "EUR")) invested (P/L \(Format.signedMoney(totalValue - totalInvested, currency: "EUR"))).\n\n"
            for portfolio in portfolios where !portfolio.holdings.isEmpty {
                lines += "**\(portfolio.accountName)**\n\n| Symbol | Quantity | Value | P/L |\n|---|---|---|---|\n"
                for holding in portfolio.holdings {
                    lines += "| \(holding.symbol) | \(Format.quantity(holding.quantity)) | \(Format.money(holding.currentValue, currency: portfolio.currency)) | \(Format.signedMoney(holding.profitLoss)) |\n"
                }
                lines += "\n"
            }
            lines += "You can start a monthly plan from **Invest**, or ask me to pause an existing one."
            return lines
        }
        if lower.contains("transfer") || lower.contains("send money") {
            let checking = userAccounts.first(where: { $0.type == "CHECKING" }) ?? userAccounts.first
            return """
            ## Transfer ready

            I can prepare a transfer from **\(checking?.name ?? "your checking account")** (available \(Format.money(checking?.balance ?? 0, currency: checking?.currency ?? "EUR"))).

            1. Open **Accounts & Transfers** from the More menu.
            2. Pick the funding account, recipient and amount.
            3. Confirm — the receipt shows the old and new balances.

            > Transfers are idempotent, so retrying a request never moves money twice.
            """
        }
        if lower.contains("remind") || lower.contains("schedule") || lower.contains("job") || lower.contains("every month") {
            return """
            ## Scheduled jobs

            You can create a scheduled **reminder**, **transfer** or **investment plan**:

            - **Reminder** — a one-off reminder stored as a job.
            - **Transfer** — a recurring transfer executed by the scheduler.
            - **Invest** — a monthly savings plan (SIP) in an instrument.

            Open **Scheduled Tasks** from the More menu to create one, pause it, run it now or cancel it.

            ```text
            cron: 0 0 9 <day of month> * *
            ```
            """
        }
        if lower.contains("kid") || lower.contains("child") {
            let kids = kidsAccounts[userId] ?? []
            if kids.isEmpty {
                return "## Kids accounts\n\nYou don't have a custodial account yet. Open one from **Kids** — you stay in control until your child turns 18, and we can project \(Format.money(100, currency: "EUR"))/month at 7% p.a."
            }
            var lines = "## Kids accounts\n\n"
            for kid in kids {
                lines += "- **\(kid.childName)** — balance \(Format.money(kid.balance, currency: kid.currency)), born \(kid.birthDate).\n"
            }
            lines += "\nOpen **Kids** to see the compounding projection or deposit from your checking account."
            return lines
        }
        if lower.contains("tax") || lower.contains("report") {
            return """
            ## Tax reports

            You can generate a **CSV** or **PDF** summary for any tax year from **Tax Reports** in the More menu.

            - Scope `all` includes every account.
            - Downloads are authenticated with your session.
            - Generated reports stay available for re-download.
            """
        }
        return """
        ## Here's what I found

        I reviewed **\(customer.displayName)**'s relationship with the bank and can help with balances, spending, transfers, investments, kids accounts and tax reports.

        | Area | Status |
        |---|---|
        | Accounts | \(userAccounts.count) active |
        | Investments | \(portfolioFor(userId).count) portfolio(s) |
        | Scheduled jobs | \(jobs[userId]?.count ?? 0) |

        **Try asking**
        - "What are my account balances?"
        - "Where did I spend money last month?"
        - "How is my investment portfolio doing?"

        > This answer comes from the on-device demo store, so every screen stays usable offline.
        """
    }

    func downloadRunAudio(runId: String) async throws -> Data? {
        nil
    }

    // MARK: - Documents

    func listDocuments(userId: String, conversationId: String?) async throws -> [DocumentInfo] {
        let user = canonicalUser(userId)
        if let conversationId, !conversationId.isEmpty {
            return documents.filter {
                $0.userId == user && (($0.scope == "chat" && $0.conversationId == conversationId) || $0.scope == "user")
            }
        }
        return documents.filter { $0.userId == user }
    }

    func uploadDocument(data: Data, fileName: String, mimeType: String, userId: String, scope: String, conversationId: String?) async throws -> DocumentInfo {
        let user = canonicalUser(userId)
        if scope == "chat" && (conversationId ?? "").isEmpty {
            throw ApiError(message: "conversationId is required when scope=chat", status: 0)
        }
        let doc = DocumentInfo(
            id: "doc-\(UUID().uuidString.lowercased().prefix(10))",
            filename: fileName,
            scope: scope,
            conversationId: scope == "chat" ? conversationId : nil,
            userId: user,
            sizeBytes: data.count,
            chunks: max(1, data.count / 2048),
            uploadedAtEpochSeconds: Int64(Date().timeIntervalSince1970)
        )
        documents.append(doc)
        return doc
    }

    func deleteDocument(id: String, userId: String) async throws {
        let user = canonicalUser(userId)
        documents.removeAll { $0.id == id && $0.userId == user }
    }

    // MARK: - Voice / tools

    func voiceStatus() async throws -> VoiceStatus {
        VoiceStatus(stt: true, tts: true)
    }

    func listTools() async throws -> ToolStatus {
        ToolStatus(
            localTools: [
                "get_accounts", "get_transactions", "transfer_money", "schedule_job",
                "invest_buy", "create_kids_account", "generate_tax_report",
            ],
            mcp: McpState(
                state: "disabled",
                endpoint: "http://localhost:8096/mcp",
                tools: [],
                error: nil
            )
        )
    }
}

// MARK: - Seed data

enum DemoSeed {
    static let users: [BankUser] = [
        BankUser(id: "alice", displayName: "Alice Johnson", segment: "Retail Banking", homeBranch: "Berlin Mitte"),
        BankUser(id: "bob", displayName: "Bob Müller", segment: "Small Business", homeBranch: "Munich Schwabing"),
        BankUser(id: "carol", displayName: "Carol Chen", segment: "Private Banking", homeBranch: "Frankfurt Westend"),
    ]

    static let instruments: [Instrument] = [
        Instrument(symbol: "VWCE", name: "Vanguard FTSE All-World", kind: "ETF", sector: "Diversified", currency: "EUR", price: 128.40, dayChangePct: 0.62),
        Instrument(symbol: "SPY", name: "SPDR S&P 500 ETF", kind: "ETF", sector: "US Equity", currency: "USD", price: 561.20, dayChangePct: 0.41),
        Instrument(symbol: "MSFT", name: "Microsoft Corp", kind: "STOCK", sector: "Technology", currency: "USD", price: 441.75, dayChangePct: -0.38),
        Instrument(symbol: "NVDA", name: "NVIDIA Corp", kind: "STOCK", sector: "Semiconductors", currency: "USD", price: 132.65, dayChangePct: 2.14),
        Instrument(symbol: "SAP", name: "SAP SE", kind: "STOCK", sector: "Software", currency: "EUR", price: 214.30, dayChangePct: 0.27),
        Instrument(symbol: "BONDEU", name: "iShares Euro Govt Bond", kind: "ETF", sector: "Fixed Income", currency: "EUR", price: 102.15, dayChangePct: -0.08),
    ]

    static let defaultPreferences: [String: Bool] = [
        "spending": true, "weekly": true, "yearly": true, "upcoming": true,
        "portfolio": true, "monthly": true, "market": true, "kids": true, "invest": true,
    ]

    static let proactiveCategories: [(key: String, label: String, description: String)] = [
        ("spending", "Spending checks", "Daily spending vs. your average"),
        ("weekly", "Weekly spending digest", "Groceries, health, restaurants and junk-food trends"),
        ("yearly", "Yearly opportunity summary", "Annual categories and hypothetical investment comparisons"),
        ("upcoming", "Upcoming payments", "Balance projection for the next 30 days"),
        ("portfolio", "Investment reports", "Daily/weekly portfolio performance"),
        ("monthly", "Monthly insight", "Income vs. spending and category suggestions"),
        ("market", "Market overview", "Weekly growing sectors"),
        ("kids", "Kids plans", "Compounding projections for kids accounts"),
        ("invest", "Investment executions", "Confirmation after each automatic investment"),
    ]

    struct Data {
        var conversations: [String: DemoBackend.StoredConversation]
        var accounts: [String: [AccountRow]]
        var transfers: [String: [TransferRow]]
        var notifications: [String: [NotificationDto]]
        var insights: [String: [ProactiveInsight]]
        var preferences: [String: [String: Bool]]
        var proactiveSettings: [String: ProactiveSettings]
        var holdingSeeds: [String: [String: [DemoBackend.HoldingSeed]]]
        var orders: [String: [OrderRow]]
        var jobs: [String: [JobDto]]
        var jobRuns: [String: [JobRunDto]]
        var kidsAccounts: [String: [KidsAccount]]
        var reports: [String: [ReportRow]]
        var documents: [DocumentInfo]
        var nextNotificationId: Int
        var nextInsightId: Int
        var nextSequence: Int
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func ms(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970 * 1000)
    }

    static func build() -> Data {
        let now = Date()
        let hour: TimeInterval = 3600

        // Accounts
        let accounts: [String: [AccountRow]] = [
            "alice": [
                AccountRow(accountId: "ACC-A1", userId: "alice", name: "Everyday Checking", type: "CHECKING", currency: "EUR", balance: 4820.55, iban: "DE89370400440532013000"),
                AccountRow(accountId: "ACC-A2", userId: "alice", name: "Rainy Day Savings", type: "SAVINGS", currency: "EUR", balance: 12500.00, iban: "DE44500105175407324931"),
                AccountRow(accountId: "ACC-A3", userId: "alice", name: "Brokerage Account", type: "INVESTMENT", currency: "EUR", balance: 350.00, iban: "DE75512108001245126199"),
                AccountRow(accountId: "ACC-A4", userId: "alice", name: "Emma's Junior Account", type: "KIDS", currency: "EUR", balance: 1250.00, iban: "DE12500105170648489890"),
            ],
            "bob": [
                AccountRow(accountId: "ACC-B1", userId: "bob", name: "Business Checking", type: "CHECKING", currency: "EUR", balance: 2210.40, iban: "DE21500105175407324931"),
                AccountRow(accountId: "ACC-B2", userId: "bob", name: "Tax Reserve", type: "SAVINGS", currency: "EUR", balance: 4300.00, iban: "DE33500105175407324931"),
                AccountRow(accountId: "ACC-B3", userId: "bob", name: "Brokerage Account", type: "INVESTMENT", currency: "EUR", balance: 120.00, iban: "DE44512108001245126199"),
            ],
            "carol": [
                AccountRow(accountId: "ACC-C1", userId: "carol", name: "Premier Checking", type: "CHECKING", currency: "EUR", balance: 15230.80, iban: "DE56500105175407324931"),
                AccountRow(accountId: "ACC-C2", userId: "carol", name: "Wealth Portfolio", type: "INVESTMENT", currency: "EUR", balance: 1200.00, iban: "DE67512108001245126199"),
                AccountRow(accountId: "ACC-C3", userId: "carol", name: "High-Yield Savings", type: "SAVINGS", currency: "EUR", balance: 24000.00, iban: "DE78500105175407324931"),
                AccountRow(accountId: "ACC-C4", userId: "carol", name: "Liam's Junior Account", type: "KIDS", currency: "EUR", balance: 4200.00, iban: "DE89500105170648489890"),
            ],
        ]

        // Conversations
        let aliceConv1Id = "conv-a1"
        let aliceConv2Id = "conv-a2"
        let bobConvId = "conv-b1"
        let carolConvId = "conv-c1"

        let spendingAnswer = """
        ## Spending review — last month

        You spent **1,842.30 EUR** across 34 transactions. Here is the breakdown:

        | Category | Amount | Change |
        |---|---|---|
        | Groceries | 612.40 EUR | -4% |
        | Restaurants | 268.90 EUR | +18% |
        | Transport | 141.20 EUR | 0% |
        | Subscriptions | 79.80 EUR | +6% |

        **Highlights**
        - Dining out grew the most compared to your 3-month average.
        - Two subscriptions renewed at a higher price.
        - Groceries stayed in line with your normal pace.

        > If you moved the dining overspend into a monthly plan at 7% p.a. it could grow to roughly **4,200 EUR** in 10 years.

        Would you like me to set up a monthly reminder to review your spending?
        """

        let upcomingAnswer = """
        ## Next 30 days

        ### Projected balance

        Starting from **4,820.55 EUR** on your checking account:

        1. Salary arrives on the 28th (+3,100.00 EUR)
        2. Rent leaves on the 1st (-1,250.00 EUR)
        3. Utilities and phone (-186.40 EUR)

        **Expected end of month balance:** about **6,484.15 EUR**.

        - No overdraft risk detected.
        - Your savings account is untouched.

        ```text
        projected = start + income - scheduled_outflows
        ```
        """

        let summaryAnswer = "## Cash flow check\n\nYour business account is healthy:\n\n- Business Checking: 2,210.40 EUR\n- Tax Reserve: 4,300.00 EUR\n\n> Remember the VAT return is due on the 10th."

        let portfolioAnswer = "## Portfolio rebalancing ideas\n\nYour wealth portfolio holds **NVDA, MSFT and VWCE**.\n\n| Symbol | Value | P/L |\n|---|---|---|\n| NVDA | 1,326.50 EUR | +276.50 EUR |\n| MSFT | 883.50 EUR | +63.50 EUR |\n| VWCE | 642.00 EUR | +82.00 EUR |\n\n- Technology exposure is above the 40% target.\n- Consider directing the next monthly plan into the bond ETF."

        let conversations: [String: DemoBackend.StoredConversation] = [
            aliceConv1Id: DemoBackend.StoredConversation(
                id: aliceConv1Id,
                userId: "alice",
                title: "Spending review — last month",
                updatedAt: now.addingTimeInterval(-2 * hour),
                messages: [
                    ConversationMessage(role: "user", content: "Where did my money go last month?", createdAt: iso(now.addingTimeInterval(-2 * hour - 60))),
                    ConversationMessage(role: "assistant", content: spendingAnswer, createdAt: iso(now.addingTimeInterval(-2 * hour))),
                ]
            ),
            aliceConv2Id: DemoBackend.StoredConversation(
                id: aliceConv2Id,
                userId: "alice",
                title: "Upcoming bills and balance projection",
                updatedAt: now.addingTimeInterval(-26 * hour),
                messages: [
                    ConversationMessage(role: "user", content: "Will I have enough money next month?", createdAt: iso(now.addingTimeInterval(-26 * hour - 120))),
                    ConversationMessage(role: "assistant", content: upcomingAnswer, createdAt: iso(now.addingTimeInterval(-26 * hour - 60))),
                    ConversationMessage(role: "user", content: "Thanks — remind me about rent.", createdAt: iso(now.addingTimeInterval(-26 * hour - 30))),
                    ConversationMessage(role: "assistant", content: "Done — I scheduled a reminder for the 28th. You can manage it under **Scheduled Tasks**.", createdAt: iso(now.addingTimeInterval(-26 * hour))),
                ]
            ),
            bobConvId: DemoBackend.StoredConversation(
                id: bobConvId,
                userId: "bob",
                title: "Cash flow check",
                updatedAt: now.addingTimeInterval(-5 * hour),
                messages: [
                    ConversationMessage(role: "user", content: "How is my business cash flow?", createdAt: iso(now.addingTimeInterval(-5 * hour - 60))),
                    ConversationMessage(role: "assistant", content: summaryAnswer, createdAt: iso(now.addingTimeInterval(-5 * hour))),
                ]
            ),
            carolConvId: DemoBackend.StoredConversation(
                id: carolConvId,
                userId: "carol",
                title: "Portfolio rebalancing ideas",
                updatedAt: now.addingTimeInterval(-3 * hour),
                messages: [
                    ConversationMessage(role: "user", content: "Should I rebalance my portfolio?", createdAt: iso(now.addingTimeInterval(-3 * hour - 60))),
                    ConversationMessage(role: "assistant", content: portfolioAnswer, createdAt: iso(now.addingTimeInterval(-3 * hour))),
                ]
            ),
        ]

        // Joint conversation id for seeded notification deep links
        // (bob's conv id is referenced by alice's notification only when relevant.)

        // Transfers
        let transfers: [String: [TransferRow]] = [
            "alice": [
                TransferRow(id: "TXN-DEMO-1003", fromUserId: "alice", fromAccountId: "ACC-A1", toUserId: "bob", toAccountId: "ACC-B1", amount: 50.00, currency: "EUR", note: "Dinner split", fromOldBalance: 4870.55, fromNewBalance: 4820.55, toOldBalance: 2160.40, toNewBalance: 2210.40, createdAt: ms(now.addingTimeInterval(-6 * hour))),
                TransferRow(id: "TXN-DEMO-1002", fromUserId: "alice", fromAccountId: "ACC-A1", toUserId: "alice", toAccountId: "ACC-A2", amount: 250.00, currency: "EUR", note: "Monthly savings", fromOldBalance: 5070.55, fromNewBalance: 4820.55, toOldBalance: 12250.00, toNewBalance: 12500.00, createdAt: ms(now.addingTimeInterval(-3 * 24 * hour))),
                TransferRow(id: "TXN-DEMO-1001", fromUserId: "alice", fromAccountId: "ACC-A1", toUserId: "alice", toAccountId: "ACC-A4", amount: 100.00, currency: "EUR", note: "Emma's allowance", fromOldBalance: 5170.55, fromNewBalance: 5070.55, toOldBalance: 1150.00, toNewBalance: 1250.00, createdAt: ms(now.addingTimeInterval(-10 * 24 * hour))),
            ],
            "bob": [
                TransferRow(id: "TXN-DEMO-1003", fromUserId: "alice", fromAccountId: "ACC-A1", toUserId: "bob", toAccountId: "ACC-B1", amount: 50.00, currency: "EUR", note: "Dinner split", fromOldBalance: 4870.55, fromNewBalance: 4820.55, toOldBalance: 2160.40, toNewBalance: 2210.40, createdAt: ms(now.addingTimeInterval(-6 * hour))),
            ],
        ]

        // Notifications
        let notifications: [String: [NotificationDto]] = [
            "alice": [
                NotificationDto(id: 1, userId: "alice", conversationId: aliceConv1Id, type: "INSIGHT", title: "Spending check", body: "Dining out is 18% above your monthly average.", detail: "{\"text\":\"Dining is 18% above your monthly average\"}", jobId: nil, read: false, createdAt: ms(now.addingTimeInterval(-1 * hour))),
                NotificationDto(id: 2, userId: "alice", conversationId: aliceConv2Id, type: "INVEST", title: "Monthly investment executed", body: "Invested 200.00 EUR in VWCE from Everyday Checking.", detail: "{\"amount\":\"200.00\",\"currency\":\"EUR\",\"from\":\"VWCE\"}", jobId: "JOB-1", read: false, createdAt: ms(now.addingTimeInterval(-3 * hour))),
                NotificationDto(id: 3, userId: "alice", conversationId: aliceConv1Id, type: "TRANSFER", title: "Outgoing transfer sent", body: "You sent 50.00 EUR to Bob Müller.", detail: "{\"amount\":\"50.00\",\"currency\":\"EUR\",\"from\":\"Alice Johnson\",\"oldBalance\":\"4870.55\",\"newBalance\":\"4820.55\",\"txnId\":\"TXN-DEMO-1003\"}", jobId: nil, read: false, createdAt: ms(now.addingTimeInterval(-6 * hour))),
                NotificationDto(id: 4, userId: "alice", conversationId: aliceConv2Id, type: "REMINDER", title: "Rent reminder", body: "Rent of 1,250.00 EUR leaves on the 1st.", detail: "{\"text\":\"Rent of 1,250.00 EUR leaves on the 1st\"}", jobId: "JOB-2", read: true, createdAt: ms(now.addingTimeInterval(-20 * hour))),
                NotificationDto(id: 5, userId: "alice", conversationId: aliceConv1Id, type: "INSIGHT", title: "Weekly spending digest", body: "You spent 12% less this week than last week.", detail: nil, jobId: nil, read: true, createdAt: ms(now.addingTimeInterval(-2 * 24 * hour))),
                NotificationDto(id: 6, userId: "alice", conversationId: aliceConv2Id, type: "INSIGHT", title: "Balance projection ready", body: "Your projected balance for the next 30 days is ready.", detail: nil, jobId: nil, read: false, createdAt: ms(now.addingTimeInterval(-30 * 60))),
            ],
            "bob": [
                NotificationDto(id: 10, userId: "bob", conversationId: bobConvId, type: "REMINDER", title: "VAT return due", body: "Submit the VAT return before the 10th.", detail: "{\"text\":\"Submit the VAT return\"}", jobId: "JOB-4", read: false, createdAt: ms(now.addingTimeInterval(-4 * hour))),
                NotificationDto(id: 11, userId: "bob", conversationId: bobConvId, type: "INSIGHT", title: "Cash flow check", body: "Business checking stays above 2,000 EUR this month.", detail: nil, jobId: nil, read: true, createdAt: ms(now.addingTimeInterval(-2 * 24 * hour))),
            ],
            "carol": [
                NotificationDto(id: 12, userId: "carol", conversationId: carolConvId, type: "INSIGHT", title: "Portfolio rebalancing ideas", body: "Technology exposure is above your 40% target.", detail: nil, jobId: nil, read: false, createdAt: ms(now.addingTimeInterval(-3 * hour))),
            ],
        ]

        // Insights
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")
        monthFormatter.dateFormat = "yyyy-MM"
        func monthKey(offset: Int) -> String {
            let date = Calendar(identifier: .gregorian).date(byAdding: .month, value: offset, to: now) ?? now
            return monthFormatter.string(from: date)
        }
        func categories(_ entries: [(String, Int, Double)], currency: String) -> [String: Any] {
            var result: [String: Any] = [:]
            for (name, count, amount) in entries {
                result[name] = ["count": count, "amountsByCurrency": [currency: amount]]
            }
            return result
        }
        let currentMonth = monthKey(offset: 0)
        let previousMonth = monthKey(offset: -1)

        let spendingCategories = categories([
            ("GROCERY", 6, 186.40),
            ("RESTAURANT", 3, 112.30),
            ("FAST_FOOD", 2, 48.90),
            ("TRANSPORT", 3, 56.20),
            ("SUBSCRIPTION", 2, 39.80),
            ("SHOPPING", 1, 42.80),
        ], currency: "EUR")

        let spendingDetail = AppConfig.jsonString([
            "month": currentMonth,
            "spent": "486.40",
            "average": "412.10",
            "deltaPct": "18.0",
            "topCategory": "GROCERY",
            "currency": "EUR",
            "transactionCount": 17,
            "totalByCurrency": ["EUR": 486.40],
            "unknownCount": 2,
            "unknownByCurrency": ["EUR": 42.50],
            "categories": spendingCategories,
            "projections": [[
                "available": true,
                "symbol": "VWCE",
                "currency": "EUR",
                "invested": 320.0,
                "startPrice": 118.4,
                "endPrice": 128.4,
                "beginningOfYearValue": 347.0,
                "beginningOfYearGain": 27.0,
                "beginningOfYearReturnPct": 8.4,
                "transactionDateValue": 338.5,
                "transactionDateGain": 18.5,
                "transactionDateReturnPct": 5.8,
            ]],
            "disclaimer": "Hypothetical scenarios are for illustration only and are not investment advice.",
        ])

        let previousMonthlyCategories = categories([
            ("GROCERY", 8, 612.40),
            ("RESTAURANT", 4, 268.90),
            ("FAST_FOOD", 3, 98.50),
            ("TRANSPORT", 6, 141.20),
            ("SUBSCRIPTION", 2, 79.80),
            ("HEALTH", 2, 54.60),
            ("UTILITIES", 3, 186.40),
            ("ENTERTAINMENT", 2, 112.00),
            ("SHOPPING", 4, 288.50),
        ], currency: "EUR")
        let previousMonthlyDetail = AppConfig.jsonString([
            "month": previousMonth,
            "income": "3100.00",
            "spending": "1842.30",
            "surplus": "1257.70",
            "currency": "EUR",
            "categories": previousMonthlyCategories,
        ])

        func monthlyInsight(id: Int, monthsBack: Int, spending: Double, income: Double) -> ProactiveInsight {
            let month = monthKey(offset: -monthsBack)
            let surplus = max(0, income - spending)
            let detail = AppConfig.jsonString([
                "month": month,
                "income": String(format: "%.2f", income),
                "spending": String(format: "%.2f", spending),
                "surplus": String(format: "%.2f", surplus),
                "currency": "EUR",
            ])
            let body = "**Monthly money insight for \(month)**\n\n- Income: **\(String(format: "%.2f", income)) EUR**\n- Spending: **\(String(format: "%.2f", spending)) EUR**\n- Surplus: **\(String(format: "%.2f", surplus)) EUR**\n\n\(surplus > 0 ? "You spent less than you earned — consider moving part of the surplus into your monthly investment plan." : "Spending matched your income; review the category totals for one small change.")"
            return ProactiveInsight(
                id: id,
                userId: "alice",
                type: "MONTHLY",
                category: "monthly",
                title: "Monthly insight \(month): surplus \(String(format: "%.2f", surplus)) EUR",
                body: body,
                detail: detail,
                period: month,
                createdAt: ms(now.addingTimeInterval(-Double(monthsBack) * 30 * 24 * hour))
            )
        }

        let insights: [String: [ProactiveInsight]] = [
            "alice": [
                ProactiveInsight(id: 1, userId: "alice", type: "SPENDING", category: "spending", title: "Daily spending vs. your average", body: "You spent **86.40 EUR** today against a 30-day average of **72.10 EUR**.\n\n- Coffee and lunch pushed the day above average.\n- Groceries stayed in line.", detail: spendingDetail, period: currentMonth, createdAt: ms(now.addingTimeInterval(-4 * hour))),
                ProactiveInsight(id: 2, userId: "alice", type: "WEEKLY_SPENDING", category: "spending", title: "Weekly spending digest", body: "### This week\n\n| Category | Spent | Trend |\n|---|---|---|\n| Groceries | 112.40 EUR | flat |\n| Restaurants | 84.20 EUR | up |\n| Transport | 31.00 EUR | down |\n\nYou spent **228.60 EUR**, 12% less than last week.", detail: nil, period: "2026-W02", createdAt: ms(now.addingTimeInterval(-1 * 24 * hour))),
                ProactiveInsight(id: 3, userId: "alice", type: "YEARLY_SPENDING", category: "spending", title: "Yearly opportunity summary", body: "Your **Restaurants** spending of 2,940 EUR last year would have grown to about **4,180 EUR** over 10 years at 7% p.a. if invested monthly.", detail: nil, period: "2025", createdAt: ms(now.addingTimeInterval(-4 * 24 * hour))),
                ProactiveInsight(id: 4, userId: "alice", type: "UPCOMING", category: "upcoming", title: "Upcoming payments", body: "### Next 30 days\n\n- **Rent** 1,250.00 EUR on the 1st\n- **Electricity** 86.40 EUR on the 8th\n- **Phone** 39.90 EUR on the 12th\n\nExpected balance after all payments: **6,484.15 EUR**. No overdraft risk.", detail: nil, period: currentMonth, createdAt: ms(now.addingTimeInterval(-8 * hour))),
                ProactiveInsight(id: 5, userId: "alice", type: "PORTFOLIO", category: "portfolio", title: "Portfolio performance", body: "Your portfolio is worth **2,700.00 EUR** with a gain of **+350.00 EUR** (+14.9%).\n\n- **VWCE** is driving most of the gain.\n- Cash allocation is 11%.", detail: nil, period: "2026-W02", createdAt: ms(now.addingTimeInterval(-12 * hour))),
                ProactiveInsight(id: 6, userId: "alice", type: "MONTHLY", category: "monthly", title: "Monthly insight", body: "Income was **3,100.00 EUR** and spending **1,842.30 EUR**, leaving a savings rate of **40.6%**.\n\n> Consider moving 200 EUR more into your monthly investment plan.", detail: previousMonthlyDetail, period: previousMonth, createdAt: ms(now.addingTimeInterval(-2 * 24 * hour))),
                ProactiveInsight(id: 7, userId: "alice", type: "MARKET", category: "market", title: "Market overview", body: "Growing sectors this week: **Semiconductors +3.1%**, **Software +1.4%**, **Diversified ETFs +0.6%**.", detail: nil, period: "2026-W02", createdAt: ms(now.addingTimeInterval(-16 * hour))),
                ProactiveInsight(id: 8, userId: "alice", type: "KIDS", category: "kids", title: "Kids plan projection", body: "**Emma** is 7 years old. Saving 100 EUR/month at 7% p.a. until she turns 18 would grow to about **19,670 EUR**.", detail: nil, period: "2026", createdAt: ms(now.addingTimeInterval(-3 * 24 * hour))),
                monthlyInsight(id: 9, monthsBack: 2, spending: 1712.40, income: 3100.00),
                monthlyInsight(id: 10, monthsBack: 3, spending: 1935.20, income: 3100.00),
                monthlyInsight(id: 11, monthsBack: 4, spending: 1648.75, income: 3100.00),
                monthlyInsight(id: 12, monthsBack: 5, spending: 2088.10, income: 3200.00),
                monthlyInsight(id: 13, monthsBack: 6, spending: 1790.60, income: 3100.00),
            ],
            "bob": [
                ProactiveInsight(id: 20, userId: "bob", type: "UPCOMING", category: "upcoming", title: "VAT payment due", body: "Estimated VAT of **1,240.00 EUR** is due on the 10th. Your Tax Reserve covers it.", detail: nil, period: "2026-01", createdAt: ms(now.addingTimeInterval(-5 * hour))),
                ProactiveInsight(id: 21, userId: "bob", type: "SPENDING", category: "spending", title: "Business expenses", body: "Supplies spending is **22% above** your 3-month average.", detail: nil, period: "2026-01", createdAt: ms(now.addingTimeInterval(-26 * hour))),
            ],
            "carol": [
                ProactiveInsight(id: 30, userId: "carol", type: "PORTFOLIO", category: "portfolio", title: "Portfolio concentration", body: "Technology makes up **61%** of your wealth portfolio, above the 40% target.", detail: nil, period: "2026-W02", createdAt: ms(now.addingTimeInterval(-3 * hour))),
                ProactiveInsight(id: 31, userId: "carol", type: "MARKET", category: "market", title: "Semiconductors rally", body: "Semiconductors rose **+3.1%** this week.", detail: nil, period: "2026-W02", createdAt: ms(now.addingTimeInterval(-2 * 24 * hour))),
            ],
        ]

        let preferences: [String: [String: Bool]] = [
            "alice": defaultPreferences, "bob": defaultPreferences, "carol": defaultPreferences,
        ]
        let proactiveSettings: [String: ProactiveSettings] = [
            "alice": ProactiveSettings(timezone: "Europe/Berlin", aiClassificationEnabled: true),
            "bob": ProactiveSettings(timezone: "Europe/Berlin", aiClassificationEnabled: true),
            "carol": ProactiveSettings(timezone: "Europe/Berlin", aiClassificationEnabled: true),
        ]

        // Holdings, orders
        let holdingSeeds: [String: [String: [DemoBackend.HoldingSeed]]] = [
            "alice": [
                "ACC-A3": [DemoBackend.HoldingSeed(symbol: "VWCE", quantity: 12.5, invested: 1450.00)],
                "ACC-A4": [DemoBackend.HoldingSeed(symbol: "VWCE", quantity: 8.0, invested: 900.00)],
            ],
            "bob": [
                "ACC-B3": [DemoBackend.HoldingSeed(symbol: "SPY", quantity: 0.5, invested: 260.00)],
            ],
            "carol": [
                "ACC-C2": [
                    DemoBackend.HoldingSeed(symbol: "NVDA", quantity: 10.0, invested: 1050.00),
                    DemoBackend.HoldingSeed(symbol: "MSFT", quantity: 2.0, invested: 820.00),
                    DemoBackend.HoldingSeed(symbol: "VWCE", quantity: 5.0, invested: 560.00),
                ],
                "ACC-C4": [DemoBackend.HoldingSeed(symbol: "VWCE", quantity: 30.0, invested: 3300.00)],
            ],
        ]

        let orders: [String: [OrderRow]] = [
            "alice": [
                OrderRow(id: "ORD-DEMO-2003", userId: "alice", accountId: "ACC-A3", symbol: "VWCE", amount: 200.00, price: 128.40, quantity: 1.5576, currency: "EUR", createdAt: ms(now.addingTimeInterval(-3 * 24 * hour))),
                OrderRow(id: "ORD-DEMO-2002", userId: "alice", accountId: "ACC-A4", symbol: "VWCE", amount: 100.00, price: 124.10, quantity: 0.8058, currency: "EUR", createdAt: ms(now.addingTimeInterval(-10 * 24 * hour))),
                OrderRow(id: "ORD-DEMO-2001", userId: "alice", accountId: "ACC-A3", symbol: "VWCE", amount: 200.00, price: 121.60, quantity: 1.6447, currency: "EUR", createdAt: ms(now.addingTimeInterval(-33 * 24 * hour))),
            ],
            "bob": [
                OrderRow(id: "ORD-DEMO-2101", userId: "bob", accountId: "ACC-B3", symbol: "SPY", amount: 260.00, price: 548.10, quantity: 0.4744, currency: "USD", createdAt: ms(now.addingTimeInterval(-7 * 24 * hour))),
            ],
            "carol": [
                OrderRow(id: "ORD-DEMO-2202", userId: "carol", accountId: "ACC-C2", symbol: "NVDA", amount: 500.00, price: 118.20, quantity: 4.2301, currency: "USD", createdAt: ms(now.addingTimeInterval(-15 * 24 * hour))),
                OrderRow(id: "ORD-DEMO-2201", userId: "carol", accountId: "ACC-C2", symbol: "MSFT", amount: 820.00, price: 410.00, quantity: 2.0, currency: "USD", createdAt: ms(now.addingTimeInterval(-40 * 24 * hour))),
            ],
        ]

        // Jobs
        let jobs: [String: [JobDto]] = [
            "alice": [
                JobDto(id: "JOB-1", userId: "alice", conversationId: aliceConv2Id, type: "invest", payload: "{\"symbol\":\"VWCE\",\"amount\":\"200\",\"fromAccountId\":\"ACC-A1\",\"dayOfMonth\":1}", status: "PENDING", runAt: nil, cron: "0 0 9 1 * *", intervalMinutes: nil, timezone: "Europe/Berlin", runCount: 3, lastRunAt: ms(now.addingTimeInterval(-3 * 24 * hour)), lastResult: "Invested 200.00 EUR in VWCE", createdAt: ms(now.addingTimeInterval(-90 * 24 * hour))),
                JobDto(id: "JOB-2", userId: "alice", conversationId: aliceConv2Id, type: "reminder", payload: "{\"text\":\"Pay rent\"}", status: "PENDING", runAt: ms(now.addingTimeInterval(2 * 24 * hour)), cron: nil, intervalMinutes: nil, timezone: "Europe/Berlin", runCount: 0, lastRunAt: nil, lastResult: nil, createdAt: ms(now.addingTimeInterval(-10 * 24 * hour))),
                JobDto(id: "JOB-3", userId: "alice", conversationId: aliceConv1Id, type: "transfer", payload: "{\"fromAccountId\":\"ACC-A1\",\"toUserId\":\"bob\",\"toAccountId\":\"ACC-B1\",\"amount\":\"50.00\",\"currency\":\"EUR\",\"note\":\"Dinner split\"}", status: "PAUSED", runAt: nil, cron: "0 0 18 1 * *", intervalMinutes: nil, timezone: "Europe/Berlin", runCount: 2, lastRunAt: ms(now.addingTimeInterval(-30 * 24 * hour)), lastResult: "Transfer of 50.00 EUR to Bob Müller completed", createdAt: ms(now.addingTimeInterval(-60 * 24 * hour))),
            ],
            "bob": [
                JobDto(id: "JOB-4", userId: "bob", conversationId: bobConvId, type: "reminder", payload: "{\"text\":\"Submit VAT return\"}", status: "PENDING", runAt: nil, cron: "0 0 9 10 * *", intervalMinutes: nil, timezone: "Europe/Berlin", runCount: 4, lastRunAt: ms(now.addingTimeInterval(-20 * 24 * hour)), lastResult: "Reminder: Submit VAT return", createdAt: ms(now.addingTimeInterval(-120 * 24 * hour))),
            ],
        ]

        let jobRuns: [String: [JobRunDto]] = [
            "JOB-1": [
                JobRunDto(id: "JOBRUN-1", jobId: "JOB-1", idempotencyKey: "job:JOB-1:run:1", scheduledFor: ms(now.addingTimeInterval(-3 * 24 * hour)), startedAt: ms(now.addingTimeInterval(-3 * 24 * hour)), finishedAt: ms(now.addingTimeInterval(-3 * 24 * hour + 4)), status: "SUCCESS", result: "Invested 200.00 EUR in VWCE"),
                JobRunDto(id: "JOBRUN-2", jobId: "JOB-1", idempotencyKey: "job:JOB-1:run:2", scheduledFor: ms(now.addingTimeInterval(-33 * 24 * hour)), startedAt: ms(now.addingTimeInterval(-33 * 24 * hour)), finishedAt: ms(now.addingTimeInterval(-33 * 24 * hour + 5)), status: "SUCCESS", result: "Invested 200.00 EUR in VWCE"),
            ],
            "JOB-3": [
                JobRunDto(id: "JOBRUN-3", jobId: "JOB-3", idempotencyKey: "job:JOB-3:run:1", scheduledFor: ms(now.addingTimeInterval(-30 * 24 * hour)), startedAt: ms(now.addingTimeInterval(-30 * 24 * hour)), finishedAt: ms(now.addingTimeInterval(-30 * 24 * hour + 6)), status: "SUCCESS", result: "Transfer of 50.00 EUR to Bob Müller completed"),
            ],
            "JOB-2": [],
        ]

        let kidsAccounts: [String: [KidsAccount]] = [
            "alice": [
                KidsAccount(accountId: "ACC-A4", parentUserId: "alice", childName: "Emma", birthDate: "2018-05-12", balance: 1250.00, currency: "EUR", adult: false),
            ],
            "carol": [
                KidsAccount(accountId: "ACC-C4", parentUserId: "carol", childName: "Liam", birthDate: "2009-03-02", balance: 4200.00, currency: "EUR", adult: false),
            ],
        ]

        let reports: [String: [ReportRow]] = [
            "alice": [
                ReportRow(id: "RPT-DEMO-1", userId: "alice", filename: "tax-report-2024.pdf", format: "pdf", scope: "all", year: 2024, sizeBytes: 18420, createdAt: ms(now.addingTimeInterval(-20 * 24 * hour))),
            ],
            "carol": [
                ReportRow(id: "RPT-DEMO-2", userId: "carol", filename: "tax-report-2024.csv", format: "csv", scope: "all", year: 2024, sizeBytes: 1240, createdAt: ms(now.addingTimeInterval(-35 * 24 * hour))),
            ],
        ]

        let documents: [DocumentInfo] = [
            DocumentInfo(id: "doc-demo-1", filename: "bank-terms.pdf", scope: "user", conversationId: nil, userId: "alice", sizeBytes: 182400, chunks: 12, uploadedAtEpochSeconds: Int64(now.addingTimeInterval(-15 * 24 * hour).timeIntervalSince1970)),
            DocumentInfo(id: "doc-demo-2", filename: "payroll-august.csv", scope: "chat", conversationId: aliceConv1Id, userId: "alice", sizeBytes: 8400, chunks: 3, uploadedAtEpochSeconds: Int64(now.addingTimeInterval(-2 * 24 * hour).timeIntervalSince1970)),
        ]

        return Data(
            conversations: conversations,
            accounts: accounts,
            transfers: transfers,
            notifications: notifications,
            insights: insights,
            preferences: preferences,
            proactiveSettings: proactiveSettings,
            holdingSeeds: holdingSeeds,
            orders: orders,
            jobs: jobs,
            jobRuns: jobRuns,
            kidsAccounts: kidsAccounts,
            reports: reports,
            documents: documents,
            nextNotificationId: 100,
            nextInsightId: 100,
            nextSequence: 500
        )
    }
}
