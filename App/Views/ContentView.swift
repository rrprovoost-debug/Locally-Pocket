import SwiftUI
import PhotosUI

struct ContentView: View {
    @EnvironmentObject private var engine: InferenceEngine
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var memoryStore: MemoryStore
    @EnvironmentObject private var documentStore: DocumentStore

    @State private var draft: String = ""
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var attachedImageData: Data? = nil
    @State private var showChatsSheet = false
    @State private var showModelsSheet = false
    @State private var showSettingsSheet = false
    @State private var showAgentSheet = false
    @State private var showVoiceSheet = false
    @FocusState private var composerFocused: Bool

    private let starters: [(icon: String, title: String, prompt: String)] = [
        ("chevron.left.forwardslash.chevron.right", "Build a mini game", "Build a clean, mobile-friendly Snake game in a single self-contained HTML file with inline CSS and JavaScript."),
        ("sparkles", "Summarize clearly", "Give me 5 sharp habits for staying focused when working from home."),
        ("eye", "Analyze a photo", "I'll attach a photo — describe what you see and highlight anything worth noticing."),
        ("doc.text", "Draft a reply", "Write a polite, short follow-up text asking if we're still on for tomorrow at 10 AM."),
    ]

    var body: some View {
        ZStack(alignment: .top) {
            LocallyTheme.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                if let error = engine.errorBanner {
                    errorStrip(error)
                }

                if store.activeMessages.isEmpty {
                    emptyStateView
                } else {
                    chatScrollView
                }

                if let approval = engine.pendingApproval {
                    approvalCard(approval)
                }

                composerBar
            }
        }
        .sheet(isPresented: $showChatsSheet) {
            ChatsSheetView()
                .environmentObject(store)
                .environmentObject(engine)
        }
        .sheet(isPresented: $showModelsSheet) {
            ModelsSheetView()
                .environmentObject(engine)
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsSheetView()
                .environmentObject(engine)
        }
        .sheet(isPresented: $showAgentSheet) {
            AgentSheetView()
                .environmentObject(engine)
                .environmentObject(memoryStore)
                .environmentObject(documentStore)
        }
        .fullScreenCover(isPresented: $showVoiceSheet) {
            VoiceChatView()
                .environmentObject(engine)
                .environmentObject(store)
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    attachedImageData = data
                    Haptics.light()
                }
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Button {
                composerFocused = false
                showChatsSheet = true
                Haptics.light()
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LocallyTheme.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(LocallyTheme.border, lineWidth: 0.5))
            }

            Spacer(minLength: 4)

            // Center Locally-style Active Model Pill
            Button {
                composerFocused = false
                showModelsSheet = true
                Haptics.light()
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    Text(engine.loadedSpec?.name ?? "Choose Model")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textPrimary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(LocallyTheme.textMuted)
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(LocallyTheme.border, lineWidth: 0.5))
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button {
                    composerFocused = false
                    showAgentSheet = true
                    Haptics.light()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(engine.settings.agentModeEnabled ? LocallyTheme.accent : LocallyTheme.textPrimary)
                            .frame(width: 36, height: 36)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(LocallyTheme.border, lineWidth: 0.5))
                        if !memoryStore.items.isEmpty || !documentStore.documents.isEmpty {
                            Circle()
                                .fill(LocallyTheme.success)
                                .frame(width: 7, height: 7)
                                .offset(x: -1, y: 1)
                        }
                    }
                }
                .accessibilityLabel("Agent skills, memory, and docs")

                Button {
                    composerFocused = false
                    showSettingsSheet = true
                    Haptics.light()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(LocallyTheme.border, lineWidth: 0.5))
                }

                Button {
                    engine.resetSession()
                    store.startNewChat(modelID: engine.loadedModelID)
                    attachedImageData = nil
                    selectedPhotoItem = nil
                    draft = ""
                    Haptics.light()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(LocallyTheme.border, lineWidth: 0.5))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var statusDotColor: Color {
        if engine.loadingModelID != nil { return LocallyTheme.warning }
        if engine.loadedModelID != nil { return LocallyTheme.success }
        return LocallyTheme.textMuted
    }

    private func errorStrip(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(LocallyTheme.warning)
                .font(.system(size: 13))
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(LocallyTheme.textPrimary)
                .lineLimit(2)
            Spacer()
            Button {
                engine.errorBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(LocallyTheme.textMuted)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(LocallyTheme.warning.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(LocallyTheme.warning.opacity(0.3), lineWidth: 0.5)
        )
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    private var emptyStateView: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 28)

                // Sleek glass orb mark inspired by Locally AI
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    LocallyTheme.accent.opacity(0.45),
                                    Color.indigo.opacity(0.18),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 8,
                                endRadius: 56
                            )
                        )
                        .frame(width: 112, height: 112)
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 68, height: 68)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [.white.opacity(0.45), .white.opacity(0.06)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                        )
                    Image(systemName: "cpu")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(spacing: 8) {
                    Text("Private AI on Your iPhone")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(LocallyTheme.textPrimary)

                    HStack(spacing: 6) {
                        BadgePill(text: "100% Offline", color: LocallyTheme.success, icon: "airplane")
                        BadgePill(
                            text: String(format: "%.0f GB RAM", engine.deviceRAMGB),
                            color: LocallyTheme.accent,
                            icon: "memorychip"
                        )
                    }
                }

                if engine.loadingModelID != nil {
                    loadingProgressCard
                } else if engine.loadedModelID == nil {
                    loadDefaultModelCard
                }

                // Quick starter grid
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(starters, id: \.title) { item in
                        Button {
                            draft = item.prompt
                            composerFocused = true
                            Haptics.light()
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(LocallyTheme.accent)
                                Text(item.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(LocallyTheme.textPrimary)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(LocallyTheme.border, lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)

                Spacer(minLength: 20)
            }
        }
    }

    private var loadDefaultModelCard: some View {
        let targetID = engine.preferredModelID() ?? ModelCatalog.defaultModelID
        let target = engine.spec(for: targetID) ?? ModelCatalog.curated[0]
        let saved = engine.isDownloaded(target.id)

        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(target.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textPrimary)
                    Text(saved ? "Saved on phone • Ready to load offline" : "\(target.formattedApproxSize) download • Stays on device")
                        .font(.system(size: 12))
                        .foregroundStyle(LocallyTheme.textSecondary)
                }
                Spacer()
                Button {
                    engine.loadModel(target)
                    Haptics.medium()
                } label: {
                    Text(saved ? "Load" : "Download")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(LocallyTheme.accent, in: Capsule())
                }
            }
            Button {
                showModelsSheet = true
            } label: {
                Text("Browse all models")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LocallyTheme.textMuted)
            }
        }
        .padding(14)
        .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LocallyTheme.borderStrong, lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
    }

    private var loadingProgressCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(engine.statusText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(LocallyTheme.textPrimary)
                Spacer()
                Button("Cancel") {
                    engine.cancelLoad()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LocallyTheme.danger)
            }
            ProgressView(value: engine.downloadProgress)
                .tint(LocallyTheme.accent)
        }
        .padding(14)
        .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LocallyTheme.border, lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
    }

    private var chatScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 18) {
                    ForEach(Array(store.activeMessages.enumerated()), id: \.element.id) { index, message in
                        let isLastAssistant = message.role == .assistant && index == store.activeMessages.count - 1
                        MessageBubbleView(
                            message: message,
                            autoCollapseThinking: engine.settings.autoCollapseThinking,
                            showStatsFooter: engine.settings.showStatsFooter,
                            isLastAssistant: isLastAssistant,
                            onRegenerate: isLastAssistant ? { engine.regenerateLast(in: store) } : nil
                        )
                        .id(message.id)
                    }
                    Color.clear.frame(height: 6).id("BOTTOM")
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.activeMessages.last?.content) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo("BOTTOM", anchor: .bottom)
                }
            }
            .onChange(of: store.activeMessages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("BOTTOM", anchor: .bottom)
                }
            }
        }
    }

    private var composerBar: some View {
        VStack(spacing: 8) {
            if let data = attachedImageData, let preview = UIImage(data: data) {
                HStack {
                    ZStack(alignment: .topTrailing) {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button {
                            attachedImageData = nil
                            selectedPhotoItem = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.white, Color.black.opacity(0.7))
                        }
                        .offset(x: 6, y: -6)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
            }

            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .disabled(engine.isGenerating)

                TextField("Ask anything locally…", text: $draft, axis: .vertical)
                    .font(.system(size: 16))
                    .foregroundStyle(LocallyTheme.textPrimary)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .padding(.vertical, 8)
                    .onSubmit {
                        if !engine.isGenerating { sendTapped() }
                    }

                if engine.loadedSpec?.supportsThinking == true {
                    Button {
                        engine.settings.enableThinking.toggle()
                        engine.resetSession()
                        Haptics.light()
                    } label: {
                        Image(systemName: "brain")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(engine.settings.enableThinking ? LocallyTheme.accent : LocallyTheme.textMuted)
                            .frame(width: 32, height: 36)
                    }
                    .accessibilityLabel("Toggle thinking mode")
                }

                if !engine.isGenerating && engine.loadedModelID != nil && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        composerFocused = false
                        showVoiceSheet = true
                        Haptics.light()
                    } label: {
                        Image(systemName: "waveform")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(LocallyTheme.success, in: Circle())
                    }
                    .accessibilityLabel("Start voice conversation")
                }

                Button {
                    if engine.isGenerating {
                        engine.stopGeneration()
                        Haptics.medium()
                    } else {
                        sendTapped()
                    }
                } label: {
                    Image(systemName: engine.isGenerating ? "stop.fill" : "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(
                            sendButtonActive ? LocallyTheme.accent : Color.white.opacity(0.12),
                            in: Circle()
                        )
                }
                .disabled(!engine.isGenerating && !sendButtonActive)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(LocallyTheme.borderStrong, lineWidth: 0.6)
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private func approvalCard(_ approval: PendingToolApproval) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(LocallyTheme.warning)
                Text(approval.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(LocallyTheme.textPrimary)
                Spacer()
            }
            Text(approval.detail)
                .font(.system(size: 12))
                .foregroundStyle(LocallyTheme.textSecondary)
                .lineLimit(4)
            HStack(spacing: 10) {
                Button {
                    engine.resolveApproval(id: approval.id, allow: false)
                    Haptics.light()
                } label: {
                    Text("Deny")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(LocallyTheme.surfaceHigh, in: Capsule())
                }
                Button {
                    engine.resolveApproval(id: approval.id, allow: true)
                    Haptics.medium()
                } label: {
                    Text("Allow")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(LocallyTheme.accent, in: Capsule())
                }
            }
        }
        .padding(12)
        .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LocallyTheme.warning.opacity(0.4), lineWidth: 0.8)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var sendButtonActive: Bool {
        guard !engine.isBusy, engine.loadedModelID != nil else { return false }
        return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachedImageData != nil
    }

    private func sendTapped() {
        guard sendButtonActive else {
            if engine.loadedModelID == nil {
                showModelsSheet = true
            }
            return
        }
        let text = draft
        let img = attachedImageData
        draft = ""
        attachedImageData = nil
        selectedPhotoItem = nil
        composerFocused = false
        engine.sendMessage(prompt: text, attachedImageData: img, store: store)
    }
}
