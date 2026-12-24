//
//  BackendService.swift
//  Bank Agent
//
//  Backend abstraction: live REST client with automatic fallback to the seeded
//  on-device demo store when the server is unreachable.
//

import Foundation

protocol BackendService: AnyObject {
    var isDemo: Bool { get }

    // Auth / push
    func authStatus() async throws -> AuthStatus
    func authMe() async throws -> AuthMe
    func pushStatus() async throws -> PushStatus
    func registerPushToken(token: String, userId: String, platform: String) async throws
    func unregisterPushToken(userId: String, token: String?) async throws

    // Notifications
    func listNotifications(userId: String, sinceId: Int, limit: Int?, unreadOnly: Bool) async throws -> NotificationPage
    func unreadCount(userId: String) async throws -> UnreadCount
    func markNotificationRead(id: Int, userId: String) async throws
    func markAllNotificationsRead(userId: String) async throws
    func deleteNotification(id: Int, userId: String) async throws

    // Accounts / transfers
    func listAccounts(userId: String) async throws -> [AccountRow]
    func listTransfers(userId: String) async throws -> [TransferRow]
    func createTransfer(userId: String, fromAccountId: String, toUserId: String, toAccountId: String, amount: String, currency: String?, note: String?, idempotencyKey: String?) async throws -> TransferResultDto

    // Jobs
    func listJobs(userId: String, conversationId: String?, status: String?) async throws -> [JobDto]
    func getJob(id: String, userId: String) async throws -> JobDetails
    func createJob(userId: String, body: [String: Any]) async throws -> JobDto
    func patchJob(id: String, userId: String, patch: [String: Any]) async throws -> JobDto
    func cancelJob(id: String, userId: String) async throws
    func runJobNow(id: String, userId: String) async throws -> JobDto

    // Proactive
    func getInsights(userId: String, type: String?, limit: Int) async throws -> [ProactiveInsight]
    func getPreferences(userId: String) async throws -> [String: Bool]
    func updatePreferences(userId: String, changes: [String: Bool]) async throws -> [String: Bool]
    func getProactiveSettings(userId: String) async throws -> ProactiveSettings
    func updateProactiveSettings(userId: String, settings: ProactiveSettings) async throws -> ProactiveSettings

    // Investments
    func listInstruments(userId: String) async throws -> [Instrument]
    func getPortfolio(userId: String) async throws -> [AccountPortfolio]
    func getFamilySummary(userId: String) async throws -> FamilySummary
    func listOrders(userId: String, limit: Int) async throws -> [OrderRow]
    func listInvestPlans(userId: String) async throws -> [JobDto]
    func pauseInvestPlan(id: String, userId: String) async throws -> JobDto
    func resumeInvestPlan(id: String, userId: String) async throws -> JobDto
    func cancelInvestPlan(id: String, userId: String) async throws -> InvestPlanCancel

    // Kids
    func listKidsAccounts(userId: String) async throws -> [KidsAccount]
    func createKidsAccount(userId: String, childName: String, birthDate: String) async throws -> KidsAccount
    func depositToKids(userId: String, accountId: String, fromAccountId: String, amount: Double) async throws -> TransferResultDto
    func kidsProjection(userId: String, accountId: String, monthlyAmount: Double, years: Int, annualReturnPct: Double) async throws -> [ProjectionPoint]

    // Reports
    func listReports(userId: String) async throws -> [ReportRow]
    func generateTaxReport(userId: String, year: Int, format: String, scope: String) async throws -> ReportRow
    func downloadReport(id: String, userId: String) async throws -> Data

    // Users / conversations / runs
    func listUsers() async throws -> [BankUser]
    func listConversations(userId: String) async throws -> [ConversationSummary]
    func createConversation(userId: String) async throws -> ConversationSummary
    func getConversation(id: String, userId: String) async throws -> ConversationDetail
    func deleteConversation(id: String, userId: String) async throws
    func sendMessage(userId: String, message: String, conversationId: String?) async throws -> StartRunResponse
    func getRunStatus(runId: String) async throws -> RunStatus
    func voiceChat(audioData: Data, fileName: String, mimeType: String, userId: String, conversationId: String?) async throws -> VoiceStartResponse
    func downloadRunAudio(runId: String) async throws -> Data?

