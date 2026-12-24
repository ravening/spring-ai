//
//  AppContext.swift
//  Bank Agent
//
//  Global app state (port of state/AppContext.tsx): identity, conversations, settings,
//  connectivity (live backend with demo fallback), notification inbox + poller, toast,
//  app lock and push registration.
//

import Foundation
import SwiftUI
import Combine

enum Route: Hashable {
    case login
    case notifications
    case insights
    case invest
    case kids
    case settings
    case debug
    case accounts
    case jobs
    case reports
    case family
    case chat(String)
}

@MainActor
final class AppContext: ObservableObject {
    @Published var users: [BankUser] = []
    @Published var userId: String?
    @Published var conversations: [ConversationSummary] = []
    @Published var settings: AppSettings = .default
    @Published var booted = false
    @Published var connected = false
    @Published var authEnabled = false
    @Published var toast: String?
    @Published var notifications: [NotificationDto] = []
    @Published var unreadCount: Int = 0 {
        didSet {
            if unreadCount != oldValue {
                NotificationManager.shared.updateBadge(notificationsEnabledForBadge ? unreadCount : 0)
            }
        }
    }
    @Published var popup: NotificationDto?
    @Published var isLocked = false
    @Published var fatalError: String?
    @Published var pushEnabled = false

    let backend: FallbackBackend
    let storage = BankStorage.shared

    var onOpenConversation: ((String) -> Void)?
    var remotePushToken: String?

    private var cursor = 0
    private var surfacedIds = Set<Int>()
    private var pollTask: Task<Void, Never>?
    private var pollerToken: UUID?
    private var conversationPollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var popupTask: Task<Void, Never>?

    private var notificationsEnabledForBadge: Bool {
        settings.notificationsEnabled && userId != nil
    }

    var isDemo: Bool { backend.isDemo }

    var currentUser: BankUser? {
        guard let userId else { return nil }
        return users.first(where: { $0.id == userId })
    }

