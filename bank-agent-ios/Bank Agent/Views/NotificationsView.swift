//
//  NotificationsView.swift
//  Bank Agent
//
//  Notification inbox: newest first, unread styling, detail lines, mark all read and
//  navigation to the originating conversation.
//

import SwiftUI

private struct NotificationFilter: Identifiable {
    let id: String
    let label: String
    let type: String?
}

private let notificationFilters: [NotificationFilter] = [
    NotificationFilter(id: "all", label: "All", type: nil),
    NotificationFilter(id: "insight", label: "Insights", type: "INSIGHT"),
    NotificationFilter(id: "invest", label: "Investments", type: "INVEST"),
    NotificationFilter(id: "transfer", label: "Transfers", type: "TRANSFER"),
    NotificationFilter(id: "reminder", label: "Reminders", type: "REMINDER"),
]

@MainActor
struct NotificationsView: View {
    @EnvironmentObject private var app: AppContext
    @EnvironmentObject private var router: AppRouter
    @State private var selectedFilterId = "all"

    private var selectedFilter: NotificationFilter? {
        notificationFilters.first(where: { $0.id == selectedFilterId })
    }

    private var filterLabel: String {
        selectedFilter?.label ?? "All"
    }

    private var items: [NotificationDto] {
        let sorted = app.notifications.sorted { $0.id > $1.id }
        guard let type = selectedFilter?.type else { return sorted }
        return sorted.filter { $0.type.uppercased() == type }
    }

    var body: some View {
        Group {
            if !app.settings.notificationsEnabled {
                EmptyStateView(
                    icon: "bell.slash",
                    title: "Notifications are turned off",
                    message: "Enable them in Settings to receive updates here."
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.appBackground)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        filterRow
                        header
                        if items.isEmpty {
                            if selectedFilterId == "all" {
                                EmptyStateView(
                                    icon: "bell",
                                    title: "No notifications yet",
                                    message: "Transfer money or schedule a job to see updates here."
                                )
                                .padding(.top, 36)
                            } else {
                                EmptyStateView(
                                    icon: "line.3.horizontal.decrease.circle",
                                    title: "No \(filterLabel) yet",
                                    message: "New \(filterLabel.lowercased()) notifications will appear here."
                                )
                                .padding(.top, 36)
                            }
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(items) { item in
                                    row(item)
                                }
                            }
                            .padding(14)
                        }
                    }
                }
                .background(Color.appBackground)
                .refreshable { await app.refreshNotifications() }
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.refreshNotifications() }
        .onChange(of: app.userId) { _, _ in
            selectedFilterId = "all"
        }
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(notificationFilters) { option in
                    Chip(label: option.label, selected: selectedFilterId == option.id) {
                        selectedFilterId = option.id
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .background(Color.cardBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var header: some View {
        HStack {
            Text(app.unreadCount > 0 ? "\(app.unreadCount) unread" : "All caught up")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.primaryText)
            Spacer()
            if app.unreadCount > 0 {
                Button("Mark all read") {
                    Task { await app.markAllRead() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brand)
                .accessibilityLabel("Mark all read")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.cardBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func row(_ item: NotificationDto) -> some View {
        Button {
            open(item)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if !item.read {
                        Circle()
                            .fill(Color.brand)
                            .frame(width: 8, height: 8)
                    }
                    Image(systemName: iconName(item.type))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(item.read ? Color.secondaryText : Color.brand)
                    Text(item.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(item.read ? Color.secondaryText : Color.primaryText)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text(Format.epochLabel(item.createdAt))
                        .font(.caption2)
                        .foregroundStyle(Color.secondaryText)
                }
                Text(item.body)
                    .font(.footnote)
                    .foregroundStyle(item.read ? Color.secondaryText : Color.primaryText)
                    .multilineTextAlignment(.leading)
                if let detail = detailLines(item.detail) {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Color.brand)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                item.read ? Color.cardBackground : Color.brandSoft.opacity(0.65),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.appSeparator.opacity(0.3), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.read ? "" : "Unread. ")\(item.title). \(item.body)")
    }

    private func open(_ item: NotificationDto) {
        Task { await app.markRead(item.id) }
        if !item.conversationId.isEmpty {
            router.openChat(item.conversationId)
        }
    }

    private func iconName(_ type: String) -> String {
        switch type {
        case "INSIGHT": return "lightbulb.fill"
        case "INVEST": return "chart.line.uptrend.xyaxis"
        case "TRANSFER": return "arrow.left.arrow.right"
        case "REMINDER": return "alarm.fill"
        default: return "bell.fill"
        }
    }

    /// Best-effort parse of the rich detail JSON; the authoritative copy stays on the server.
    private func detailLines(_ detail: String?) -> String? {
        guard let detail, let data = detail.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var parts: [String] = []
        if let amount = value["amount"] as? String, let currency = value["currency"] as? String {
            parts.append("\(amount) \(currency)")
        }
        if let from = value["from"] as? String { parts.append("from \(from)") }
        if let old = value["oldBalance"] as? String, let new = value["newBalance"] as? String {
            parts.append("\(old) → \(new)")
        }
        if let txnId = value["txnId"] as? String { parts.append(txnId) }
        if let text = value["text"] as? String { parts.append(String(text.prefix(120))) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