    // Documents
    func listDocuments(userId: String, conversationId: String?) async throws -> [DocumentInfo]
    func uploadDocument(data: Data, fileName: String, mimeType: String, userId: String, scope: String, conversationId: String?) async throws -> DocumentInfo
    func deleteDocument(id: String, userId: String) async throws

    // Voice / tools
    func voiceStatus() async throws -> VoiceStatus
    func listTools() async throws -> ToolStatus
}

/// Routes calls to the live backend and transparently falls back to the seeded
/// on-device demo store on transport failures (never on 401/4xx responses).
final class FallbackBackend: BackendService, @unchecked Sendable {
    private let lock = NSLock()
    private let demo: DemoBackend
    private var live: APIClient
    private var active: BackendService
    private var demoActive: Bool
    private var connectionChange: ((Bool) -> Void)?

    init(baseUrl: String) {
        self.demo = DemoBackend()
        let client = APIClient(baseUrl: baseUrl)
        self.live = client
        self.active = client
        self.demoActive = false
    }

    var onConnectionChange: ((Bool) -> Void)? {
        get { lock.withLock { connectionChange } }
        set { lock.withLock { connectionChange = newValue } }
    }

    var isDemo: Bool { lock.withLock { demoActive } }

    var currentBaseUrl: String { lock.withLock { live.baseUrl } }

    var liveClient: APIClient { lock.withLock { live } }

    private func snapshot() -> (BackendService, Bool) {
        lock.withLock { (active, demoActive) }
    }

    private func switchToDemo() {
        var notify: ((Bool) -> Void)?
        lock.withLock {
            guard !demoActive else { return }
            demoActive = true
            active = demo
            notify = connectionChange
        }
        notify?(false)
    }

    private func switchToLive() {
        var notify: ((Bool) -> Void)?
        lock.withLock {
            guard demoActive else { return }
            demoActive = false
            active = live
            notify = connectionChange
        }
        notify?(true)
    }

    private func perform<T>(_ op: (BackendService) async throws -> T) async throws -> T {
        let (current, isDemoActive) = snapshot()
        do {
            return try await op(current)
        } catch let error as ApiError where error.status == 0 {
            if !isDemoActive {
                CrashLog.log(error, context: "backend fallback")
                switchToDemo()
                return try await op(demo)
            }
            throw error
        }
    }

    /// Probes the configured base URL. On success the live backend becomes active;
    /// otherwise the seeded demo store takes over.
    @discardableResult
    func reconnect(baseUrl: String) async -> Bool {
        let client = APIClient(baseUrl: baseUrl)
        lock.withLock { live = client }
        do {
            _ = try await client.authStatus()
            lock.withLock {
                active = client
                demoActive = false
            }
            onConnectionChange?(true)
            return true
        } catch {
            lock.withLock {
                active = demo
                demoActive = true
            }
            if let apiError = error as? ApiError, apiError.status == 0 {
                CrashLog.log("Backend unreachable at \(client.baseUrl) – using demo data", context: "backend")
            }
            onConnectionChange?(false)
            return false
        }
    }

    /// Optional SSE stream — only when the live backend is active.
    func streamRun(runId: String, onEvent: @escaping (_ type: String, _ text: String) -> Void) async -> Bool {
        let (current, _) = snapshot()
        guard let client = current as? APIClient else { return false }
        return await client.streamRun(runId: runId, onEvent: onEvent)
    }

    // MARK: - BackendService

    func authStatus() async throws -> AuthStatus {
        try await perform { try await $0.authStatus() }
    }

    func authMe() async throws -> AuthMe {
        try await perform { try await $0.authMe() }
    }

    func pushStatus() async throws -> PushStatus {
        try await perform { try await $0.pushStatus() }
    }

    func registerPushToken(token: String, userId: String, platform: String) async throws {
        try await perform { try await $0.registerPushToken(token: token, userId: userId, platform: platform) }
    }

    func unregisterPushToken(userId: String, token: String?) async throws {
        try await perform { try await $0.unregisterPushToken(userId: userId, token: token) }
    }

