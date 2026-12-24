//
//  DebugView.swift
//  Bank Agent
//
//  Connection & Tools: backend reachability, security, voice, local tools, MCP status
//  and the local error log.
//

import SwiftUI

@MainActor
struct DebugView: View {
    @EnvironmentObject private var app: AppContext

    @State private var tools: ToolStatus?
    @State private var voice: VoiceStatus?
    @State private var crashes: [CrashEntry] = []
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                SectionHeader("Connection")
                Text(app.settings.apiBaseUrl)
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.primaryText)
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    Circle()
                        .fill(app.connected ? Color.brand : Color.danger)
                        .frame(width: 8, height: 8)
                    Text(app.connected ? "reachable" : "unreachable – showing cached data")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(app.connected ? Color.brand : Color.danger)
                }
                if app.isDemo {
                    Text("Demo fallback active — every screen uses seeded on-device data.")
                        .font(.caption)
                        .foregroundStyle(Color.warning)
                }
                if app.settings.biometricLock || !BiometricAuth.isAvailable {
                    Text("App lock: \(app.settings.biometricLock ? "enabled" : "disabled") · \(BiometricAuth.biometryLabel) \(BiometricAuth.isAvailable ? "available" : "unavailable")")
                        .font(.caption)
                        .foregroundStyle(Color.secondaryText)
                }

                if loading {
                    ProgressView().tint(.brand).padding(.vertical, 12)
                }

                SectionHeader("Security")
                Text("token auth: \(app.authEnabled ? "enabled" : "disabled (demo mode)")")
                    .font(.footnote)
                    .foregroundStyle(Color.primaryText)
                Text("remote push: \(app.pushEnabled ? "enabled" : "disabled")")
                    .font(.footnote)
                    .foregroundStyle(Color.primaryText)
                if let token = app.remotePushToken, !token.isEmpty {
                    Text("device token: \(token.prefix(12))…")
                        .font(.caption)
                        .foregroundStyle(Color.secondaryText)
                }

                if let voice {
                    SectionHeader("Voice")
                    Text("server STT: \(voice.stt ? "enabled" : "disabled")")
                        .font(.footnote)
                        .foregroundStyle(Color.primaryText)
                    Text("server TTS: \(voice.tts ? "enabled" : "disabled")")
                        .font(.footnote)
                        .foregroundStyle(Color.primaryText)
                    Text("on-device STT: \(SpeechCaptureService.isOnDeviceAvailable ? "available" : "unavailable")")
                        .font(.footnote)
                        .foregroundStyle(Color.primaryText)
                    Text("local TTS: \(SpeechSynthesizerService.isTtsAvailable ? "available" : "unavailable")")
                        .font(.footnote)
                        .foregroundStyle(Color.primaryText)
                }

                if let tools {
                    SectionHeader("Local tools")
                    if tools.localTools.isEmpty {
                        Text("none")
                            .font(.footnote)
                            .foregroundStyle(Color.secondaryText)
                    }
                    ForEach(tools.localTools, id: \.self) { tool in
                        Text("• \(tool)")
                            .font(.footnote)
                            .foregroundStyle(Color.primaryText)
                    }

                    SectionHeader("MCP server")
                    Text("state: \(tools.mcp.state ?? "unknown")")
                        .font(.footnote)
                        .foregroundStyle(Color.primaryText)
                    if let endpoint = tools.mcp.endpoint, !endpoint.isEmpty {
                        Text("endpoint: \(endpoint)")
                            .font(.footnote.monospaced())
                            .foregroundStyle(Color.primaryText)
                            .textSelection(.enabled)
                    }
                    Text("tools: \(tools.mcp.tools?.count ?? 0)")
                        .font(.footnote)
                        .foregroundStyle(Color.primaryText)
                    if let error = tools.mcp.error, !error.isEmpty {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Color.danger)
                    }
                    if let mcpTools = tools.mcp.tools, !mcpTools.isEmpty {
                        ForEach(mcpTools) { tool in
                            Text("• \(tool.name) — \(tool.description)")
                                .font(.caption)
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                }

                if !loading && tools == nil {
                    Text("Could not load tool status.")
                        .font(.footnote)
                        .foregroundStyle(Color.danger)
                        .padding(.top, 6)
                }

                Button {
                    Task { await load() }
                } label: {
                    Text("Refresh")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 14)
                .accessibilityLabel("Refresh connection and tools")

                SectionHeader("Local error log")
                if crashes.isEmpty {
                    Text("No errors recorded.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondaryText)
                } else {
                    ForEach(crashes.prefix(10)) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(entry.at) · \(entry.context ?? "app")")
                                .font(.caption2)
                                .foregroundStyle(Color.secondaryText)
                            Text(entry.message)
                                .font(.caption)
                                .foregroundStyle(Color.primaryText)
                        }
                        .padding(.vertical, 3)
                    }
                }
                Button("Clear error log") {
                    CrashLog.clear()
                    crashes = []
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.brand)
                .padding(.vertical, 8)
                .accessibilityLabel("Clear error log")

                Text("Streaming is enabled in Settings. Polling GET /api/runs/{runId} is always active.")
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.top, 8)
            }
            .padding(18)
            .padding(.bottom, 24)
        }
        .background(Color.appBackground)
        .refreshable { await load() }
        .navigationTitle("Connection & Tools")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        loading = true
        crashes = CrashLog.get()
        tools = try? await app.backend.listTools()
        voice = try? await app.backend.voiceStatus()
        await app.refreshPushStatus()
        crashes = CrashLog.get()
        loading = false
    }
}
