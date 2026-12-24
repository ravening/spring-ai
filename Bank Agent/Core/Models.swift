//
//  Models.swift
//  Bank Agent
//
//  Wire types mirroring the bank-agent REST API (Spring records -> JSON).
//

import Foundation

// MARK: - Auth / identity

struct AuthStatus: Codable, Hashable {
    var enabled: Bool
    var tokens: Int?
}

struct AuthMe: Codable, Hashable {
    var userId: String
    var authenticated: Bool?
}

struct PushStatus: Codable, Hashable {
    var enabled: Bool
    var registrations: Int?
}

struct BankUser: Codable, Identifiable, Hashable {
    var id: String
    var displayName: String
    var segment: String
    var homeBranch: String
}

// MARK: - Conversations / runs

struct ConversationSummary: Codable, Identifiable, Hashable {
    var id: String
    var userId: String
    var title: String
    var updatedAt: String?
    var messageCount: Int?
    var active: Bool?
    var activeRunId: String?

    var isActive: Bool { active ?? false }
}

struct ConversationMessage: Codable, Hashable {
    var role: String
    var content: String
    var createdAt: String?
}

struct DocumentInfo: Codable, Identifiable, Hashable {
    var id: String
    var filename: String
    var scope: String
    var conversationId: String?
    var userId: String
    var sizeBytes: Int?
    var chunks: Int?
    var uploadedAtEpochSeconds: Int64?
}

struct ConversationDetail: Codable, Hashable {
    var id: String
    var userId: String
    var title: String
    var active: Bool?
    var activeRunId: String?
    var messages: [ConversationMessage]
    var documents: [DocumentInfo]

    var isActive: Bool { active ?? false }
}

struct StartRunResponse: Codable, Hashable {
    var conversationId: String
    var runId: String
}

struct VoiceStartResponse: Codable, Hashable {
    var conversationId: String
    var runId: String
    var message: String?
}

struct AgentEvent: Codable, Hashable {
    var at: String?
    var type: String
    var agent: String
    var message: String
    var detail: String?
    var durationMs: Int?
}

struct ToolCallRecord: Codable, Hashable {
    var at: String?
    var agent: String
    var origin: String
    var name: String
    var arguments: String
    var result: String
    var durationMs: Int?
    var error: Bool?
}

struct RunStatus: Codable, Hashable {
    var runId: String
    var conversationId: String
    var userId: String
    var status: String
    var message: String?
    var answer: String?
    var error: String?
    var createdAt: String?
    var finishedAt: String?
    var events: [AgentEvent]
    var toolCalls: [ToolCallRecord]

    var isRunning: Bool { status == "RUNNING" }
    var isFailed: Bool { status == "FAILED" }
}

// MARK: - Voice / tools

struct VoiceStatus: Codable, Hashable {
    var stt: Bool
    var tts: Bool
}

struct McpToolInfo: Codable, Identifiable, Hashable {
    var name: String
    var description: String

    var id: String { name }
}

struct McpState: Codable, Hashable {
    var state: String?
    var endpoint: String?
    var tools: [McpToolInfo]?
    var error: String?
}

struct ToolStatus: Codable, Hashable {
    var localTools: [String]
    var mcp: McpState
}

struct AttachmentAsset: Hashable {
    var data: Data
    var name: String
    var mimeType: String
    var sizeBytes: Int { data.count }
}

// MARK: - Notifications

struct NotificationDto: Codable, Identifiable, Hashable {
    var id: Int
    var userId: String
    var conversationId: String
    var type: String
    var title: String
    var body: String
    var detail: String?
    var jobId: String?
    var read: Bool
    var createdAt: Int64
}

struct NotificationPage: Codable, Hashable {
    var unreadCount: Int
    var items: [NotificationDto]
}

struct UnreadCount: Codable, Hashable {
    var count: Int
}

// MARK: - Accounts / transfers

