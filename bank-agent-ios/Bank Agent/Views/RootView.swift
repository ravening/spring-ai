//
//  RootView.swift
//  Bank Agent
//
//  Navigation shell, deep links, notification popup banner, toast, biometric lock gate
//  and error boundary.
//

import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppContext
    @StateObject private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingConversationId: String?

    var body: some View {
        ZStack(alignment: .top) {
            NavigationStack(path: $router.path) {
                Group {
                    if let fatal = app.fatalError {
                        ErrorBoundaryView(message: fatal)
                    } else if !app.booted {
                        SplashView()
                    } else if app.userId == nil {
                        LoginView(isRoot: true)
                    } else {
                        ConversationsView()
                    }
                }
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                }
            }
            .tint(.brand)
            .environmentObject(router)

            if let popup = app.popup, app.booted, !app.isLocked {
                NotificationBanner(
                    item: popup,
                    onOpen: {
                        let conversationId = popup.conversationId
                        app.dismissPopup(id: popup.id)
                        Task { await app.markRead(popup.id) }
                        if !conversationId.isEmpty { router.openChat(conversationId) }
                    },
                    onDismiss: { app.dismissPopup(id: popup.id) }
                )
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let toast = app.toast {
                VStack {
                    Spacer()
                    ToastView(message: toast)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 28)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .allowsHitTesting(false)
            }

            if app.isLocked {
                LockGateView()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: app.toast)
        .animation(.easeInOut(duration: 0.25), value: app.popup?.id)
        .animation(.easeInOut(duration: 0.2), value: app.isLocked)
        .task {
            app.onOpenConversation = { conversationId in openConversation(conversationId) }
            NotificationManager.shared.onOpenConversation = { conversationId in
                DispatchQueue.main.async { openConversation(conversationId) }
            }
            await app.boot()
            flushPendingConversation()
        }
        .onOpenURL { url in
            if let conversationId = DeepLink.conversationId(from: url) {
                openConversation(conversationId)
            }
        }
        .onChange(of: app.booted) { _, _ in
            flushPendingConversation()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                app.handleBecameActive()
            case .background, .inactive:
                app.lockIfNeeded()
            @unknown default:
                break
            }
        }
        .onChange(of: app.userId) { _, newValue in
            if newValue == nil {
                router.path = []
            } else {
                flushPendingConversation()
            }
        }
    }

    private func openConversation(_ conversationId: String) {
        if app.booted && app.userId != nil {
            router.openChat(conversationId)
        } else {
            pendingConversationId = conversationId
        }
    }

    private func flushPendingConversation() {
        guard let conversationId = pendingConversationId, app.booted, app.userId != nil else { return }
        pendingConversationId = nil
        router.openChat(conversationId)
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .login: LoginView(isRoot: false)
        case .notifications: NotificationsView()
        case .insights: InsightsView()
        case .invest: InvestView()
        case .kids: KidsView()
        case .settings: SettingsView()
        case .debug: DebugView()
        case .accounts: AccountsView()
        case .jobs: JobsView()
        case .reports: ReportsView()
        case .family: FamilyPortfolioView()
        case .chat(let id): ChatView(conversationId: id)
        }
    }
}

final class AppRouter: ObservableObject {
    @Published var path: [Route] = []

    func openChat(_ conversationId: String) {
        if let last = path.last, case .chat(let id) = last, id == conversationId { return }
        if let existing = path.lastIndex(of: .chat(conversationId)) {
            path = Array(path.prefix(through: existing))
            return
        }
        path.append(.chat(conversationId))
    }
}

enum DeepLink {
    /// Supports bankagent://conversations/<id>.
    static func conversationId(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "bankagent" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host?.lowercased() == "conversations", let id = parts.first, !id.isEmpty {
            return id
        }
        if parts.count >= 2, parts[0].lowercased() == "conversations", !parts[1].isEmpty {
            return parts[1]
        }
        return nil
    }
}

// MARK: - Splash

struct SplashView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "building.columns.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.brand)
            Text("Bank Agent")
                .font(.title2.bold())
                .foregroundStyle(Color.primaryText)
            ProgressView()
                .tint(.brand)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appBackground)
    }
}

// MARK: - Toast

struct ToastView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(Color(light: 0x1B2B24, dark: 0x2E3F36), in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .accessibilityAddTraits(.isStaticText)
    }
}

// MARK: - In-app notification banner

struct NotificationBanner: View {
    let item: NotificationDto
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName(item.type))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.brand)
                .frame(width: 26, height: 26)
                .background(Color.brandSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primaryText)
                    .lineLimit(1)
                Text(item.body)
                    .font(.footnote)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.secondaryText)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notification")
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.appSeparator.opacity(0.4), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title). \(item.body)")
        .accessibilityAddTraits(.isButton)
    }

    private func iconName(_ type: String) -> String {
        switch type {
        case "INSIGHT": return "lightbulb.fill"
        case "INVEST": return "chart.line.uptrend.xyaxis"
        case "TRANSFER": return "arrow.left.arrow.right"
        case "REMINDER": return "bell.badge.fill"
        default: return "bell.fill"
        }
    }
}

// MARK: - Biometric lock gate

struct LockGateView: View {
    @EnvironmentObject private var app: AppContext
    @State private var authenticating = false

    var body: some View {
        ZStack {
            Color.appBackground.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color.brand)
                Text("Bank Agent is locked")
                    .font(.title3.bold())
                    .foregroundStyle(Color.primaryText)
                Text("Unlock with \(BiometricAuth.biometryLabel) to view your conversations and accounts.")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button {
                    guard !authenticating else { return }
                    authenticating = true
                    Task {
                        await app.unlock()
                        authenticating = false
                    }
                } label: {
                    if authenticating {
                        ProgressView().tint(.white)
                    } else {
                        Label("Unlock", systemImage: "faceid")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 48)
                .padding(.top, 6)
                .accessibilityLabel("Unlock app")
            }
        }
    }
}

// MARK: - Error boundary

struct ErrorBoundaryView: View {
    @EnvironmentObject private var app: AppContext
    let message: String
    @State private var entries: [CrashEntry] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.warning)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
                Text("Something went wrong")
                    .font(.title3.bold())
                    .foregroundStyle(Color.primaryText)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondaryText)
                Button("Try again") {
                    app.fatalError = nil
                    Task { await app.boot() }
                }
                .buttonStyle(PrimaryButtonStyle())

                if !entries.isEmpty {
                    SectionHeader("Local error log")
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(entry.at) · \(entry.context ?? "app")")
                                .font(.caption)
                                .foregroundStyle(Color.secondaryText)
                            Text(entry.message)
                                .font(.footnote)
                                .foregroundStyle(Color.primaryText)
                        }
                        .card(padding: 10)
                    }
                }
            }
            .padding(18)
        }
        .background(Color.appBackground)
        .onAppear { entries = CrashLog.get() }
    }
}