    init() {
        backend = FallbackBackend(baseUrl: AppSettings.default.apiBaseUrl)
        backend.onConnectionChange = { [weak self] connected in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.connected = connected
                if !connected && self.booted {
                    await self.handleSwitchedToDemo()
                }
            }
        }
        NotificationManager.shared.onDeviceToken = { [weak self] token in
            Task { @MainActor [weak self] in
                self?.remotePushToken = token
                await self?.registerPushIfPossible()
            }
        }
    }

    // MARK: - Boot

    func boot() async {
        settings = storage.getSettings()
        let savedUser = storage.getSelectedUser()

        let live = await backend.reconnect(baseUrl: settings.apiBaseUrl)
        connected = live

        if live {
            await resolveLiveIdentity(savedUser: savedUser)
        } else {
            authEnabled = false
            await loadUsers()
            if let savedUser, users.contains(where: { $0.id == savedUser }) {
                userId = savedUser
            } else if userId != nil && !users.contains(where: { $0.id == userId }) {
                userId = nil
            }
            // The seeded demo inbox is authoritative for demo sessions; drop any cached
            // live cursor/inbox so demo notifications are not hidden behind old ids.
            if let user = userId { storage.clearNotificationCache(user) }
            resetNotificationState()
        }

        if let user = userId {
            if let cached = storage.getConversations(user) { conversations = cached }
            await refreshConversations()
        }

        booted = true
        if settings.biometricLock && userId != nil { isLocked = true }
        if settings.notificationsEnabled { NotificationManager.shared.requestAuthorizationIfNeeded() }
        if let user = userId { startNotificationPolling(for: user) }
        startConversationPolling()
        await refreshPushStatus()
    }

    private func resolveLiveIdentity(savedUser: String?) async {
        do {
            let status = try await backend.authStatus()
            authEnabled = status.enabled
            if status.enabled {
                if TokenStore.shared.token != nil {
                    if let me = try? await backend.authMe() {
                        userId = me.userId
                    } else {
                        userId = nil
                    }
                } else {
                    userId = nil
                }
            } else {
                userId = savedUser
            }
        } catch let error as ApiError where error.status == 401 {
            authEnabled = true
            userId = nil
        } catch {
            authEnabled = false
            userId = savedUser
            CrashLog.log(error, context: "boot")
        }
        await loadUsers()
    }

    private func loadUsers() async {
        do {
            users = try await backend.listUsers()
            connected = !backend.isDemo
        } catch let error as ApiError where error.status == 401 {
            // Token auth is on and no valid token is set yet; the login screen handles it.
        } catch {
            CrashLog.log(error, context: "users")
        }
    }

    private func handleSwitchedToDemo() async {
        authEnabled = false
        await loadUsers()
        if let user = userId, !users.contains(where: { $0.id == user }) {
            userId = users.first?.id ?? savedOrNil
        }
        if userId == nil { userId = storage.getSelectedUser() }
        if let user = userId { storage.setSelectedUser(user) }
        await refreshConversations()
        resetNotificationState()
        if let user = userId {
            storage.clearNotificationCache(user)
            startNotificationPolling(for: user)
        }
        showToast("Backend unreachable — switched to demo data")
    }

    private var savedOrNil: String? { storage.getSelectedUser() }

    func refreshPushStatus() async {
        if let status = try? await backend.pushStatus() {
            pushEnabled = status.enabled
        } else {
            pushEnabled = false
        }
    }

    // MARK: - Conversations

    func refreshConversations() async {
        guard let user = userId else {
            conversations = []
            return
        }
        do {
            let fresh = try await backend.listConversations(userId: user)
            conversations = fresh
            connected = !backend.isDemo
            storage.setConversations(user, fresh)
        } catch let error as ApiError where error.status == 401 {
            // Auth required; nothing to show until signed in.
        } catch {
            CrashLog.log(error, context: "conversations")
            if let cached = storage.getConversations(user) { conversations = cached }
        }
    }

    func createConversation() async throws -> ConversationSummary {
        guard let user = userId else { throw ApiError(message: "Choose a customer first", status: 0) }
        let created = try await backend.createConversation(userId: user)
        await refreshConversations()
        return created
    }

    func deleteConversation(_ id: String) async throws {
        guard let user = userId else { throw ApiError(message: "Choose a customer first", status: 0) }
        try await backend.deleteConversation(id: id, userId: user)
        storage.removeConversation(user, id)
        storage.removeDraft(user, conversationId: id)
        await refreshConversations()
    }

    func startRun(message: String, conversationId: String?) async throws -> StartRunResponse {
        guard let user = userId else { throw ApiError(message: "Choose a customer first", status: 0) }
        let started = try await backend.sendMessage(userId: user, message: message, conversationId: conversationId)
        await refreshConversations()
        return started
    }

    private func startConversationPolling() {
        conversationPollTask?.cancel()
        conversationPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self else { return }
                if self.conversations.contains(where: { $0.isActive }) {
                    await self.refreshConversations()
                }
            }
        }
    }

    // MARK: - Identity

    func selectUser(_ newUserId: String) async {
        userId = newUserId
        conversations = []
        popup = nil
        storage.setSelectedUser(newUserId)
        if let cached = storage.getConversations(newUserId) { conversations = cached }
        resetNotificationState()
        await refreshConversations()
        await registerPushIfPossible()
        NotificationManager.shared.requestAuthorizationIfNeeded()
        startNotificationPolling(for: newUserId)
    }

    func loginWithToken(_ token: String) async throws {
        let value = token.trimmed
        TokenStore.shared.set(value)
        let me: AuthMe
        do {
            me = try await backend.authMe()
        } catch {
            TokenStore.shared.set(nil)
            throw error
        }
        TokenStore.shared.set(value)
        storage.setSelectedUser(me.userId)
        userId = me.userId
        authEnabled = true
        conversations = []
        popup = nil
        resetNotificationState()
        await refreshConversations()
        await registerPushIfPossible()
        startNotificationPolling(for: me.userId)
        showToast("Signed in as \(me.userId)")
    }

    func logout() async {
        if let user = userId {
            try? await backend.unregisterPushToken(userId: user, token: remotePushToken)
            storage.clearNotificationCache(user)
        }
        TokenStore.shared.set(nil)
        stopNotificationPolling()
        userId = nil
        conversations = []
        notificationStateReset()
        isLocked = false
        showToast("Signed out")
    }

    // MARK: - Settings

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        let previous = settings
        var next = settings
        mutate(&next)
        next.apiBaseUrl = AppConfig.normalizeBaseUrl(next.apiBaseUrl)
        settings = next
        storage.setSettings(next)

        if next.apiBaseUrl != previous.apiBaseUrl {
            Task { await self.reconnectBackend() }
        }
        if next.notificationsEnabled != previous.notificationsEnabled {
            Task { await self.handleNotificationsToggle(enabled: next.notificationsEnabled) }
        }
        if next.biometricLock != previous.biometricLock {
            if next.biometricLock {
                Task { await self.enableBiometricLock() }
            } else {
                isLocked = false
            }
        }
    }

    private func reconnectBackend() async {
        let live = await backend.reconnect(baseUrl: settings.apiBaseUrl)
        connected = live
        if live {
            await loadUsers()
            do {
                let status = try await backend.authStatus()
                authEnabled = status.enabled
            } catch {
                authEnabled = false
            }
            if authEnabled {
                if TokenStore.shared.token != nil, let me = try? await backend.authMe() {
                    userId = me.userId
                } else {
                    userId = nil
                }
            } else if userId == nil {
                userId = storage.getSelectedUser()
            }
        } else {
            authEnabled = false
            await loadUsers()
            if let user = userId, !users.contains(where: { $0.id == user }) {
                userId = users.first?.id ?? storage.getSelectedUser()
            }
        }
        await refreshConversations()
        if let user = userId {
            resetNotificationState()
            startNotificationPolling(for: user)
        }
        showToast(live ? "Connected to backend" : "Backend unreachable — using demo data")
    }

    private func handleNotificationsToggle(enabled: Bool) async {
        guard let user = userId else {
            if !enabled { NotificationManager.shared.clearBadge() }
            return
        }
        if enabled {
            NotificationManager.shared.requestAuthorizationIfNeeded()
            await syncCursorToLatest(user: user)
            await registerPushIfPossible()
            startNotificationPolling(for: user)
        } else {
            stopNotificationPolling()
            try? await backend.unregisterPushToken(userId: user, token: remotePushToken)
            storage.clearNotificationCache(user)
            notificationStateReset()
            NotificationManager.shared.clearBadge()
        }
    }

    private func enableBiometricLock() async {
        guard BiometricAuth.isAvailable else {
            showToast("Set a device passcode to use the app lock")
            return
        }
        let ok = await BiometricAuth.authenticate(reason: "Enable the app lock")
        if !ok {
            var next = settings
            next.biometricLock = false
            settings = next
            storage.setSettings(next)
            showToast("App lock not enabled")
        } else {
            showToast("\(BiometricAuth.biometryLabel) app lock enabled")
        }
    }

    // MARK: - App lock

    func lockIfNeeded() {
        if settings.biometricLock && booted && userId != nil && !isLocked {
            isLocked = true
        }
    }

    func unlock() async {
        guard BiometricAuth.isAvailable else {
            isLocked = false
            return
        }
        let ok = await BiometricAuth.authenticate(reason: "Unlock Bank Agent")
        if ok {
            isLocked = false
        } else {
            showToast("Could not unlock — try again")
        }
    }

    // MARK: - Notification inbox + polling

    private func notificationStateReset() {
        notifications = []
        unreadCount = 0
        popup = nil
        cursor = 0
        surfacedIds = []
    }

    private func resetNotificationState() {
        stopNotificationPolling()
        notificationStateReset()
    }

    private func stopNotificationPolling() {
        pollTask?.cancel()
        pollTask = nil
        pollerToken = nil
    }

    func startNotificationPolling(for user: String) {
        stopNotificationPolling()
        guard settings.notificationsEnabled else {
            NotificationManager.shared.clearBadge()
            return
        }

        let cached = storage.getNotifications(user)
        notifications = cached
        unreadCount = cached.filter { !$0.read }.count
        cursor = max(cursor, storage.getNotificationCursor(user))
        surfacedIds = Set(storage.getSurfacedIds(user))
        if cursor == 0 && !cached.isEmpty {
            cursor = cached.map(\.id).max() ?? 0
        }

        let token = UUID()
        pollerToken = token
        pollTask = Task { [weak self] in
            var backoff = NotificationSync.pollIntervalMs
            while !Task.isCancelled {
                guard let self, self.pollerToken == token else { return }
                let ok = await self.pollNotificationsOnce(userId: user, token: token)
                backoff = ok ? NotificationSync.pollIntervalMs : NotificationSync.nextBackoff(backoff)
                try? await Task.sleep(nanoseconds: backoff * 1_000_000)
            }
        }
    }

    private func pollNotificationsOnce(userId user: String, token: UUID) async -> Bool {
        guard pollerToken == token else { return true }
        let previousCursor = cursor
        do {
            let page = try await backend.listNotifications(userId: user, sinceId: previousCursor, limit: 100, unreadOnly: false)
            guard pollerToken == token else { return true }
            let merged = NotificationSync.merge(notifications, page.items)
            notifications = merged
            unreadCount = page.unreadCount
            storage.setNotifications(user, merged)

            let candidate = NotificationSync.popupCandidate(page.items, previousCursor: previousCursor, surfacedIds: surfacedIds)
            let freshIds = page.items.filter { $0.id > previousCursor }.map(\.id)
            if !freshIds.isEmpty {
                surfacedIds.formUnion(freshIds)
                storage.setSurfacedIds(user, Array(surfacedIds))
            }
            if let candidate {
                showPopup(candidate)
            }
            let next = NotificationSync.nextCursor(previousCursor, page.items)
            if next != cursor {
                cursor = next
                storage.setNotificationCursor(user, next)
            }
            return true
        } catch {
            if let apiError = error as? ApiError, apiError.status != 0 && apiError.status != 401 {
                CrashLog.log(apiError, context: "notifications poll")
            }
            return false
        }
    }

    private func showPopup(_ item: NotificationDto) {
        popup = item
        popupTask?.cancel()
        popupTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            if self?.popup?.id == item.id { self?.popup = nil }
        }
    }

    func refreshNotifications() async {
        guard let user = userId, settings.notificationsEnabled else { return }
        let previousCursor = cursor
        do {
            let page = try await backend.listNotifications(userId: user, sinceId: previousCursor, limit: 100, unreadOnly: false)
            let merged = NotificationSync.merge(notifications, page.items)
            notifications = merged
            unreadCount = page.unreadCount
            storage.setNotifications(user, merged)
            let next = NotificationSync.nextCursor(previousCursor, page.items)
            if next != cursor {
                cursor = next
                storage.setNotificationCursor(user, next)
            }
        } catch {
            CrashLog.log(error, context: "notifications refresh")
        }
    }

    func markRead(_ id: Int) async {
        guard let user = userId else { return }
        let wasUnread = notifications.contains(where: { $0.id == id && !$0.read })
        let updated = NotificationSync.applyRead(notifications, id: id)
        notifications = updated
        if wasUnread { unreadCount = max(0, unreadCount - 1) }
        surfacedIds.insert(id)
        storage.setSurfacedIds(user, Array(surfacedIds))
        storage.setNotifications(user, updated)
        try? await backend.markNotificationRead(id: id, userId: user)
    }

    func markAllRead() async {
        guard let user = userId else { return }
        let updated = NotificationSync.applyReadAll(notifications)
        notifications = updated
        unreadCount = 0
        storage.setNotifications(user, updated)
        try? await backend.markAllNotificationsRead(userId: user)
    }

    func markNotificationSurfaced(_ id: Int) async {
        guard let user = userId else { return }
        surfacedIds.insert(id)
        storage.setSurfacedIds(user, Array(surfacedIds))
        if popup?.id == id { popup = nil }
    }

    func dismissPopup(id: Int? = nil) {
        if let id, let user = userId {
            surfacedIds.insert(id)
            storage.setSurfacedIds(user, Array(surfacedIds))
        }
        popupTask?.cancel()
        popup = nil
    }

    private func syncCursorToLatest(user: String) async {
        do {
            let page = try await backend.listNotifications(userId: user, sinceId: 0, limit: 100, unreadOnly: false)
            let latest = NotificationSync.nextCursor(0, page.items)
            cursor = latest
            storage.setNotificationCursor(user, latest)
            let merged = NotificationSync.merge(notifications, page.items)
            notifications = merged
            unreadCount = page.unreadCount
            storage.setNotifications(user, merged)
        } catch {
            CrashLog.log(error, context: "notifications sync")
        }
    }

    func handleBecameActive() {
        guard let user = userId, settings.notificationsEnabled else { return }
        if pollTask == nil { startNotificationPolling(for: user) }
        Task { await self.refreshNotifications() }
        NotificationManager.shared.updateBadge(unreadCount)
    }

    // MARK: - Push (best effort)

    func registerPushIfPossible() async {
        guard let user = userId, settings.notificationsEnabled else { return }
        guard !backend.isDemo, let token = remotePushToken else { return }
        try? await backend.registerPushToken(token: token, userId: user, platform: "ios")
    }

    // MARK: - Data

    func clearOfflineCache() {
        storage.clearOfflineCache()
        conversations = []
        notificationStateReset()
        if let user = userId {
            startNotificationPolling(for: user)
            Task { await self.refreshConversations() }
        }
        showToast("Local cache cleared")
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            if self?.toast == message { self?.toast = nil }
        }
    }

    func reportFatal(_ message: String) {
        CrashLog.log(message, context: "fatal")
        fatalError = message
    }
}
