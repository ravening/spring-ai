//
//  Utilities.swift
//  Bank Agent
//
//  Formatting and URL helpers shared across the app.
//

import SwiftUI

// MARK: - Config (mirrors config.ts)

enum AppConfig {
    static let defaultAPIBaseURL = "http://localhost:8095"

    static func normalizeBaseUrl(_ input: String?) -> String {
        guard let input else { return defaultAPIBaseURL }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var value = trimmed
        while value.hasSuffix("/") { value.removeLast() }
        return value.isEmpty ? defaultAPIBaseURL : value
    }

    static func isLoopbackUrl(_ urlString: String) -> Bool {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    static func isHttps(_ urlString: String) -> Bool {
        urlString.lowercased().hasPrefix("https://")
    }

    static func buildUrl(_ baseUrl: String, path: String, params: [(String, String?)] = []) -> URL? {
        let base = normalizeBaseUrl(baseUrl)
        let joined = base + (path.hasPrefix("/") ? path : "/" + path)
        guard var components = URLComponents(string: joined) else { return nil }
        let items = params.compactMap { key, value -> URLQueryItem? in
            guard let value, !value.isEmpty else { return nil }
            return URLQueryItem(name: key, value: value)
        }
        if !items.isEmpty { components.queryItems = items }
        return components.url
    }

    /// JSON-escaped string for embedding strings inside the jobs payload.
    static func jsonString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { return "{}" }
        return string
    }
}

// MARK: - Formatting

enum Format {
    static let epochFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static let epochTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm"
        return f
    }()

    static let isoWithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseISODate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        if let date = isoWithFraction.date(from: value) { return date }
        if let date = isoPlain.date(from: value) { return date }
        // Some servers serialize instants without a timezone offset.
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        if let date = f.date(from: value) { return date }
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: value)
    }

    static func dateLabel(fromISO value: String?) -> String {
        guard let date = parseISODate(value) else { return "" }
        return epochTimeFormatter.string(from: date)
    }

    static func epochLabel(_ ms: Int64?) -> String {
        guard let ms, ms > 0 else { return "" }
        return epochTimeFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func money(_ value: Double, currency: String = "") -> String {
        let number = String(format: "%.2f", value)
        return currency.isEmpty ? number : "\(number) \(currency)"
    }

    static func signedMoney(_ value: Double, currency: String = "") -> String {
        let sign = value > 0 ? "+" : ""
        return sign + money(value, currency: currency)
    }

    static func quantity(_ value: Double) -> String {
        String(format: "%.4f", value)
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    static func truncate(_ text: String, max: Int) -> String {
        guard text.count > max else { return text }
        let cut = text.prefix(Swift.max(0, max - 1)).trimmingCharacters(in: .whitespaces)
        return cut + "…"
    }

    static func bytes(_ count: Int) -> String {
        if count >= 1_048_576 { return String(format: "%.1f MB", Double(count) / 1_048_576) }
        if count >= 1024 { return String(format: "%.1f KB", Double(count) / 1024) }
        return "\(count) B"
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Colors

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: 1
            )
        })
    }

    static let brand = Color(light: 0x0B6E4F, dark: 0x4CC38A)
    static let brandSoft = Color(light: 0xE8F3ED, dark: 0x16352A)
    static let appBackground = Color(uiColor: .systemGroupedBackground)
    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)
    static let primaryText = Color(uiColor: .label)
    static let secondaryText = Color(uiColor: .secondaryLabel)
    static let appSeparator = Color(uiColor: .separator)
    static let danger = Color(light: 0xB3261E, dark: 0xF28B82)
    static let warning = Color(light: 0xB26A00, dark: 0xFDD663)
}

// MARK: - Shared view styling

struct CardModifier: ViewModifier {
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.appSeparator.opacity(0.35), lineWidth: 0.5)
            )
    }
}

extension View {
    func card(padding: CGFloat = 14) -> some View {
        modifier(CardModifier(padding: padding))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var fill: Color = .brand

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.white)
            .padding(.vertical, 11)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .background(fill.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brand)
            .padding(.vertical, 9)
            .padding(.horizontal, 14)
            .background(Color.brandSoft.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct FieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.appSeparator.opacity(0.5), lineWidth: 0.5)
            )
    }
}

extension View {
    func fieldStyle() -> some View { modifier(FieldStyle()) }
}

struct SectionHeader: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(Color.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 2)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.secondaryText)
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.primaryText)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

struct Chip: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    selected ? Color.brand : Color.cardBackground,
                    in: Capsule()
                )
                .overlay(
                    Capsule().stroke(selected ? Color.brand : Color.appSeparator.opacity(0.5), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
    }
}

struct LabeledRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Color.secondaryText)
            Spacer(minLength: 12)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(Color.primaryText)
                .multilineTextAlignment(.trailing)
        }
    }
}
