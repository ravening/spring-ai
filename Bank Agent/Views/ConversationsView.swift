//
//  ConversationsView.swift
//  Bank Agent
//
//  Conversations root: customer chip, notification bell, quick destinations and the
//  list of conversations with active-run badges and delete confirmation.
//

import SwiftUI

struct ConversationsView: View {
    @EnvironmentObject private var app: AppContext
    @EnvironmentObject private var router: AppRouter
    @State private var deleting: ConversationSummary?
    @State private var creating = false
    @State private var searchQuery = ""
    @State private var pinnedIds = Set<String>()

    private var trimmedQuery: String { searchQuery.trimmed }

    private var orderedConversations: [ConversationSummary] {
        let pinned = app.conversations.filter { pinnedIds.contains($0.id) }
        let unpinned = app.conversations.filter { !pinnedIds.contains($0.id) }
        return pinned + unpinned
    }

    private var filteredConversations: [ConversationSummary] {
        let base = orderedConversations
        let query = trimmedQuery
        guard !query.isEmpty else { return base }
        return base.filter { conversation in
            if conversation.title.localizedStandardContains(query) { return true }
            let owner = app.userId ?? conversation.userId
            guard let detail = app.storage.getConversation(owner, conversation.id) else { return false }
            return detail.messages.contains { $0.content.localizedStandardContains(query) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                searchField
                if !app.connected { offlineBanner }
                quickLinks
                newConversationButton

                if !trimmedQuery.isEmpty && filteredConversations.isEmpty {
                    VStack(spacing: 12) {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "No matches",
                            message: "No conversations match “\(trimmedQuery)” in titles or cached messages."
                        )
                        Button("Clear search") {
                            searchQuery = ""
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityLabel("Clear search")
                    }
                    .padding(.top, 18)
                } else if app.conversations.isEmpty {
                    EmptyStateView(
                        icon: "bubble.left.and.bubble.right",
                        title: "No conversations yet",
                        message: "Tap “New conversation” to ask about balances, spending, transfers or investments."
                    )
                    .padding(.top, 18)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(filteredConversations) { conversation in
                            conversationRow(conversation)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 30)
        }
        .background(Color.appBackground)
        .refreshable { await app.refreshConversations() }
        .navigationTitle("Conversations")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { loadPins() }
        .onChange(of: app.userId) { _, _ in
            searchQuery = ""
            loadPins()
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { customerChip }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    router.path.append(.notifications)
                } label: {
                    bellIcon
                }
                .accessibilityLabel(bellAccessibility)
                moreMenu
            }
        }
        .confirmationDialog(
            "Delete conversation?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { conversation in
            Button("Delete", role: .destructive) {
                deleting = nil
                Task {
                    do {
                        try await app.deleteConversation(conversation.id)
                        if pinnedIds.contains(conversation.id) {
                            pinnedIds.remove(conversation.id)
                            if let user = app.userId {
                                app.storage.setPinnedConversationIds(user, Array(pinnedIds))
                            }
                        }
                        app.showToast("Conversation deleted")
                    } catch {
                        app.showToast(error.localizedDescription)
                    }
                }
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { _ in
            Text("This removes the chat and its uploaded documents from the server.")
        }
    }

    // MARK: Toolbar

    private var customerChip: some View {
        Button {
            router.path.append(.login)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "person.crop.circle")
                Text(app.currentUser?.displayName ?? app.userId ?? "No customer")
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brand)
        }
        .accessibilityLabel("Switch customer. Current: \(app.currentUser?.displayName ?? app.userId ?? "none")")
    }

    private var bellAccessibility: String {
        app.unreadCount > 0 ? "Notifications, \(app.unreadCount) unread" : "Notifications"
    }

