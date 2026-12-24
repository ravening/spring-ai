//
//  APIClient.swift
//  Bank Agent
//
//  Typed async/await client for the bank-agent REST API (port of lib/api.ts).
//

import Foundation

struct ApiError: LocalizedError, Hashable {
    let message: String
    let status: Int

    var errorDescription: String? { message }

    /// True for transport-level failures (offline, timeout, unreachable host).
    var isNetworkFailure: Bool { status == 0 }
}

final class APIClient: BackendService, @unchecked Sendable {
    let baseUrl: String
    private let tokenProvider: () -> String?
    private let session: URLSession

    var isDemo: Bool { false }

    init(baseUrl: String, tokenProvider: @escaping () -> String? = { TokenStore.shared.token }) {
        self.baseUrl = AppConfig.normalizeBaseUrl(baseUrl)
        self.tokenProvider = tokenProvider
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    private var decoder: JSONDecoder { JSONDecoder() }

    // MARK: - Low-level request

    private func send(
        _ path: String,
        method: String = "GET",
        params: [(String, String?)] = [],
        body: [String: Any]? = nil,
        rawBody: Data? = nil,
        contentType: String? = nil,
        timeout: TimeInterval = 30
    ) async throws -> Data {
        guard let url = AppConfig.buildUrl(baseUrl, path: path, params: params) else {
            throw ApiError(message: "Invalid backend URL", status: -2)
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = tokenProvider(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            guard JSONSerialization.isValidJSONObject(body) else {
                throw ApiError(message: "Could not encode request body", status: -2)
            }
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let rawBody {
            request.httpBody = rawBody
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            let message = error.code == .timedOut ? "Request timed out" : error.localizedDescription
            throw ApiError(message: message, status: 0)
        } catch {
            throw ApiError(message: error.localizedDescription, status: 0)
        }

        guard let http = response as? HTTPURLResponse else {
            throw ApiError(message: "Network error", status: 0)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ApiError(message: Self.errorMessage(status: http.statusCode, data: data), status: http.statusCode)
        }
        return data
    }

    private static func errorMessage(status: Int, data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["message", "error", "detail"] {
                if let value = object[key] as? String, !value.trimmed.isEmpty { return value }
            }
        }
        if let text = String(data: data, encoding: .utf8), !text.trimmed.isEmpty {
            return String(text.trimmed.prefix(300))
        }
        return "Request failed with HTTP \(status)"
    }

    private func request<T: Decodable>(
        _ path: String,
        method: String = "GET",
        params: [(String, String?)] = [],
        body: [String: Any]? = nil,
        timeout: TimeInterval = 30
    ) async throws -> T {
        let data = try await send(path, method: method, params: params, body: body, timeout: timeout)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            CrashLog.log("Decode failed for \(path): \(error.localizedDescription)", context: "api")
            throw ApiError(message: "Unexpected response from the server", status: -2)
        }
    }

    private func requestVoid(
        _ path: String,
        method: String = "GET",
        params: [(String, String?)] = [],
        body: [String: Any]? = nil,
        timeout: TimeInterval = 30
    ) async throws {
        _ = try await send(path, method: method, params: params, body: body, timeout: timeout)
    }

    private func encoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    // MARK: - Auth / push

    func authStatus() async throws -> AuthStatus {
        try await request("/api/auth/status")
    }

    func authMe() async throws -> AuthMe {
        try await request("/api/auth/me")
    }

    func pushStatus() async throws -> PushStatus {
        try await request("/api/notifications/status")
    }

    func registerPushToken(token: String, userId: String, platform: String) async throws {
        try await requestVoid("/api/notifications/register", method: "POST", body: [
            "token": token, "userId": userId, "platform": platform,
        ])
    }

    func unregisterPushToken(userId: String, token: String?) async throws {
        try await requestVoid("/api/notifications/register", method: "DELETE", params: [
            ("userId", userId), ("token", token),
        ])
    }

    // MARK: - Notification inbox

    func listNotifications(userId: String, sinceId: Int, limit: Int?, unreadOnly: Bool) async throws -> NotificationPage {
        try await request("/api/notifications", params: [
            ("userId", userId),
            ("sinceId", String(sinceId)),
            ("limit", limit.map(String.init)),
            ("unreadOnly", String(unreadOnly)),
        ])
    }

    func unreadCount(userId: String) async throws -> UnreadCount {
        try await request("/api/notifications/unread-count", params: [("userId", userId)])
    }

    func markNotificationRead(id: Int, userId: String) async throws {
        try await requestVoid("/api/notifications/\(id)/read", method: "POST", params: [("userId", userId)])
    }

    func markAllNotificationsRead(userId: String) async throws {
        try await requestVoid("/api/notifications/read-all", method: "POST", params: [("userId", userId)])
    }

    func deleteNotification(id: Int, userId: String) async throws {
        try await requestVoid("/api/notifications/\(id)", method: "DELETE", params: [("userId", userId)])
    }

    // MARK: - Accounts / transfers

    func listAccounts(userId: String) async throws -> [AccountRow] {
        try await request("/api/accounts", params: [("userId", userId)])
    }

    func listTransfers(userId: String) async throws -> [TransferRow] {
        try await request("/api/transfers", params: [("userId", userId)])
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
        var body: [String: Any] = [
            "userId": userId,
            "fromAccountId": fromAccountId,
            "toUserId": toUserId,
            "toAccountId": toAccountId,
            "amount": amount,
        ]
        if let currency, !currency.isEmpty { body["currency"] = currency }
        if let note, !note.isEmpty { body["note"] = note }
        if let idempotencyKey, !idempotencyKey.isEmpty { body["idempotencyKey"] = idempotencyKey }
        return try await request("/api/transfers", method: "POST", body: body)
    }

    // MARK: - Jobs

    func listJobs(userId: String, conversationId: String?, status: String?) async throws -> [JobDto] {
        try await request("/api/jobs", params: [
            ("userId", userId), ("conversationId", conversationId), ("status", status),
        ])
    }

    func getJob(id: String, userId: String) async throws -> JobDetails {
        try await request("/api/jobs/\(encoded(id))", params: [("userId", userId)])
    }

    func createJob(userId: String, body: [String: Any]) async throws -> JobDto {
        var payload = body
        payload["userId"] = userId
        return try await request("/api/jobs", method: "POST", body: payload)
    }

    func patchJob(id: String, userId: String, patch: [String: Any]) async throws -> JobDto {
        var payload = patch
        payload["userId"] = userId
        return try await request("/api/jobs/\(encoded(id))", method: "PATCH", body: payload)
    }

    func cancelJob(id: String, userId: String) async throws {
        try await requestVoid("/api/jobs/\(encoded(id))", method: "DELETE", params: [("userId", userId)])
    }

    func runJobNow(id: String, userId: String) async throws -> JobDto {
        try await request("/api/jobs/\(encoded(id))/run", method: "POST", params: [("userId", userId)])
    }

    // MARK: - Proactive insights + preferences

    func getInsights(userId: String, type: String?, limit: Int) async throws -> [ProactiveInsight] {
        try await request("/api/proactive/insights", params: [
            ("userId", userId), ("type", type), ("limit", String(limit)),
        ])
    }

    func getPreferences(userId: String) async throws -> [String: Bool] {
        try await request("/api/proactive/preferences", params: [("userId", userId)])
    }

    func updatePreferences(userId: String, changes: [String: Bool]) async throws -> [String: Bool] {
        try await request("/api/proactive/preferences", method: "PUT", params: [("userId", userId)], body: changes)
    }

    func getProactiveSettings(userId: String) async throws -> ProactiveSettings {
        try await request("/api/proactive/settings", params: [("userId", userId)])
    }

    func updateProactiveSettings(userId: String, settings: ProactiveSettings) async throws -> ProactiveSettings {
        try await request("/api/proactive/settings", method: "PUT", params: [("userId", userId)], body: [
            "timezone": settings.timezone,
            "aiClassificationEnabled": settings.aiClassificationEnabled,
        ])
    }

    // MARK: - Investments

    func listInstruments(userId: String) async throws -> [Instrument] {
        try await request("/api/invest/instruments", params: [("userId", userId)])
    }

    func getPortfolio(userId: String) async throws -> [AccountPortfolio] {
        try await request("/api/invest/portfolio", params: [("userId", userId)])
    }

    func getFamilySummary(userId: String) async throws -> FamilySummary {
        try await request("/api/invest/portfolio/family", params: [("userId", userId)])
    }

    func listOrders(userId: String, limit: Int) async throws -> [OrderRow] {
        try await request("/api/invest/orders", params: [("userId", userId), ("limit", String(limit))])
    }

    func listInvestPlans(userId: String) async throws -> [JobDto] {
        try await request("/api/invest/plans", params: [("userId", userId)])
    }

    func pauseInvestPlan(id: String, userId: String) async throws -> JobDto {
        try await request("/api/invest/plans/\(encoded(id))/pause", method: "POST", params: [("userId", userId)])
    }

    func resumeInvestPlan(id: String, userId: String) async throws -> JobDto {
        try await request("/api/invest/plans/\(encoded(id))/resume", method: "POST", params: [("userId", userId)])
    }

    func cancelInvestPlan(id: String, userId: String) async throws -> InvestPlanCancel {
        try await request("/api/invest/plans/\(encoded(id))/cancel", method: "POST", params: [("userId", userId)])
    }

    // MARK: - Kids

    func listKidsAccounts(userId: String) async throws -> [KidsAccount] {
        try await request("/api/kids/accounts", params: [("userId", userId)])
    }

    func createKidsAccount(userId: String, childName: String, birthDate: String) async throws -> KidsAccount {
        try await request("/api/kids/accounts", method: "POST", params: [("userId", userId)], body: [
            "childName": childName, "birthDate": birthDate,
        ])
    }

    func depositToKids(userId: String, accountId: String, fromAccountId: String, amount: Double) async throws -> TransferResultDto {
        try await request("/api/kids/accounts/\(encoded(accountId))/deposit", method: "POST", params: [("userId", userId)], body: [
            "fromAccountId": fromAccountId, "amount": amount,
        ])
    }

    func kidsProjection(userId: String, accountId: String, monthlyAmount: Double, years: Int, annualReturnPct: Double) async throws -> [ProjectionPoint] {
        try await request("/api/kids/accounts/\(encoded(accountId))/projection", params: [
            ("userId", userId),
            ("monthlyAmount", String(monthlyAmount)),
            ("years", String(years)),
            ("annualReturnPct", String(annualReturnPct)),
        ])
    }

    // MARK: - Reports

    func listReports(userId: String) async throws -> [ReportRow] {
        try await request("/api/reports", params: [("userId", userId)])
    }

    func generateTaxReport(userId: String, year: Int, format: String, scope: String) async throws -> ReportRow {
        try await request("/api/reports/tax", method: "POST", params: [
            ("userId", userId), ("year", String(year)), ("format", format), ("scope", scope),
        ])
    }

    func downloadReport(id: String, userId: String) async throws -> Data {
        try await send("/api/reports/\(encoded(id))/download", params: [("userId", userId)], timeout: 60)
    }

    // MARK: - Users / conversations

    func listUsers() async throws -> [BankUser] {
        try await request("/api/users")
    }

    func listConversations(userId: String) async throws -> [ConversationSummary] {
        try await request("/api/conversations", params: [("userId", userId)])
    }

    func createConversation(userId: String) async throws -> ConversationSummary {
        try await request("/api/conversations", method: "POST", body: ["userId": userId])
    }

    func getConversation(id: String, userId: String) async throws -> ConversationDetail {
        try await request("/api/conversations/\(encoded(id))", params: [("userId", userId)])
    }

    func deleteConversation(id: String, userId: String) async throws {
        try await requestVoid("/api/conversations/\(encoded(id))", method: "DELETE", params: [("userId", userId)])
    }

    func sendMessage(userId: String, message: String, conversationId: String?) async throws -> StartRunResponse {
        var body: [String: Any] = ["userId": userId, "message": message]
        if let conversationId, !conversationId.isEmpty { body["conversationId"] = conversationId }
        return try await request("/api/chat", method: "POST", body: body)
    }

    func getRunStatus(runId: String) async throws -> RunStatus {
        try await request("/api/runs/\(encoded(runId))")
    }

    func downloadRunAudio(runId: String) async throws -> Data? {
        guard let data = try? await send("/api/runs/\(encoded(runId))/audio", timeout: 30) else { return nil }
        return data.isEmpty ? nil : data
    }

    // MARK: - Documents

    func listDocuments(userId: String, conversationId: String?) async throws -> [DocumentInfo] {
        try await request("/api/documents", params: [("userId", userId), ("conversationId", conversationId)])
    }

    func uploadDocument(data: Data, fileName: String, mimeType: String, userId: String, scope: String, conversationId: String?) async throws -> DocumentInfo {
        if scope == "chat" && (conversationId ?? "").isEmpty {
            throw ApiError(message: "conversationId is required when scope=chat", status: 0)
        }
        let boundary = "bankagent-\(UUID().uuidString)"
        var body = Data()
        func append(_ string: String) {
            body.append(string.data(using: .utf8) ?? Data())
        }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName.replacingOccurrences(of: "\"", with: "'"))\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(data)
        append("\r\n")
        var fields: [(String, String)] = [("userId", userId), ("scope", scope)]
        if let conversationId, !conversationId.isEmpty { fields.append(("conversationId", conversationId)) }
        for (name, value) in fields {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            append("\(value)\r\n")
        }
        append("--\(boundary)--\r\n")
        let raw = try await send(
            "/api/documents",
            method: "POST",
            rawBody: body,
            contentType: "multipart/form-data; boundary=\(boundary)",
            timeout: 120
        )
        do { return try decoder.decode(DocumentInfo.self, from: raw) } catch {
            throw ApiError(message: "Unexpected response from the server", status: -2)
        }
    }

