//
//  Storage.swift
//  Bank Agent
//
//  Offline cache, preferences, bearer token keychain storage and local error log.
//

import Foundation
import Security

// MARK: - Settings

struct AppSettings: Codable, Equatable {
    var autoSpeak: Bool = false
    var preferredVoiceMode: String = "auto" // auto | on-device | server
    var streamingEnabled: Bool = true
    var biometricLock: Bool = false
    var notificationsEnabled: Bool = true
    /// Locally cached proactive-notification mute map (category -> muted); synced to the backend.
    var proactiveMuted: [String: Bool] = [:]
    var apiBaseUrl: String = AppConfig.defaultAPIBaseURL

    static let `default` = AppSettings()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoSpeak = (try? c.decodeIfPresent(Bool.self, forKey: .autoSpeak)) ?? false
        preferredVoiceMode = (try? c.decodeIfPresent(String.self, forKey: .preferredVoiceMode)) ?? "auto"
        streamingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .streamingEnabled)) ?? true
        biometricLock = (try? c.decodeIfPresent(Bool.self, forKey: .biometricLock)) ?? false
        notificationsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)) ?? true
        proactiveMuted = (try? c.decodeIfPresent([String: Bool].self, forKey: .proactiveMuted)) ?? [:]
        apiBaseUrl = (try? c.decodeIfPresent(String.self, forKey: .apiBaseUrl)) ?? AppConfig.defaultAPIBaseURL
        if apiBaseUrl.trimmed.isEmpty { apiBaseUrl = AppConfig.defaultAPIBaseURL }
    }
}

// MARK: - Local crash/error log (mirrors crashlog.ts)

struct CrashEntry: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var at: String
    var message: String
    var context: String?
}

enum CrashLog {
    private static let key = "bank:crashlog"
    private static let maxEntries = 50

    static func log(_ error: Error, context: String? = nil) {
        log(error.localizedDescription, context: context)
    }