    func listNotifications(userId: String, sinceId: Int, limit: Int?, unreadOnly: Bool) async throws -> NotificationPage {
        try await perform { try await $0.listNotifications(userId: userId, sinceId: sinceId, limit: limit, unreadOnly: unreadOnly) }
    }

    func unreadCount(userId: String) async throws -> UnreadCount {
        try await perform { try await $0.unreadCount(userId: userId) }
    }

    func markNotificationRead(id: Int, userId: String) async throws {
        try await perform { try await $0.markNotificationRead(id: id, userId: userId) }
    }

    func markAllNotificationsRead(userId: String) async throws {
        try await perform { try await $0.markAllNotificationsRead(userId: userId) }
    }

    func deleteNotification(id: Int, userId: String) async throws {
        try await perform { try await $0.deleteNotification(id: id, userId: userId) }
    }

    func listAccounts(userId: String) async throws -> [AccountRow] {
        try await perform { try await $0.listAccounts(userId: userId) }
    }

    func listTransfers(userId: String) async throws -> [TransferRow] {
        try await perform { try await $0.listTransfers(userId: userId) }
    }

    func createTransfer(userId: String, fromAccountId: String, toUserId: String, toAccountId: String, amount: String, currency: String?, note: String?, idempotencyKey: String?) async throws -> TransferResultDto {
        try await perform {
            try await $0.createTransfer(userId: userId, fromAccountId: fromAccountId, toUserId: toUserId, toAccountId: toAccountId, amount: amount, currency: currency, note: note, idempotencyKey: idempotencyKey)
        }
    }

    func listJobs(userId: String, conversationId: String?, status: String?) async throws -> [JobDto] {
        try await perform { try await $0.listJobs(userId: userId, conversationId: conversationId, status: status) }
    }

    func getJob(id: String, userId: String) async throws -> JobDetails {
        try await perform { try await $0.getJob(id: id, userId: userId) }
    }

    func createJob(userId: String, body: [String: Any]) async throws -> JobDto {
        try await perform { try await $0.createJob(userId: userId, body: body) }
    }

    func patchJob(id: String, userId: String, patch: [String: Any]) async throws -> JobDto {
        try await perform { try await $0.patchJob(id: id, userId: userId, patch: patch) }
    }

    func cancelJob(id: String, userId: String) async throws {
        try await perform { try await $0.cancelJob(id: id, userId: userId) }
    }

    func runJobNow(id: String, userId: String) async throws -> JobDto {
        try await perform { try await $0.runJobNow(id: id, userId: userId) }
    }

    func getInsights(userId: String, type: String?, limit: Int) async throws -> [ProactiveInsight] {
        try await perform { try await $0.getInsights(userId: userId, type: type, limit: limit) }
    }

    func getPreferences(userId: String) async throws -> [String: Bool] {
        try await perform { try await $0.getPreferences(userId: userId) }
    }

    func updatePreferences(userId: String, changes: [String: Bool]) async throws -> [String: Bool] {
        try await perform { try await $0.updatePreferences(userId: userId, changes: changes) }
    }

    func getProactiveSettings(userId: String) async throws -> ProactiveSettings {
        try await perform { try await $0.getProactiveSettings(userId: userId) }
    }

    func updateProactiveSettings(userId: String, settings: ProactiveSettings) async throws -> ProactiveSettings {
        try await perform { try await $0.updateProactiveSettings(userId: userId, settings: settings) }
    }

    func listInstruments(userId: String) async throws -> [Instrument] {
        try await perform { try await $0.listInstruments(userId: userId) }
    }

    func getPortfolio(userId: String) async throws -> [AccountPortfolio] {
        try await perform { try await $0.getPortfolio(userId: userId) }
    }

    func getFamilySummary(userId: String) async throws -> FamilySummary {
        try await perform { try await $0.getFamilySummary(userId: userId) }
    }

    func listOrders(userId: String, limit: Int) async throws -> [OrderRow] {
        try await perform { try await $0.listOrders(userId: userId, limit: limit) }
    }

    func listInvestPlans(userId: String) async throws -> [JobDto] {
        try await perform { try await $0.listInvestPlans(userId: userId) }
    }

    func pauseInvestPlan(id: String, userId: String) async throws -> JobDto {
        try await perform { try await $0.pauseInvestPlan(id: id, userId: userId) }
    }