    func deleteDocument(id: String, userId: String) async throws {
        try await requestVoid("/api/documents/\(encoded(id))", method: "DELETE", params: [("userId", userId)])
    }

    // MARK: - Voice / tools

    func voiceStatus() async throws -> VoiceStatus {
        try await request("/api/voice/status")
    }

    func listTools() async throws -> ToolStatus {
        try await request("/api/tools")
    }

    func voiceChat(audioData: Data, fileName: String, mimeType: String, userId: String, conversationId: String?) async throws -> VoiceStartResponse {
        let boundary = "bankagent-\(UUID().uuidString)"
        var body = Data()
        func append(_ string: String) {
            body.append(string.data(using: .utf8) ?? Data())
        }
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"audio\"; filename=\"\(fileName)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(audioData)
        append("\r\n")
        var fields: [(String, String)] = [("userId", userId)]
        if let conversationId, !conversationId.isEmpty { fields.append(("conversationId", conversationId)) }
        for (name, value) in fields {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            append("\(value)\r\n")
        }
        append("--\(boundary)--\r\n")
        let raw = try await send(
            "/api/chat/voice",
            method: "POST",
            rawBody: body,
            contentType: "multipart/form-data; boundary=\(boundary)",
            timeout: 120
        )
        do { return try decoder.decode(VoiceStartResponse.self, from: raw) } catch {
            throw ApiError(message: "Unexpected response from the server", status: -2)
        }
    }

    // MARK: - SSE answer stream

    /// Optional SSE answer stream. Returns false when streaming is unavailable so the
    /// caller falls back to polling GET /api/runs/{runId}.
    func streamRun(runId: String, onEvent: @escaping (_ type: String, _ text: String) -> Void) async -> Bool {
        guard let url = AppConfig.buildUrl(baseUrl, path: "/api/runs/\(encoded(runId))/stream") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "GET"
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let token = tokenProvider(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
            var eventName = "delta"
            var dataLines: [String] = []

            func dispatch() {
                guard !dataLines.isEmpty else { return }
                let raw = dataLines.joined(separator: "\n")
                dataLines.removeAll()
                guard let payload = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { return }
                let delta = payload["delta"] as? String ?? ""
                let type = (eventName == "draft" || eventName == "done") ? eventName : "delta"
                onEvent(type, delta)
            }

            for try await line in bytes.lines {
                if line.hasPrefix("event:") {
                    eventName = String(line.dropFirst(6)).trimmed
                } else if line.hasPrefix("data:") {
                    dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                } else if line.trimmed.isEmpty {
                    dispatch()
                    eventName = "delta"
                }
            }
            dispatch()
            return true
        } catch {
            return false
        }
    }
}