struct AccountRow: Codable, Identifiable, Hashable {
    var accountId: String
    var userId: String
    var name: String
    var type: String
    var currency: String
    var balance: Double
    var iban: String

    var id: String { accountId }
}

struct TransferResultDto: Codable, Hashable {
    var txnId: String
    var fromAccountId: String
    var toAccountId: String
    var amount: Double
    var currency: String
    var senderOldBalance: Double
    var senderNewBalance: Double
    var recipientOldBalance: Double
    var recipientNewBalance: Double
    var duplicate: Bool
}

struct TransferRow: Codable, Identifiable, Hashable {
    var id: String
    var fromUserId: String
    var fromAccountId: String
    var toUserId: String
    var toAccountId: String
    var amount: Double
    var currency: String
    var note: String?
    var fromOldBalance: Double
    var fromNewBalance: Double
    var toOldBalance: Double
    var toNewBalance: Double
    var createdAt: Int64
}

// MARK: - Jobs

struct JobDto: Codable, Identifiable, Hashable {
    var id: String
    var userId: String
    var conversationId: String?
    var type: String
    var payload: String
    var status: String
    var runAt: Int64?
    var cron: String?
    var intervalMinutes: Int?
    var timezone: String?
    var runCount: Int?
    var lastRunAt: Int64?
    var lastResult: String?
    var createdAt: Int64?
}

struct JobRunDto: Codable, Identifiable, Hashable {
    var id: String
    var jobId: String
    var idempotencyKey: String?
    var scheduledFor: Int64?
    var startedAt: Int64?
    var finishedAt: Int64?
    var status: String
    var result: String?
}

struct JobDetails: Codable, Hashable {
    var job: JobDto
    var runs: [JobRunDto]
}

// MARK: - Proactive insights

struct ProactiveInsight: Codable, Identifiable, Hashable {
    var id: Int
    var userId: String
    var type: String
    var category: String
    var title: String
    var body: String
    var detail: String?
    var period: String?
    var createdAt: Int64
}

struct ProactiveSettings: Codable, Hashable {
    var timezone: String
    var aiClassificationEnabled: Bool
}

// MARK: - Investments

struct Instrument: Codable, Identifiable, Hashable {
    var symbol: String
    var name: String
    var kind: String
    var sector: String
    var currency: String
    var price: Double
    var dayChangePct: Double

    var id: String { symbol }
}

struct Holding: Codable, Identifiable, Hashable {
    var accountId: String
    var symbol: String
    var quantity: Double
    var avgPrice: Double
    var invested: Double
    var currentValue: Double
    var profitLoss: Double

    var id: String { accountId + ":" + symbol }
}

struct AccountPortfolio: Codable, Identifiable, Hashable {
    var accountId: String
    var accountName: String
    var owner: String
    var cashBalance: Double
    var currency: String
    var holdings: [Holding]
    var totalInvested: Double
    var totalValue: Double
    var totalProfitLoss: Double

    var id: String { accountId }
}

struct OrderRow: Codable, Identifiable, Hashable {
    var id: String
    var userId: String
    var accountId: String
    var symbol: String
    var amount: Double
    var price: Double
    var quantity: Double
    var currency: String
    var createdAt: Int64
}

struct FamilySummary: Codable, Hashable {
    var userId: String?
    var accounts: Int
    var totalInvested: Double
    var totalValue: Double
    var totalProfitLoss: Double

    enum CodingKeys: String, CodingKey {
        case userId, accounts, totalInvested, totalValue, totalProfitLoss
    }

    init(userId: String? = nil, accounts: Int = 0, totalInvested: Double = 0, totalValue: Double = 0, totalProfitLoss: Double = 0) {
        self.userId = userId
        self.accounts = accounts
        self.totalInvested = totalInvested
        self.totalValue = totalValue
        self.totalProfitLoss = totalProfitLoss
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try? c.decodeIfPresent(String.self, forKey: .userId)
        accounts = FamilySummary.intValue(c, .accounts) ?? 0
        totalInvested = FamilySummary.doubleValue(c, .totalInvested) ?? 0
        totalValue = FamilySummary.doubleValue(c, .totalValue) ?? 0
        totalProfitLoss = FamilySummary.doubleValue(c, .totalProfitLoss) ?? 0
    }