    func resumeInvestPlan(id: String, userId: String) async throws -> JobDto {
        try await perform { try await $0.resumeInvestPlan(id: id, userId: userId) }
    }

    func cancelInvestPlan(id: String, userId: String) async throws -> InvestPlanCancel {
        try await perform { try await $0.cancelInvestPlan(id: id, userId: userId) }
    }

    func listKidsAccounts(userId: String) async throws -> [KidsAccount] {
        try await perform { try await $0.listKidsAccounts(userId: userId) }
    }

    func createKidsAccount(userId: String, childName: String, birthDate: String) async throws -> KidsAccount {
        try await perform { try await $0.createKidsAccount(userId: userId, childName: childName, birthDate: birthDate) }
    }

    func depositToKids(userId: String, accountId: String, fromAccountId: String, amount: Double) async throws -> TransferResultDto {
        try await perform { try await $0.depositToKids(userId: userId, accountId: accountId, fromAccountId: fromAccountId, amount: amount) }
    }

    func kidsProjection(userId: String, accountId: String, monthlyAmount: Double, years: Int, annualReturnPct: Double) async throws -> [ProjectionPoint] {
        try await perform { try await $0.kidsProjection(userId: userId, accountId: accountId, monthlyAmount: monthlyAmount, years: years, annualReturnPct: annualReturnPct) }
    }

    func listReports(userId: String) async throws -> [ReportRow] {
        try await perform { try await $0.listReports(userId: userId) }
    }

    func generateTaxReport(userId: String, year: Int, format: String, scope: String) async throws -> ReportRow {
        try await perform { try await $0.generateTaxReport(userId: userId, year: year, format: format, scope: scope) }
    }

    func downloadReport(id: String, userId: String) async throws -> Data {
        try await perform { try await $0.downloadReport(id: id, userId: userId) }
    }

    func listUsers() async throws -> [BankUser] {
        try await perform { try await $0.listUsers() }
    }

    func listConversations(userId: String) async throws -> [ConversationSummary] {
        try await perform { try await $0.listConversations(userId: userId) }
    }

    func createConversation(userId: String) async throws -> ConversationSummary {
        try await perform { try await $0.createConversation(userId: userId) }
    }

    func getConversation(id: String, userId: String) async throws -> ConversationDetail {
        try await perform { try await $0.getConversation(id: id, userId: userId) }
    }

    func deleteConversation(id: String, userId: String) async throws {
        try await perform { try await $0.deleteConversation(id: id, userId: userId) }
    }

    func sendMessage(userId: String, message: String, conversationId: String?) async throws -> StartRunResponse {
        try await perform { try await $0.sendMessage(userId: userId, message: message, conversationId: conversationId) }
    }

    func getRunStatus(runId: String) async throws -> RunStatus {
        try await perform { try await $0.getRunStatus(runId: runId) }
    }

    func voiceChat(audioData: Data, fileName: String, mimeType: String, userId: String, conversationId: String?) async throws -> VoiceStartResponse {
        try await perform { try await $0.voiceChat(audioData: audioData, fileName: fileName, mimeType: mimeType, userId: userId, conversationId: conversationId) }
    }

    func downloadRunAudio(runId: String) async throws -> Data? {
        try await perform { try await $0.downloadRunAudio(runId: runId) }
    }

    func listDocuments(userId: String, conversationId: String?) async throws -> [DocumentInfo] {
        try await perform { try await $0.listDocuments(userId: userId, conversationId: conversationId) }
    }

    func uploadDocument(data: Data, fileName: String, mimeType: String, userId: String, scope: String, conversationId: String?) async throws -> DocumentInfo {
        try await perform { try await $0.uploadDocument(data: data, fileName: fileName, mimeType: mimeType, userId: userId, scope: scope, conversationId: conversationId) }
    }

    func deleteDocument(id: String, userId: String) async throws {
        try await perform { try await $0.deleteDocument(id: id, userId: userId) }
    }

    func voiceStatus() async throws -> VoiceStatus {
        try await perform { try await $0.voiceStatus() }
    }

    func listTools() async throws -> ToolStatus {
        try await perform { try await $0.listTools() }
    }
}
