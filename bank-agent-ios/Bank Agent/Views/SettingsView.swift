//
//  SettingsView.swift
//  Bank Agent
//
//  Backend URL, voice, notifications, proactive categories, biometric app lock,
//  account actions and offline cache controls.
//

import SwiftUI

struct SettingToggleRow: View {
    let label: String
    var description: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(Color.primaryText)
                if let description {
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(Color.secondaryText)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(.brand)
                .accessibilityLabel(label)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Divider() }
    }
}

@MainActor
struct SettingsView: View {
    @EnvironmentObject private var app: AppContext
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss

    @State private var urlText = ""
    @State private var proactiveSettings: ProactiveSettings?
    @State private var timezone = "UTC"
    @State private var savingProactive = false
    @State private var showClearConfirm = false

    private var voiceModes: [String] { ["auto", "on-device", "server"] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                backendSection
                voiceSection
                notificationsSection
                proactiveSection
                proactiveSettingsSection
                privacySection
                accountSection
                dataSection
                Text("Demo identity only. Add real authentication before public release.")
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
            }
            .padding(18)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            urlText = app.settings.apiBaseUrl
            await loadPreferences()
            await loadProactiveSettings()
        }
        .task(id: app.userId) {
            await loadPreferences()
            await loadProactiveSettings()
        }
        .confirmationDialog("Clear offline cache?", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                app.clearOfflineCache()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Server conversations stay intact. Settings and your sign-in are kept.")
        }
    }

    // MARK: Backend

    private var backendSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Backend")
            Text("Use your Mac's LAN IP (same Wi-Fi) or an HTTPS tunnel URL. `localhost` only works in the iOS simulator.")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            TextField("http://192.168.1.10:8095", text: $urlText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .fieldStyle()
                .accessibilityLabel("Backend base URL")
            Button("Save URL") {
                app.updateSettings { $0.apiBaseUrl = urlText }
                urlText = app.settings.apiBaseUrl
                app.showToast("Backend URL saved")
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityLabel("Save backend URL")
        }
    }

    // MARK: Voice

    private var voiceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Voice")
            SettingToggleRow(
                label: "Auto speak answers",
                description: "Read each answer aloud when it finishes",
                isOn: Binding(
                    get: { app.settings.autoSpeak },
                    set: { value in app.updateSettings { $0.autoSpeak = value } }
                )
            )
            SettingToggleRow(
                label: "Stream answers",
                description: "Show tokens as the server writes them (falls back to polling)",
                isOn: Binding(
                    get: { app.settings.streamingEnabled },
                    set: { value in app.updateSettings { $0.streamingEnabled = value } }
                )
            )
            Text("Speech mode: \(app.settings.preferredVoiceMode)")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            Picker("Speech mode", selection: Binding(
                get: { app.settings.preferredVoiceMode },
                set: { value in app.updateSettings { $0.preferredVoiceMode = value } }
            )) {
                ForEach(voiceModes, id: \.self) { mode in
                    Text(mode).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Speech mode")
            Text("On-device recognition: \(SpeechCaptureService.isOnDeviceAvailable ? "available" : "unavailable – server fallback used")")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
        }
    }

    // MARK: Notifications

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Notifications")
            SettingToggleRow(
                label: "Notifications",
                description: "Poll for new job results and incoming transfers, show the unread badge and popups, and register this device for push",
                isOn: Binding(
                    get: { app.settings.notificationsEnabled },
                    set: { value in app.updateSettings { $0.notificationsEnabled = value } }
                )
            )
            Text("Remote push on server: \(app.pushEnabled ? "enabled" : "disabled")")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            Text("App icon badge shows the unread notification count.")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
        }
    }

    // MARK: Proactive

    private var proactiveSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader("Proactive agent")
            Text("The agent keeps analyzing your account in the background. Muting a category stops the notifications only — results are still stored and visible under Insights.")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
                .padding(.bottom, 4)
            ForEach(DemoSeed.proactiveCategories, id: \.key) { category in
                SettingToggleRow(
                    label: category.label,
                    description: category.description,
                    isOn: Binding(
                        get: { !(app.settings.proactiveMuted[category.key] ?? false) },
                        set: { enabled in toggleProactive(category.key, enabled: enabled) }
                    )
                )
            }
        }
    }

    private var proactiveSettingsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Spending insights")
            Text("Used for weekly, monthly and yearly delivery times.")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            TextField("UTC or Europe/Berlin", text: $timezone)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .fieldStyle()
                .accessibilityLabel("Insight timezone")
            SettingToggleRow(
                label: "AI merchant classification",
                description: "Allow unresolved merchant descriptions to be classified by the configured AI model; low-confidence results stay unknown",
                isOn: Binding(
                    get: { proactiveSettings?.aiClassificationEnabled ?? true },
                    set: { value in
                        saveProactiveSettings(ProactiveSettings(
                            timezone: timezone.trimmed.isEmpty ? "UTC" : timezone.trimmed,
                            aiClassificationEnabled: value
                        ))
                    }
                )
            )
            Button {
                saveProactiveSettings(ProactiveSettings(
                    timezone: timezone.trimmed.isEmpty ? "UTC" : timezone.trimmed,
                    aiClassificationEnabled: proactiveSettings?.aiClassificationEnabled ?? true
                ))
            } label: {
                if savingProactive {
                    ProgressView().tint(.white)
                } else {
                    Text("Save insight settings")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(savingProactive)
            .accessibilityLabel("Save insight settings")
        }
    }

    // MARK: Privacy / account / data

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Privacy")
            SettingToggleRow(
                label: "Biometric app lock",
                description: "Require \(BiometricAuth.biometryLabel) when returning to the app",
                isOn: Binding(
                    get: { app.settings.biometricLock },
                    set: { value in app.updateSettings { $0.biometricLock = value } }
                )
            )
            Text(BiometricAuth.isAvailable
                 ? "App lock is available on this device (\(BiometricAuth.biometryLabel))."
                 : "Set a device passcode or enroll \(BiometricAuth.biometryLabel) to use the app lock.")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
        }
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Account")
            Text("Identity: \(app.authEnabled ? "token (verified by server)" : "demo picker")")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            Text("Signed in as \(app.userId ?? "no customer")")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            Text("Remote push: \(app.pushEnabled ? "enabled on server" : "disabled on server")")
                .font(.caption)
                .foregroundStyle(Color.secondaryText)
            if app.authEnabled {
                Button("Sign out") {
                    Task {
                        await app.logout()
                        dismiss()
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brand)
                .padding(.vertical, 6)
                .accessibilityLabel("Sign out")
            } else {
                Button("Switch customer") {
                    router.path.append(.login)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.brand)
                .padding(.vertical, 6)
                .accessibilityLabel("Switch customer")
            }
        }
    }

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Data")
            Button("Clear offline cache") {
                showClearConfirm = true
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brand)
            .padding(.vertical, 6)
            .accessibilityLabel("Clear offline cache")
        }
    }

    // MARK: Actions

    private func toggleProactive(_ category: String, enabled: Bool) {
        var muted = app.settings.proactiveMuted
        if enabled {
            muted.removeValue(forKey: category)
        } else {
            muted[category] = true
        }
        app.updateSettings { $0.proactiveMuted = muted }
        if let userId = app.userId {
            Task {
                _ = try? await app.backend.updatePreferences(userId: userId, changes: [category: enabled])
            }
        }
    }

    private func loadPreferences() async {
        guard let userId = app.userId else { return }
        guard let prefs = try? await app.backend.getPreferences(userId: userId) else { return }
        var muted: [String: Bool] = [:]
        for (category, enabled) in prefs where !enabled {
            muted[category] = true
        }
        app.updateSettings { $0.proactiveMuted = muted }
    }

    private func loadProactiveSettings() async {
        guard let userId = app.userId else { return }
        if let loaded = try? await app.backend.getProactiveSettings(userId: userId) {
            proactiveSettings = loaded
            timezone = loaded.timezone
        }
    }

    private func saveProactiveSettings(_ next: ProactiveSettings) {
        proactiveSettings = next
        timezone = next.timezone
        guard let userId = app.userId else { return }
        savingProactive = true
        Task {
            do {
                let saved = try await app.backend.updateProactiveSettings(userId: userId, settings: next)
                proactiveSettings = saved
                timezone = saved.timezone
                app.showToast("Spending insight settings saved")
            } catch {
                app.showToast("Could not save spending insight settings")
            }
            savingProactive = false
        }
    }
}