    static func log(_ message: String, context: String? = nil) {
        let entry = CrashEntry(at: ISO8601DateFormatter().string(from: Date()), message: message, context: context)
        var entries = get()
        entries.insert(entry, at: 0)
        if entries.count > maxEntries { entries = Array(entries.prefix(maxEntries)) }
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func get() -> [CrashEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let entries = try? JSONDecoder().decode([CrashEntry].self, from: data) else { return [] }
        return entries
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - Saved transfer payees (local, per customer)

struct TransferPayee: Codable, Identifiable, Hashable {
    var id: String
    var recipientName: String
    var toUserId: String
    var toAccountId: String
    var accountName: String
    var note: String

    var label: String {
        let recipient = recipientName.trimmed.isEmpty ? toUserId : recipientName.trimmed
        let account = accountName.trimmed.isEmpty ? toAccountId : accountName.trimmed
        let base = "\(recipient) · \(account)"
        let trimmedNote = note.trimmed
        return trimmedNote.isEmpty ? base : "\(base) · \(trimmedNote)"
    }
}

// MARK: - Offline cache + preferences (UserDefaults-backed)

final class BankStorage {
    static let shared = BankStorage()
    private let defaults = UserDefaults.standard

    private static let selectedUserKey = "bank:selectedUser"
    private static let settingsKey = "bank:settings"
    private static let prefix = "bank:"

    private func conversationsKey(_ userId: String) -> String { "bank:conversations:\(userId)" }
    private func detailKey(_ userId: String, _ id: String) -> String { "bank:conversation:\(userId):\(id)" }
    private func cursorKey(_ userId: String) -> String { "bank:notification-cursor:\(userId)" }
    private func payeesKey(_ userId: String) -> String { "bank:payees:\(userId)" }
    private func pinnedKey(_ userId: String) -> String { "bank:pinned:\(userId)" }
    private func draftsKey(_ userId: String) -> String { "bank:drafts:\(userId)" }
    private func notificationsKey(_ userId: String) -> String { "bank:notifications:\(userId)" }
    private func surfacedKey(_ userId: String) -> String { "bank:notification-surfaced:\(userId)" }

    private func readJson<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do { return try JSONDecoder().decode(type, from: data) } catch {
            defaults.removeObject(forKey: key)
            return nil
        }
    }

    private func writeJson<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    func getSelectedUser() -> String? { defaults.string(forKey: Self.selectedUserKey) }

    func setSelectedUser(_ userId: String) { defaults.set(userId, forKey: Self.selectedUserKey) }

    func getSettings() -> AppSettings {
        readJson(AppSettings.self, key: Self.settingsKey) ?? .default
    }

    func setSettings(_ settings: AppSettings) {
        writeJson(settings, key: Self.settingsKey)
    }

    func getConversations(_ userId: String) -> [ConversationSummary]? {
        readJson([ConversationSummary].self, key: conversationsKey(userId))
    }

    func setConversations(_ userId: String, _ conversations: [ConversationSummary]) {
        writeJson(conversations, key: conversationsKey(userId))
    }

    func getConversation(_ userId: String, _ id: String) -> ConversationDetail? {
        readJson(ConversationDetail.self, key: detailKey(userId, id))
    }

    func setConversation(_ userId: String, _ detail: ConversationDetail) {
        writeJson(detail, key: detailKey(userId, detail.id))
    }

    func removeConversation(_ userId: String, _ id: String) {
        defaults.removeObject(forKey: detailKey(userId, id))
    }

    /// Finds a cached conversation by id under any customer. Used when offline
    /// after the active customer changed (for example on demo fallback).
    func findCachedConversation(_ id: String) -> ConversationDetail? {
        let prefix = "bank:conversation:"
        let suffix = ":\(id)"
        var empty: ConversationDetail?
        for key in defaults.dictionaryRepresentation().keys
            where key.hasPrefix(prefix) && key.hasSuffix(suffix) {
            guard let detail = readJson(ConversationDetail.self, key: key), detail.id == id else { continue }
            if !detail.messages.isEmpty { return detail }
            if empty == nil { empty = detail }
        }
        return empty
    }

    // MARK: Saved payees (local, per customer)

    func getPayees(_ userId: String) -> [TransferPayee] {
        readJson([TransferPayee].self, key: payeesKey(userId)) ?? []
    }

    func setPayees(_ userId: String, _ payees: [TransferPayee]) {
        writeJson(payees, key: payeesKey(userId))
    }

    // MARK: Pinned conversations (local, per customer)

    func getPinnedConversationIds(_ userId: String) -> [String] {
        readJson([String].self, key: pinnedKey(userId)) ?? []
    }

    func setPinnedConversationIds(_ userId: String, _ ids: [String]) {
        writeJson(Array(Set(ids)).sorted(), key: pinnedKey(userId))
    }

    // MARK: Unsent chat drafts (local, per customer + conversation)

    func getDraft(_ userId: String, conversationId: String) -> String {
        let drafts = readJson([String: String].self, key: draftsKey(userId)) ?? [:]
        return drafts[conversationId] ?? ""
    }

    func setDraft(_ userId: String, conversationId: String, text: String) {
        var drafts = readJson([String: String].self, key: draftsKey(userId)) ?? [:]
        if text.isEmpty {
            drafts.removeValue(forKey: conversationId)
        } else {
            drafts[conversationId] = text
        }
        writeJson(drafts, key: draftsKey(userId))
    }

    func removeDraft(_ userId: String, conversationId: String) {
        var drafts = readJson([String: String].self, key: draftsKey(userId)) ?? [:]
        guard drafts.removeValue(forKey: conversationId) != nil else { return }
        writeJson(drafts, key: draftsKey(userId))
    }

    // MARK: Notification inbox cache + polling cursor (per user)

    func getNotificationCursor(_ userId: String) -> Int {
        let value = defaults.integer(forKey: cursorKey(userId))
        return value > 0 ? value : 0
    }

    func setNotificationCursor(_ userId: String, _ cursor: Int) {
        defaults.set(cursor, forKey: cursorKey(userId))
    }

    func getNotifications(_ userId: String) -> [NotificationDto] {
        readJson([NotificationDto].self, key: notificationsKey(userId)) ?? []
    }

    func setNotifications(_ userId: String, _ notifications: [NotificationDto]) {
        writeJson(notifications, key: notificationsKey(userId))
    }

    /// Ids already shown via push or the in-app popup; the poller must not re-pop them.
    func getSurfacedIds(_ userId: String) -> [Int] {
        readJson([Int].self, key: surfacedKey(userId)) ?? []
    }

    func setSurfacedIds(_ userId: String, _ ids: [Int]) {
        writeJson(Array(Set(ids)).sorted(), key: surfacedKey(userId))
    }

    func clearNotificationCache(_ userId: String) {
        defaults.removeObject(forKey: cursorKey(userId))
        defaults.removeObject(forKey: notificationsKey(userId))
        defaults.removeObject(forKey: surfacedKey(userId))
    }

    /// Clears cached conversations, details and notification inboxes but keeps settings,
    /// the selected customer, saved payees, pinned conversations, unsent drafts and the
    /// keychain token.
    func clearOfflineCache() {
        let keys = defaults.dictionaryRepresentation().keys.filter {
            $0.hasPrefix(Self.prefix)
                && $0 != Self.settingsKey
                && $0 != Self.selectedUserKey
                && $0 != "bank:crashlog"
                && !$0.hasPrefix("bank:payees:")
                && !$0.hasPrefix("bank:pinned:")
                && !$0.hasPrefix("bank:drafts:")
        }
        for key in keys { defaults.removeObject(forKey: key) }
    }
}

// MARK: - Keychain bearer token (mirrors auth.ts)

final class TokenStore {
    static let shared = TokenStore()

    private let service = "bank:bearerToken"
    private let account = "bearerToken"
    private var cached: String??
    private var inMemory: String?

    private init() {}

    var token: String? {
        if let inMemory { return inMemory }
        if let cached { return cached }
        let loaded = readKeychain()
        cached = loaded
        return loaded
    }

    func set(_ token: String?) {
        let trimmed = token?.trimmed
        inMemory = (trimmed?.isEmpty ?? true) ? nil : trimmed
        cached = inMemory
        if let value = inMemory {
            writeKeychain(value)
        } else {
            clearKeychain()
        }
    }

    private func readKeychain() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeKeychain(_ value: String) {
        clearKeychain()
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
        ]
        _ = SecItemAdd(query as CFDictionary, nil)
    }

    private func clearKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        _ = SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Notification sync helpers (mirrors notificationSync.ts)

enum NotificationSync {
    static let pollIntervalMs: UInt64 = 10_000
    static let maxBackoffMs: UInt64 = 60_000

    static func merge(_ cache: [NotificationDto], _ incoming: [NotificationDto]) -> [NotificationDto] {
        var byId: [Int: NotificationDto] = [:]
        for item in cache { byId[item.id] = item }
        for item in incoming { byId[item.id] = item }
        return byId.values.sorted { $0.id < $1.id }
    }

    static func nextCursor(_ cursor: Int, _ items: [NotificationDto]) -> Int {
        var next = cursor
        for item in items where item.id > next { next = item.id }
        return next
    }

    static func popupCandidate(_ items: [NotificationDto], previousCursor: Int, surfacedIds: Set<Int>) -> NotificationDto? {
        items.first { $0.id > previousCursor && !surfacedIds.contains($0.id) }
    }

    static func applyRead(_ items: [NotificationDto], id: Int) -> [NotificationDto] {
        items.map { item in
            var copy = item
            if copy.id == id { copy.read = true }
            return copy
        }
    }

    static func applyReadAll(_ items: [NotificationDto]) -> [NotificationDto] {
        items.map { item in
            var copy = item
            copy.read = true
            return copy
        }
    }

    static func nextBackoff(_ currentMs: UInt64) -> UInt64 {
        min(currentMs * 2, maxBackoffMs)
    }
}
