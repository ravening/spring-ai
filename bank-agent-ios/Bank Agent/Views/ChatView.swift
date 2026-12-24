//
//  ChatView.swift
//  Bank Agent
//
//  Conversation chat: user/assistant bubbles, markdown answers, polling + optional SSE
//  streaming, agent trace, attachments (25 MB / allowed extensions) and voice input.
//

import SwiftUI
import UniformTypeIdentifiers

private enum ChatSheet: String, Identifiable {
    case attachments
    case documents
    var id: String { rawValue }
}

private struct TranscriptShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct TranscriptShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

@MainActor
struct ChatView: View {
    @EnvironmentObject private var app: AppContext
    let conversationId: String

    @State private var items: [ChatItem] = []
    @State private var input = ""
    @State private var runId: String?
    @State private var status: RunStatus?
    @State private var documents: [DocumentInfo] = []
    @State private var voice: VoiceStatus?
    @State private var speaking = false
    @State private var serverAudioData: Data?
    @State private var sheet: ChatSheet?
    @State private var scope = "chat"
    @State private var uploading = false
    @State private var listening = false
    @State private var partial = ""
    @State private var loading = true
    @State private var traceVisible = false
    @State private var showingFileImporter = false
    @State private var sending = false
    @State private var title = "Chat"
    @State private var exporting = false
    @State private var shareItem: TranscriptShareItem?
    @State private var pollTask: Task<Void, Never>?
    @State private var streamTask: Task<Void, Never>?
    @State private var recorder = AudioRecorderService()
    @State private var serverPlayer = ServerAudioPlayer()

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            messageList
            if traceVisible, let status {
                tracePanel(status)
            }
            if listening { listeningBar }
            composer
            if serverAudioData != nil { serverAudioBar }
        }
        .background(Color.appBackground)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { kind in
            sheetContent(kind)
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { handlePickedFile(url) }
            case .failure(let error):
                app.showToast(error.localizedDescription)
            }
        }
        .task(id: app.userId) {
            restoreDraft()
            await initialLoad()
        }
        .onChange(of: input) { _, newValue in
            saveDraft(newValue)
        }
        .onDisappear { cleanup() }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                sheet = .documents
            } label: {
                Label("Docs (\(documents.count))", systemImage: "paperclip")
            }
            .accessibilityLabel("Uploaded documents, \(documents.count)")

            Spacer()

            Button {
                app.updateSettings { $0.autoSpeak.toggle() }
            } label: {
                Label(app.settings.autoSpeak ? "Auto on" : "Auto", systemImage: app.settings.autoSpeak ? "speaker.wave.2.fill" : "speaker.slash")
                    .fontWeight(app.settings.autoSpeak ? .bold : .regular)
            }
            .accessibilityLabel("Toggle automatic speech")

            Spacer()

            Button {
                traceVisible.toggle()
            } label: {
                Label(traceVisible ? "Hide trace" : "Trace", systemImage: "waveform.path.ecg")
            }
            .accessibilityLabel("Toggle agent trace")

            Spacer()

            Button {
                guard !exporting else { return }
                exporting = true
                Task {
                    await exportTranscript()
                    exporting = false
                }
            } label: {
                if exporting {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small)
                        Text("Export…")
                    }
                } else {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
            }
            .disabled(exporting)
            .accessibilityLabel(exporting ? "Preparing chat transcript" : "Export chat transcript")
        }
        .font(.footnote)
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.cardBackground)
        .sheet(item: $shareItem) { item in
            TranscriptShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if loading {
                        ProgressView()
                            .tint(.brand)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 48)
                    } else {
                        if items.isEmpty {
                            EmptyStateView(
                                icon: "bubble.left",
                                title: "Ask Bank Agent",
                                message: "Try “What are my account balances?” or attach a document for context."
                            )
                            .padding(.top, 20)
                        }
                        ForEach(items) { item in
                            ChatMessageRow(item: item, speaking: speaking) { text in
                                speakText(text)
                            }
                            .id(item.id)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: items.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: items.last?.content) { _, _ in scrollToBottom(proxy) }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        guard let last = items.last else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    // MARK: - Trace

    private func tracePanel(_ status: RunStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Agent trace · \(status.status)")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.primaryText)
                Spacer()
                Button("Close") { traceVisible = false }
                    .font(.caption.weight(.semibold))
                    .accessibilityLabel("Close trace")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if status.events.isEmpty && status.toolCalls.isEmpty {
                        Text("Waiting for trace events…")
                            .font(.caption)
                            .foregroundStyle(Color.secondaryText)
                    }
                    ForEach(Array(status.events.enumerated()), id: \.offset) { _, event in
                        Text("\(event.agent.isEmpty ? "system" : event.agent) · \(event.type): \(Format.truncate(event.message.isEmpty ? (event.detail ?? "") : event.message, max: 140))")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(status.toolCalls.enumerated()), id: \.offset) { _, tool in
                        Text("\(tool.origin)/\(tool.name) (\(tool.durationMs ?? 0)ms)\(tool.error == true ? " ERROR" : "")")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.brand)
                    }
                }
            }
            .frame(maxHeight: 130)
        }
        .card(padding: 10)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    // MARK: - Voice status bar + composer

    private var listeningBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.fill")
                .foregroundStyle(Color.warning)
            Text(partial.isEmpty ? (listening ? "Listening… tap the mic to stop" : "Listening…") : "Listening… \(partial)")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.warning)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(Color.warning.opacity(0.08))
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                sheet = .attachments
            } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.brand)
                    .frame(width: 38, height: 38)
                    .background(Color.brandSoft, in: Circle())
            }
            .accessibilityLabel("Attach a file")

            TextField("Ask about your accounts…", text: $input, axis: .vertical)
                .lineLimit(1...5)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.appSeparator.opacity(0.45), lineWidth: 0.5)
                )
                .accessibilityLabel("Message")

            Button {
                Task { await handleVoice() }
            } label: {
                Image(systemName: listening ? "stop.circle.fill" : "mic.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(listening ? Color.white : Color.brand)
                    .frame(width: 38, height: 38)
                    .background(listening ? Color.brand : Color.brandSoft, in: Circle())
            }
            .accessibilityLabel(listening ? "Stop recording" : "Voice input")

            Button {
                Task { await send(input) }
            } label: {
                if runId != nil {
                    ProgressView()
                        .tint(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.brand.opacity(0.7), in: Circle())
                } else {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 38, height: 38)
                        .background((input.trimmed.isEmpty ? Color.brand.opacity(0.4) : Color.brand), in: Circle())
                }
            }
            .disabled(runId != nil || input.trimmed.isEmpty)
            .accessibilityLabel("Send message")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.cardBackground)
        .overlay(alignment: .top) { Divider() }
    }

    private var serverAudioBar: some View {
        Button {
            playServerAudio()
        } label: {
            Label(serverPlayer.isPlaying ? "Stop server audio" : "Play server-generated audio", systemImage: serverPlayer.isPlaying ? "stop.circle" : "play.circle")
                .font(.footnote)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.appBackground)
        .accessibilityLabel(serverPlayer.isPlaying ? "Stop server audio" : "Play server-generated audio")
    }

    // MARK: - Sheets

    @ViewBuilder
    private func sheetContent(_ kind: ChatSheet) -> some View {
        NavigationStack {
            Group {
                if kind == .attachments {
                    attachmentsSheet
                } else {
                    documentsSheet
                }
            }
            .background(Color.appBackground)
            .navigationTitle(kind == .attachments ? "Attach context" : "Uploaded documents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { sheet = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var attachmentsSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Scope")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondaryText)
                Picker("Scope", selection: $scope) {
                    Text("This chat").tag("chat")
                    Text("All my chats").tag("user")
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Attachment scope")
            }

            if uploading {
                HStack(spacing: 10) {
                    ProgressView().tint(.brand)
                    Text("Uploading…")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                Button {
                    sheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        showingFileImporter = true
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.badge.plus")
                            .font(.title3)
                            .foregroundStyle(Color.brand)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Document / file")
                                .font(.headline)
                                .foregroundStyle(Color.primaryText)
                            Text("PDF, DOCX, TXT, CSV, XLSX, PPTX and more · up to 25 MB")
                                .font(.caption)
                                .foregroundStyle(Color.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.secondaryText)
                    }
                    .card(padding: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose a document to upload")
            }

            Text("Chat attachments apply to this conversation. “All my chats” makes the document available in every conversation with this customer.")
                .font(.footnote)
                .foregroundStyle(Color.secondaryText)

            Spacer()
        }
        .padding(16)
    }

    private var documentsSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if documents.isEmpty {
                    EmptyStateView(
                        icon: "paperclip",
                        title: "No uploaded documents yet",
                        message: "Attach a document from the ＋ button to give the assistant extra context."
                    )
                } else {
                    ForEach(documents) { document in
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: "doc.text")
                                .foregroundStyle(Color.brand)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(document.filename)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.primaryText)
                                    .lineLimit(1)
                                Text("\(document.scope == "chat" ? "This chat" : "All chats") · \(document.chunks ?? 0) chunks\(document.sizeBytes.map { " · \(Format.bytes($0))" } ?? "")")
                                    .font(.caption)
                                    .foregroundStyle(Color.secondaryText)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                Task { await removeDocument(document) }
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(Color.danger)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete \(document.filename)")
                        }
                        .card(padding: 12)
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Loading

    private func initialLoad() async {
        if let summary = app.conversations.first(where: { $0.id == conversationId }) {
            title = summary.title
        }
        await loadConversation()
        await loadVoiceStatus()
    }

    private func loadVoiceStatus() async {
        if let status = try? await app.backend.voiceStatus() {
            voice = status
        } else {
            voice = VoiceStatus(stt: false, tts: false)
        }
    }

    // MARK: - Unsent chat drafts

    private func restoreDraft() {
        guard let user = app.userId else { return }
        input = app.storage.getDraft(user, conversationId: conversationId)
    }

    private func saveDraft(_ text: String) {
        guard let user = app.userId else { return }
        app.storage.setDraft(user, conversationId: conversationId, text: text)
    }

    private func clearDraft() {
        guard let user = app.userId else { return }
        app.storage.removeDraft(user, conversationId: conversationId)
    }

    private func toChatItems(_ detail: ConversationDetail) -> [ChatItem] {
        detail.messages.enumerated().map { index, message in
            let role: ChatItem.Role = message.role == "user" ? .user : (message.role == "assistant" ? .assistant : .system)
            return ChatItem(
                id: "\(detail.id)-\(index)",
                role: role,
                content: message.content,
                createdAt: message.createdAt
            )
        }
    }

    private func loadConversation() async {
        guard let user = app.userId else { return }
        pollTask?.cancel()
        pollTask = nil
        streamTask?.cancel()
        streamTask = nil
        runId = nil
        loading = true
        let cached = app.storage.getConversation(user, conversationId)
        do {
            let detail = try await app.backend.getConversation(id: conversationId, userId: user)
            if detail.messages.isEmpty, let cached, !cached.messages.isEmpty {
                // The backend may have fallen back to an empty demo placeholder;
                // keep the cached conversation available offline (and for export).
                title = cached.title.isEmpty ? title : cached.title
                items = toChatItems(cached)
                documents = cached.documents
            } else {
                title = detail.title.isEmpty ? title : detail.title
                items = toChatItems(detail)
                documents = detail.documents
                if !detail.messages.isEmpty || cached == nil {
                    app.storage.setConversation(user, detail)
                }
                if detail.isActive, let activeRun = detail.activeRunId {
                    runId = activeRun
                    items.append(ChatItem(
                        id: "\(activeRun)-assistant",
                        role: .assistant,
                        content: "",
                        createdAt: nil,
                        pending: true,
                        runId: activeRun
                    ))
                    startPolling(activeRun)
                    startStreaming(activeRun)
                }
            }
        } catch {
            if let cached {
                title = cached.title.isEmpty ? title : cached.title
                items = toChatItems(cached)
                documents = cached.documents
            }
            app.showToast("Could not load this conversation from the server")
        }
        loading = false
    }

    private func cleanup() {
        pollTask?.cancel()
        pollTask = nil
        streamTask?.cancel()
        streamTask = nil
        SpeechSynthesizerService.shared.stop()
        if SpeechCaptureService.shared.isListening { SpeechCaptureService.shared.cancel() }
        if recorder.isRecording { recorder.cancel() }
        serverPlayer.stop()
    }

    // MARK: - Sending + run lifecycle

    private func send(_ text: String) async {
        let message = text.trimmed
        guard !message.isEmpty, runId == nil, !sending, app.userId != nil else { return }
        sending = true
        let now = ISO8601DateFormatter().string(from: Date())
        let userItem = ChatItem(id: "user-\(UUID().uuidString)", role: .user, content: message, createdAt: now)
        let assistantId = "assistant-\(UUID().uuidString)"
        let assistantItem = ChatItem(id: assistantId, role: .assistant, content: "", createdAt: nil, pending: true)
        items.append(contentsOf: [userItem, assistantItem])
        input = ""
        clearDraft()
        status = nil
        traceVisible = false

        do {
            let started = try await app.startRun(message: message, conversationId: conversationId)
            attachStartedRun(runId: started.runId, assistantItemId: assistantId)
        } catch {
            if let index = items.firstIndex(where: { $0.id == assistantItem.id }) {
                items[index].pending = false
                items[index].error = true
                items[index].content = error.localizedDescription
            }
            app.showToast(error.localizedDescription)
        }
        sending = false
    }

    private func attachStartedRun(runId: String, assistantItemId: String) {
        self.runId = runId
        if let index = items.firstIndex(where: { $0.id == assistantItemId }) {
            items[index].runId = runId
        }
        startPolling(runId)
        startStreaming(runId)
    }

    private func startPolling(_ runId: String) {
        pollTask?.cancel()
        pollTask = Task { [self] in
            while !Task.isCancelled {
                guard self.runId == runId else { return }
                do {
                    let current = try await app.backend.getRunStatus(runId: runId)
                    self.status = current
                    if !current.isRunning {
                        await finalizeRun(current)
                        return
                    }
                } catch {
                    if Task.isCancelled || self.runId != runId { return }
                    failPendingRun(runId, message: error.localizedDescription)
                    return
                }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
        }
    }

    private func failPendingRun(_ runId: String, message: String) {
        self.runId = nil
        pollTask = nil
        streamTask?.cancel()
        streamTask = nil
        if let index = items.firstIndex(where: { $0.runId == runId }) {
            items[index].pending = false
            items[index].error = true
            items[index].content = message
        }
    }

    private func finalizeRun(_ finalStatus: RunStatus) async {
        let targetRunId = finalStatus.runId
        runId = nil
        pollTask = nil
        streamTask?.cancel()
        streamTask = nil

        if let index = items.firstIndex(where: { $0.runId == targetRunId }) {
            items[index].pending = false
            items[index].error = finalStatus.isFailed
            if finalStatus.isFailed {
                let errorText = finalStatus.error ?? ""
                items[index].content = errorText.isEmpty ? "The run failed." : errorText
            } else if let answer = finalStatus.answer, !answer.isEmpty {
                items[index].content = answer
            }
            items[index].createdAt = finalStatus.finishedAt ?? items[index].createdAt
        }
        // The voice endpoint only returns a runId; the transcript lives on the run.
        if let message = finalStatus.message, !message.isEmpty,
           let index = items.lastIndex(where: { $0.role == .user && $0.content.hasPrefix("🎤") }) {
            items[index].content = message
        }

        await app.refreshConversations()
        if let user = app.userId {
            if let fresh = try? await app.backend.getConversation(id: conversationId, userId: user) {
                app.storage.setConversation(user, fresh)
                documents = fresh.documents
                if !fresh.title.isEmpty { title = fresh.title }
            }
        }

        if finalStatus.status == "COMPLETED", let answer = finalStatus.answer, !answer.isEmpty {
            if app.settings.autoSpeak && SpeechSynthesizerService.isTtsAvailable {
                speakText(MarkdownText.strip(answer))
            }
            if let data = try? await app.backend.downloadRunAudio(runId: finalStatus.runId), !data.isEmpty {
                serverAudioData = data
            }
        }
    }

    private func startStreaming(_ runId: String) {
        guard app.settings.streamingEnabled, !app.isDemo else { return }
        streamTask?.cancel()
        streamTask = Task { [self] in
            var draft = ""
            _ = await app.backend.streamRun(runId: runId) { type, text in
                if type == "done" { return }
                if type == "draft" { draft = "" }
                draft += text
                let snapshot = draft
                Task { @MainActor in
                    if let index = items.firstIndex(where: { $0.runId == runId }), items[index].pending {
                        items[index].content = snapshot
                    }
                }
            }
        }
    }

    // MARK: - Speech output

    private func speakText(_ text: String) {
        let plain = text.trimmed
        guard !plain.isEmpty else { return }
        if speaking {
            SpeechSynthesizerService.shared.stop()
            serverPlayer.stop()
            speaking = false
            return
        }
        speaking = true
        SpeechSynthesizerService.shared.speak(plain) {
            Task { @MainActor in speaking = false }
        }
    }

    private func playServerAudio() {
        guard let data = serverAudioData else { return }
        if serverPlayer.isPlaying {
            serverPlayer.stop()
            speaking = false
            return
        }
        SpeechSynthesizerService.shared.stop()
        speaking = true
        serverPlayer.play(data: data) {
            Task { @MainActor in speaking = false }
        }
    }

    // MARK: - Voice input

    private func handleVoice() async {
        guard runId == nil, !sending else {
            app.showToast("Wait for the current answer before recording another message")
            return
        }
        if listening {
            if SpeechCaptureService.shared.isListening {
                SpeechCaptureService.shared.cancel()
                listening = false
                partial = ""
                return
            }
            await submitRecording()
            return
        }

        let mode = app.settings.preferredVoiceMode
        let preferOnDevice = mode == "on-device" || (mode == "auto" && SpeechCaptureService.isOnDeviceAvailable)

        if preferOnDevice {
            listening = true
            partial = ""
            do {
                let transcript = try await SpeechCaptureService.shared.transcribe(
                    requiresOnDevice: mode == "on-device",
                    timeout: 20
                ) { text in
                    self.partial = text
                }
                listening = false
                partial = ""
                if transcript.isEmpty {
                    app.showToast("No speech was detected")
                } else {
                    await send(transcript)
                }
            } catch {
                listening = false
                partial = ""
                if case .cancelled = (error as? SpeechError) {
                    return
                }
                let message = (error as? SpeechError)?.errorDescription ?? error.localizedDescription
                app.showToast(message)
                if voice?.stt == true {
                    do {
                        try await recorder.start()
                        listening = true
                        app.showToast("Using server transcription – tap the mic again when done")
                    } catch {
                        app.showToast(error.localizedDescription)
                    }
                }
            }
            return
        }

        // Server STT push-to-talk: first tap starts, second tap uploads.
        if voice?.stt != true {
            app.showToast("Server voice is disabled. Enable voice on the backend or use on-device recognition.")
            return
        }
        if !listening {
            do {
                try await recorder.start()
                listening = true
            } catch {
                app.showToast(error.localizedDescription)
            }
            return
        }
        await submitRecording()
    }

    private func submitRecording() async {
        listening = false
        do {
            let audio = try recorder.stop()
            guard let user = app.userId else { return }
            let started = try await app.backend.voiceChat(
                audioData: audio.data,
                fileName: audio.name,
                mimeType: audio.mimeType,
                userId: user,
                conversationId: conversationId
            )
            let userItem = ChatItem(
                id: "voice-\(UUID().uuidString)",
                role: .user,
                content: "🎤 \(started.message ?? "")",
                createdAt: ISO8601DateFormatter().string(from: Date())
            )
            let assistantId = "voice-assistant-\(UUID().uuidString)"
            let assistantItem = ChatItem(id: assistantId, role: .assistant, content: "", createdAt: nil, pending: true)
            items.append(contentsOf: [userItem, assistantItem])
            attachStartedRun(runId: started.runId, assistantItemId: assistantId)
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    // MARK: - Attachments

    private var allowedContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .pdf, .rtf, .html, .xml, .json, .commaSeparatedText, .spreadsheet, .presentation, .data]
        for ext in AttachmentRules.allowedExtensions {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    private func handlePickedFile(_ url: URL) {
        let name = url.lastPathComponent
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            if let problem = AttachmentRules.validate(name: name, sizeBytes: data.count) {
                app.showToast(problem)
                return
            }
            Task { await uploadDocument(name: name, data: data) }
        } catch {
            app.showToast("Could not read the selected file")
        }
    }

    private func uploadDocument(name: String, data: Data) async {
        guard let user = app.userId else { return }
        uploading = true
        do {
            let mime = AttachmentRules.guessMimeType(name)
            _ = try await app.backend.uploadDocument(
                data: data,
                fileName: name,
                mimeType: mime,
                userId: user,
                scope: scope,
                conversationId: conversationId
            )
            let fresh = try await app.backend.getConversation(id: conversationId, userId: user)
            documents = fresh.documents
            app.storage.setConversation(user, fresh)
            app.showToast("\(name) uploaded as \(scope == "chat" ? "chat" : "account") context")
            sheet = nil
        } catch {
            app.showToast(error.localizedDescription)
        }
        uploading = false
    }

    private func removeDocument(_ document: DocumentInfo) async {
        guard let user = app.userId else { return }
        do {
            try await app.backend.deleteDocument(id: document.id, userId: user)
            let fresh = try await app.backend.getConversation(id: conversationId, userId: user)
            documents = fresh.documents
            app.storage.setConversation(user, fresh)
            app.showToast("Document removed")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    // MARK: - Transcript export

    private func exportTranscript() async {
        let source = transcriptSource()
        let markdown = buildTranscript(title: source.title, messages: source.messages)
        let filename = transcriptFilename(source.title)
        do {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("bankagent-transcripts", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(filename)
            let data = Data(markdown.utf8)
            await Task.yield()
            try data.write(to: url, options: .atomic)
            shareItem = TranscriptShareItem(url: url)
        } catch {
            app.showToast("Could not prepare the transcript")
        }
    }

    private func transcriptSource() -> (title: String, messages: [ChatItem]) {
        let userCached = app.userId.flatMap { app.storage.getConversation($0, conversationId) }
        let anyCached = app.storage.findCachedConversation(conversationId)
        let cached: ConversationDetail?
        if let userCached, !userCached.messages.isEmpty {
            cached = userCached
        } else if let anyCached, !anyCached.messages.isEmpty {
            cached = anyCached
        } else {
            cached = userCached ?? anyCached
        }

        let fallbackMessages = cached.map { toChatItems($0) } ?? []
        let messages = items.isEmpty ? fallbackMessages : items
        let resolvedTitle: String
        if let cachedTitle = cached?.title, !cachedTitle.trimmed.isEmpty,
           title.trimmed.isEmpty || title == "Chat" || title == "New conversation" {
            resolvedTitle = cachedTitle.trimmed
        } else if !title.trimmed.isEmpty {
            resolvedTitle = title.trimmed
        } else {
            resolvedTitle = "Conversation"
        }
        return (resolvedTitle, messages)
    }

    private func buildTranscript(title: String, messages: [ChatItem]) -> String {
        let heading = title.trimmed.isEmpty ? "Conversation" : title.trimmed.replacingOccurrences(of: "\n", with: " ")
        var lines: [String] = ["# \(heading)", ""]
        let visible = messages.filter { !$0.content.trimmed.isEmpty }
        if visible.isEmpty {
            lines.append("_No messages in this conversation yet._")
            lines.append("")
        } else {
            for message in visible {
                var messageHeading = "### \(transcriptRoleLabel(message.role))"
                if let timestamp = transcriptTimestamp(message.createdAt) {
                    messageHeading += " — \(timestamp)"
                }
                lines.append(messageHeading)
                lines.append("")
                lines.append(message.content)
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func transcriptRoleLabel(_ role: ChatItem.Role) -> String {
        switch role {
        case .user: return "User"
        case .assistant: return "Assistant"
        case .system: return "System"
        }
    }

    private func transcriptTimestamp(_ raw: String?) -> String? {
        guard let raw, !raw.trimmed.isEmpty else { return nil }
        let label = Format.dateLabel(fromISO: raw)
        return label.isEmpty ? raw.trimmed : label
    }

    private func transcriptFilename(_ title: String) -> String {
        var base = title.trimmed
        if base.lowercased().hasSuffix(".md") {
            base = String(base.dropLast(3)).trimmed
        }
        if base.isEmpty { base = "conversation" }
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let cleaned = base.components(separatedBy: invalid).joined(separator: " ")
        let collapsed = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmed
        let slug = collapsed.replacingOccurrences(of: " ", with: "-")
        let limited = String(slug.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return (limited.isEmpty ? "conversation" : limited) + ".md"
    }
}

// MARK: - Message row

struct ChatMessageRow: View {
    let item: ChatItem
    let speaking: Bool
    let onSpeak: (String) -> Void

    var body: some View {
        VStack(alignment: item.role == .user ? .trailing : .leading, spacing: 5) {
            if item.role == .user {
                HStack {
                    Spacer(minLength: 44)
                    Text(item.content)
                        .font(.subheadline)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.brand, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else if item.role == .assistant {
                VStack(alignment: .leading, spacing: 8) {
                    if item.pending && item.content.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Thinking…")
                                .font(.footnote)
                                .foregroundStyle(Color.secondaryText)
                        }
                        .padding(.vertical, 2)
                    } else if item.error {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.danger)
                            Text(item.content.isEmpty ? "Something went wrong." : item.content)
                                .font(.subheadline)
                                .foregroundStyle(Color.danger)
                        }
                    } else {
                        MarkdownView(content: item.content)
                        if item.pending {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("Writing…")
                                    .font(.caption)
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                    }
                }
                .card(padding: 12)

                HStack(spacing: 10) {
                    let timeLabel = Format.dateLabel(fromISO: item.createdAt)
                    if !timeLabel.isEmpty {
                        Text(timeLabel)
                    }
                    if let runId = item.runId, !runId.isEmpty {
                        Text("run \(runId.prefix(8))")
                    }
                    if !item.pending && !item.error && !item.content.isEmpty {
                        Button {
                            onSpeak(item.content)
                        } label: {
                            Label(speaking ? "Stop" : "Listen", systemImage: speaking ? "stop.fill" : "speaker.wave.2")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.brand)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(speaking ? "Stop reading this answer" : "Listen to this answer")
                    }
                }
                .font(.caption2)
                .foregroundStyle(Color.secondaryText)
            } else {
                Text(item.content)
                    .font(.caption)
                    .foregroundStyle(Color.secondaryText)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: item.role == .user ? .trailing : .leading)
    }
}