    private var bellIcon: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "bell")
                .font(.body.weight(.medium))
            if app.unreadCount > 0 {
                Text(app.unreadCount > 99 ? "99+" : "\(app.unreadCount)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(Color.danger, in: Capsule())
                    .offset(x: 10, y: -8)
            }
        }
        .padding(.horizontal, 2)
    }

    private var moreMenu: some View {
        Menu {
            if app.settings.notificationsEnabled {
                Button { router.path.append(.notifications) } label: { Label("Notifications", systemImage: "bell") }
            }
            Button { router.path.append(.insights) } label: { Label("Insights", systemImage: "lightbulb") }
            Button { router.path.append(.invest) } label: { Label("Invest", systemImage: "chart.line.uptrend.xyaxis") }
            Button { router.path.append(.kids) } label: { Label("Kids", systemImage: "figure.and.child.holdinghands") }
            Divider()
            Button { router.path.append(.accounts) } label: { Label("Accounts & Transfers", systemImage: "arrow.left.arrow.right") }
            Button { router.path.append(.jobs) } label: { Label("Scheduled Tasks", systemImage: "clock.arrow.circlepath") }
            Button { router.path.append(.reports) } label: { Label("Tax Reports", systemImage: "doc.text") }
            Button { router.path.append(.family) } label: { Label("Family Portfolio", systemImage: "person.3") }
            Divider()
            Button { router.path.append(.debug) } label: { Label("Connection & Tools", systemImage: "wrench.and.screwdriver") }
            Button { router.path.append(.settings) } label: { Label("Settings", systemImage: "gearshape") }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body.weight(.medium))
        }
        .accessibilityLabel("More")
    }

    // MARK: Content

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.secondaryText)
            TextField("Search conversations", text: $searchQuery)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityLabel("Search conversations")
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.appSeparator.opacity(0.45), lineWidth: 0.5)
        )
    }

    private var offlineBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
            Text(app.isDemo ? "Offline – showing cached demo data" : "Offline – showing cached conversations")
                .font(.footnote.weight(.medium))
            Spacer()
            if app.isDemo {
                Text("DEMO")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.warning)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.warning.opacity(0.15), in: Capsule())
            }
        }
        .foregroundStyle(Color.warning)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(Color.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var quickLinks: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                quickLink("Insights", icon: "lightbulb", route: .insights)
                quickLink("Invest", icon: "chart.line.uptrend.xyaxis", route: .invest)
                quickLink("Kids", icon: "figure.and.child.holdinghands", route: .kids)
                quickLink("Accounts", icon: "arrow.left.arrow.right", route: .accounts)
                quickLink("Tasks", icon: "clock.arrow.circlepath", route: .jobs)
                quickLink("Reports", icon: "doc.text", route: .reports)
                quickLink("Family", icon: "person.3", route: .family)
                quickLink("Tools", icon: "wrench.and.screwdriver", route: .debug)
                quickLink("Settings", icon: "gearshape", route: .settings)
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    private func quickLink(_ title: String, icon: String, route: Route) -> some View {
        Button {
            router.path.append(route)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.brand)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.cardBackground, in: Capsule())
            .overlay(Capsule().stroke(Color.appSeparator.opacity(0.4), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var newConversationButton: some View {
        Button {
            guard !creating else { return }
            creating = true
            Task {
                do {
                    let created = try await app.createConversation()
                    creating = false
                    router.path.append(.chat(created.id))
                } catch {
                    creating = false
                    app.showToast(error.localizedDescription)
                }
            }
        } label: {
            HStack(spacing: 8) {
                if creating {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "plus")
                    Text("New conversation")
                }
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(creating)
        .accessibilityLabel("New conversation")
    }

    private func loadPins() {
        guard let user = app.userId else {
            pinnedIds = []
            return
        }
        pinnedIds = Set(app.storage.getPinnedConversationIds(user))
    }

    private func togglePin(_ conversation: ConversationSummary) {
        guard let user = app.userId else { return }
        if pinnedIds.contains(conversation.id) {
            pinnedIds.remove(conversation.id)
        } else {
            pinnedIds.insert(conversation.id)
        }
        app.storage.setPinnedConversationIds(user, Array(pinnedIds))
    }

    private func conversationRow(_ conversation: ConversationSummary) -> some View {
        let isPinned = pinnedIds.contains(conversation.id)
        return HStack(alignment: .center, spacing: 8) {
            Button {
                router.openChat(conversation.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.brand)
                                .accessibilityHidden(true)
                        }
                        Text(Format.truncate(conversation.title.isEmpty ? "Untitled conversation" : conversation.title, max: 60))
                            .font(.headline)
                            .foregroundStyle(Color.primaryText)
                            .lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Text("\(conversation.messageCount ?? 0) messages")
                        let dateLabel = Format.dateLabel(fromISO: conversation.updatedAt)
                        if !dateLabel.isEmpty {
                            Text("·")
                            Text(dateLabel)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
                    if conversation.isActive {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("working…")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.warning)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(isPinned ? "Pinned. " : "")\(conversation.title). \(conversation.messageCount ?? 0) messages\(conversation.isActive ? ", working" : "")")

            Button {
                togglePin(conversation)
            } label: {
                Image(systemName: isPinned ? "pin.slash" : "pin")
                    .font(.subheadline)
                    .foregroundStyle(isPinned ? Color.brand : Color.secondaryText)
                    .padding(8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPinned ? "Unpin \(conversation.title)" : "Pin \(conversation.title)")

            Button(role: .destructive) {
                deleting = conversation
            } label: {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(Color.danger)
                    .padding(8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete \(conversation.title)")
        }
        .card(padding: 13)
    }
}