    private static func doubleValue(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let v = try? c.decode(Double.self, forKey: key) { return v }
        if let v = try? c.decode(Int.self, forKey: key) { return Double(v) }
        if let s = try? c.decode(String.self, forKey: key) { return Double(s) }
        return nil
    }

    private static func intValue(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Int? {
        if let v = try? c.decode(Int.self, forKey: key) { return v }
        if let s = try? c.decode(String.self, forKey: key) { return Int(s) }
        return nil
    }
}

struct InvestPlanCancel: Codable, Hashable {
    var id: String
    var status: String
}

// MARK: - Kids / reports

struct KidsAccount: Codable, Identifiable, Hashable {
    var accountId: String
    var parentUserId: String
    var childName: String
    var birthDate: String
    var balance: Double
    var currency: String
    var adult: Bool

    var id: String { accountId }
}

struct ProjectionPoint: Codable, Identifiable, Hashable {
    var year: Int
    var value: Double

    var id: Int { year }
}

struct ReportRow: Codable, Identifiable, Hashable {
    var id: String
    var userId: String
    var filename: String
    var format: String
    var scope: String
    var year: Int
    var sizeBytes: Int
    var createdAt: Int64
}

// MARK: - Chat UI item

struct ChatItem: Identifiable, Hashable {
    enum Role: String { case user, assistant, system }

    var id: String
    var role: Role
    var content: String
    var createdAt: String?
    var pending: Bool = false
    var error: Bool = false
    var runId: String?
}

// MARK: - Upload validation (mirrors attachments.ts)

enum AttachmentRules {
    static let maxUploadBytes = 25 * 1024 * 1024

    /// Must stay in sync with KnowledgeService.SUPPORTED_EXTENSIONS in bank-agent.
    static let allowedExtensions: [String] = [
        "txt", "md", "markdown", "pdf", "doc", "docx", "odt", "rtf", "csv", "html", "htm",
        "json", "xml", "xls", "xlsx", "ppt", "pptx",
    ]

    private static let mimeByExtension: [String: String] = [
        "txt": "text/plain",
        "md": "text/markdown",
        "markdown": "text/markdown",
        "pdf": "application/pdf",
        "csv": "text/csv",
        "html": "text/html",
        "htm": "text/html",
        "json": "application/json",
        "xml": "application/xml",
        "doc": "application/msword",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "odt": "application/vnd.oasis.opendocument.text",
        "rtf": "application/rtf",
        "xls": "application/vnd.ms-excel",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "ppt": "application/vnd.ms-powerpoint",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    ]

    static func extensionOf(_ nameOrURI: String) -> String {
        let clean = nameOrURI.split(separator: "?").first.map(String.init) ?? nameOrURI
        guard let dot = clean.lastIndex(of: ".") else { return "" }
        return String(clean[clean.index(after: dot)...]).lowercased()
    }

    static func guessMimeType(_ name: String) -> String {
        mimeByExtension[extensionOf(name)] ?? "application/octet-stream"
    }

    /// Returns a human-readable problem, or nil when the file is acceptable.
    static func validate(name: String, sizeBytes: Int?) -> String? {
        if name.isEmpty { return "This file has no name." }
        if let sizeBytes, sizeBytes > maxUploadBytes {
            return "File is larger than the \(maxUploadBytes / 1024 / 1024) MB limit."
        }
        let ext = extensionOf(name)
        if !ext.isEmpty && !allowedExtensions.contains(ext) {
            return ".\(ext) files are not supported. Upload a document (pdf, docx, txt, csv, html, …)."
        }
        return nil
    }
}
