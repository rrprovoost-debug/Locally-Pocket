import Foundation
import UIKit
import MLX
import MLXLLM
import MLXVLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers

@MainActor
final class InferenceEngine: ObservableObject {
    @Published var settings: AppSettings {
        didSet { saveSettings() }
    }
    @Published var customModels: [ModelSpec] {
        didSet { saveCustomModels() }
    }
    @Published var downloadedModelIDs: Set<String> = []
    @Published var modelDiskBytes: [String: Int64] = [:]
    @Published var totalDiskBytes: Int64 = 0

    @Published var loadedModelID: String? = nil
    @Published var loadingModelID: String? = nil
    @Published var downloadProgress: Double = 0
    @Published var isBusy: Bool = false
    @Published var isGenerating: Bool = false
    @Published var statusText: String = "Select a model to load offline"
    @Published var errorBanner: String? = nil

    @Published var activeMemoryMB: Double = 0
    @Published var cacheMemoryMB: Double = 0
    @Published var peakMemoryMB: Double = 0
    @Published var memoryWarningCount: Int = 0
    @Published var pendingApproval: PendingToolApproval? = nil

    weak var memoryStore: MemoryStore? = nil
    weak var documentStore: DocumentStore? = nil

    private var approvalContinuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var container: ModelContainer? = nil
    private var session: ChatSession? = nil
    private var sessionConversationID: UUID? = nil
    private var generationTask: Task<Void, Never>? = nil
    private var loadTask: Task<Void, Never>? = nil
    private var memoryObserver: NSObjectProtocol? = nil

    func attachStores(memory: MemoryStore, documents: DocumentStore) {
        memoryStore = memory
        documentStore = documents
    }

    func resolveApproval(id: UUID, allow: Bool) {
        if pendingApproval?.id == id {
            pendingApproval = nil
        }
        if let cont = approvalContinuations.removeValue(forKey: id) {
            cont.resume(returning: allow)
        }
    }

    private func requestToolApproval(_ approval: PendingToolApproval) async -> Bool {
        await withCheckedContinuation { continuation in
            approvalContinuations[approval.id] = continuation
            pendingApproval = approval
            Haptics.warning()
        }
    }

    private func cancelPendingApprovals() {
        pendingApproval = nil
        let pending = approvalContinuations
        approvalContinuations.removeAll()
        for (_, cont) in pending {
            cont.resume(returning: false)
        }
    }

    private let settingsKey = "locally.settings.v1"
    private let customModelsKey = "locally.customModels.v1"
    private let lastModelKey = "locally.lastModelID.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            var defaults = AppSettings()
            defaults.cacheLimitMB = ModelStorage.deviceRAMGB >= 10 ? 256 : 64
            settings = defaults
        }

        if let data = UserDefaults.standard.data(forKey: customModelsKey),
           let decoded = try? JSONDecoder().decode([ModelSpec].self, from: data) {
            customModels = decoded
        } else {
            customModels = []
        }

        applyMemoryLimit()
        refreshStorageInventory()
        installMemoryWarningObserver()

        // If user already downloaded a model (defaulting to Qwen 3.5 4B), update ready hint.
        if let last = preferredModelID(), isDownloaded(last) {
            let name = spec(for: last)?.name ?? last
            statusText = "\(name) saved on phone — tap to load offline"
        }
    }

    deinit {
        if let observer = memoryObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var allModels: [ModelSpec] {
        ModelCatalog.curated + customModels
    }

    var loadedSpec: ModelSpec? {
        guard let loadedModelID else { return nil }
        return spec(for: loadedModelID)
    }

    var deviceRAMGB: Double {
        ModelStorage.deviceRAMGB
    }

    func spec(for id: String) -> ModelSpec? {
        ModelCatalog.spec(for: id, customModels: customModels)
    }

    func preferredModelID() -> String? {
        if let last = UserDefaults.standard.string(forKey: lastModelKey),
           spec(for: last) != nil {
            return last
        }
        return ModelCatalog.defaultModelID
    }

    func isDownloaded(_ id: String) -> Bool {
        downloadedModelIDs.contains(id)
    }

    func refreshStorageInventory() {
        var found: Set<String> = []
        var sizes: [String: Int64] = [:]
        for model in allModels {
            let bytes = ModelStorage.shared.diskBytes(for: model.id)
            sizes[model.id] = bytes
            if ModelStorage.shared.isDownloaded(model.id) {
                found.insert(model.id)
            }
        }
        downloadedModelIDs = found
        modelDiskBytes = sizes
        totalDiskBytes = ModelStorage.shared.totalModelsBytes()
        refreshMemorySnapshot()
    }

    func refreshMemorySnapshot() {
        let snap = Memory.snapshot()
        activeMemoryMB = Double(snap.activeMemory) / 1_048_576.0
        cacheMemoryMB = Double(snap.cacheMemory) / 1_048_576.0
        peakMemoryMB = Double(snap.peakMemory) / 1_048_576.0
    }

    func applyMemoryLimit() {
        Memory.cacheLimit = max(32, settings.cacheLimitMB) * 1024 * 1024
        refreshMemorySnapshot()
    }

    func purgeMLXCache() {
        Memory.clearCache()
        refreshMemorySnapshot()
        Haptics.light()
    }

    func addCustomModel(repoID: String, isVision: Bool, supportsThinking: Bool) {
        let trimmed = repoID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/"), !allModels.contains(where: { $0.id == trimmed }) else { return }
        let shortName = trimmed.components(separatedBy: "/").last ?? trimmed
        let model = ModelSpec(
            id: trimmed,
            name: shortName,
            family: "Custom",
            subtitle: "Hugging Face MLX repository added manually.",
            sizeGB: 0,
            isVision: isVision,
            supportsThinking: supportsThinking,
            recommendedMinRAMGB: 8,
            recommendedForDefault: false,
            tags: isVision ? ["Custom", "Vision"] : ["Custom", "Text Only"],
            isCustom: true
        )
        customModels.append(model)
        refreshStorageInventory()
    }

    func removeCustomModel(_ id: String) {
        if loadedModelID == id {
            unloadModel()
        }
        try? ModelStorage.shared.deleteModel(id)
        customModels.removeAll { $0.id == id }
        refreshStorageInventory()
    }

    func deleteDownloadedModel(_ id: String) {
        if loadedModelID == id {
            unloadModel()
        }
        do {
            try ModelStorage.shared.deleteModel(id)
            errorBanner = nil
            statusText = "Deleted model weights from phone"
            Haptics.light()
        } catch {
            errorBanner = "Could not delete model: \(error.localizedDescription)"
        }
        refreshStorageInventory()
    }

    func unloadModel() {
        stopGeneration()
        loadTask?.cancel()
        loadTask = nil
        session = nil
        sessionConversationID = nil
        container = nil
        loadedModelID = nil
        loadingModelID = nil
        isBusy = false
        downloadProgress = 0
        Memory.clearCache()
        refreshMemorySnapshot()
        statusText = "Model unloaded — RAM freed"
    }

    func cancelLoad() {
        loadTask?.cancel()
        loadTask = nil
        loadingModelID = nil
        isBusy = false
        downloadProgress = 0
        statusText = "Download cancelled"
        refreshStorageInventory()
    }

    func loadModel(_ model: ModelSpec) {
        if loadedModelID == model.id && container != nil {
            statusText = "\(model.name) ready on device"
            return
        }

        // Prevent two models overlapping in unified RAM.
        unloadModel()
        errorBanner = nil
        isBusy = true
        loadingModelID = model.id
        downloadProgress = 0
        let cached = ModelStorage.shared.isDownloaded(model.id)
        statusText = cached ? "Loading \(model.name) from phone…" : "Downloading \(model.name)…"

        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                self.applyMemoryLimit()
                let cache = HubCache(cacheDirectory: ModelStorage.shared.modelsCacheURL)
                let client = HubClient(cache: cache)
                let downloader = #hubDownloader(client)
                let tokenizerLoader = #huggingFaceTokenizerLoader()
                let config = ModelConfiguration(id: model.id)

                let progressLock = NSLock()
                var lastProgressTime = Date.distantPast
                let progressHandler: @Sendable (Progress) -> Void = { progress in
                    let fraction = min(max(progress.fractionCompleted, 0), 1)
                    let now = Date()
                    progressLock.lock()
                    let shouldEmit = fraction >= 1.0 || now.timeIntervalSince(lastProgressTime) >= 0.12
                    if shouldEmit { lastProgressTime = now }
                    progressLock.unlock()
                    guard shouldEmit else { return }

                    Task { @MainActor [weak self] in
                        guard let self, self.loadingModelID == model.id else { return }
                        self.downloadProgress = fraction
                        let pct = Int(fraction * 100)
                        if cached {
                            self.statusText = "Loading \(model.name)… \(pct)%"
                        } else {
                            self.statusText = "Downloading \(model.name)… \(pct)%"
                        }
                    }
                }

                let loaded: ModelContainer
                if model.isVision {
                    loaded = try await VLMModelFactory.shared.loadContainer(
                        from: downloader,
                        using: tokenizerLoader,
                        configuration: config,
                        progressHandler: progressHandler
                    )
                } else {
                    loaded = try await LLMModelFactory.shared.loadContainer(
                        from: downloader,
                        using: tokenizerLoader,
                        configuration: config,
                        progressHandler: progressHandler
                    )
                }

                try Task.checkCancellation()

                self.container = loaded
                self.loadedModelID = model.id
                self.loadingModelID = nil
                self.downloadProgress = 1.0
                self.isBusy = false
                self.session = nil
                self.sessionConversationID = nil
                UserDefaults.standard.set(model.id, forKey: self.lastModelKey)
                self.refreshStorageInventory()
                self.statusText = "\(model.name) ready • On Device"
                Haptics.success()
            } catch is CancellationError {
                self.loadingModelID = nil
                self.isBusy = false
                self.downloadProgress = 0
                self.statusText = "Load cancelled"
                self.refreshStorageInventory()
            } catch {
                self.container = nil
                self.loadedModelID = nil
                self.loadingModelID = nil
                self.isBusy = false
                self.downloadProgress = 0
                Memory.clearCache()
                self.refreshStorageInventory()
                self.errorBanner = "Load failed for \(model.name): \(error.localizedDescription)"
                self.statusText = "Load failed"
                Haptics.warning()
            }
        }
    }

    func resetSession() {
        session = nil
        sessionConversationID = nil
    }

    func stopGeneration() {
        cancelPendingApprovals()
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
        isBusy = false
    }

    private func effectiveSystemPrompt() -> String {
        var sections: [String] = []
        let base = settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty {
            sections.append(base)
        }
        if settings.enableMemoryTool, let memoryBlock = memoryStore?.systemPromptBlock(), !memoryBlock.isEmpty {
            sections.append(memoryBlock)
        }
        if settings.agentModeEnabled {
            let toolBlock = AgentTools.systemPrompt(for: settings)
            if !toolBlock.isEmpty {
                sections.append(toolBlock)
            }
        }
        return sections.joined(separator: "\n\n")
    }

    private func makeGenerateParameters() -> GenerateParameters {
        GenerateParameters(
            maxTokens: settings.maxTokens,
            maxKVSize: settings.maxKVSize > 0 ? settings.maxKVSize : nil,
            kvBits: settings.kvCacheMode.bits,
            temperature: settings.temperature,
            topP: settings.topP,
            repetitionPenalty: settings.repetitionPenalty > 1.0 ? settings.repetitionPenalty : nil
        )
    }

    private func buildSession(conversationID: UUID, priorMessages: [ChatMessage], model: ModelSpec) -> ChatSession? {
        guard let container else { return nil }
        let history: [Chat.Message] = priorMessages.compactMap { msg in
            let trimmed = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            switch msg.role {
            case .user:
                return .user(trimmed)
            case .assistant:
                return .assistant(trimmed)
            }
        }
        let extraContext: [String: any Sendable]? = model.supportsThinking
            ? ["enable_thinking": settings.enableThinking]
            : nil
        let activeTools = settings.agentModeEnabled ? AgentTools.toolSpecs(for: settings) : []
        let newSession = ChatSession(
            container,
            instructions: effectiveSystemPrompt(),
            history: history,
            generateParameters: makeGenerateParameters(),
            processing: UserInput.Processing(resize: CGSize(width: 768, height: 768)),
            additionalContext: extraContext,
            tools: activeTools.isEmpty ? nil : activeTools
        )
        session = newSession
        sessionConversationID = conversationID
        return newSession
    }

    func sendMessage(
        prompt: String,
        attachedImageData: Data?,
        store: ChatStore
    ) {
        guard !isBusy, let model = loadedSpec else {
            if loadedSpec == nil {
                errorBanner = "Load a model first from the Models picker."
            }
            return
        }

        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrompt.isEmpty || attachedImageData != nil else { return }

        errorBanner = nil
        var savedFiles: [String] = []
        var imageInputs: [UserInput.Image] = []

        if let data = attachedImageData {
            if !model.isVision {
                errorBanner = "\(model.name) is text-only. Switch to Qwen 3.5 4B for photo analysis."
                return
            }
            if let resized = Self.downscaleJPEG(data: data, maxSide: 1024),
               let filename = ModelStorage.shared.saveAttachmentImage(resized) {
                savedFiles.append(filename)
                imageInputs.append(.url(ModelStorage.shared.attachmentURL(for: filename)))
            }
        }

        let displayPrompt = cleanPrompt.isEmpty ? "Describe this image." : cleanPrompt
        let convoID = store.ensureActiveConversation(firstPrompt: displayPrompt, modelID: model.id)
        let priorMessages = store.conversations.first(where: { $0.id == convoID })?.messages ?? []

        // Rebuild session when switching chats or when none exists yet.
        let activeSession: ChatSession?
        if sessionConversationID == convoID, let existing = session {
            activeSession = existing
        } else {
            activeSession = buildSession(conversationID: convoID, priorMessages: priorMessages, model: model)
        }
        guard let activeSession else {
            errorBanner = "Could not initialize chat session."
            return
        }

        let userMessage = ChatMessage(
            role: .user,
            content: displayPrompt,
            imagePaths: savedFiles
        )
        store.appendMessage(userMessage, to: convoID)

        let assistantMessage = ChatMessage(
            role: .assistant,
            content: "",
            reasoning: "",
            modelName: model.name,
            isStreaming: true
        )
        store.appendMessage(assistantMessage, to: convoID)

        isBusy = true
        isGenerating = true
        statusText = "Generating…"
        Haptics.light()

        let startedAt = Date()
        generationTask = Task { [weak self] in
            guard let self else { return }
            var finalDisplayText = ""
            var combinedReasoning = ""
            var toolSteps: [AgentToolStep] = []
            var tokensPerSec: Double? = nil
            var tokenCount: Int = 0
            var nextPrompt: String? = displayPrompt
            var nextToolMessage: Chat.Message? = nil
            var nextImages = imageInputs
            let maxSteps = self.settings.agentModeEnabled ? max(1, self.settings.maxAgentSteps) : 1

            do {
                for stepIndex in 0..<maxSteps {
                    try Task.checkCancellation()
                    var turnRaw = ""
                    var turnTokenCount = 0
                    var nativeToolCalls: [ParsedToolCall] = []
                    var rejectionNote: String? = nil

                    let stream: AsyncThrowingStream<Generation, Error>
                    if let toolMsg = nextToolMessage {
                        stream = activeSession.streamDetails(to: [toolMsg])
                        nextToolMessage = nil
                    } else {
                        stream = activeSession.streamDetails(
                            to: nextPrompt ?? displayPrompt,
                            role: .user,
                            images: nextImages
                        )
                        nextPrompt = nil
                        nextImages = []
                    }

                    for try await event in stream {
                        try Task.checkCancellation()
                        switch event {
                        case .chunk(let chunk):
                            turnRaw += chunk
                        case .info(let info):
                            tokensPerSec = info.tokensPerSecond
                            turnTokenCount = info.generationTokenCount
                        case .toolCall(let nativeCall):
                            nativeToolCalls.append(ParsedToolCall.from(nativeToolCall: nativeCall))
                        case .rejectedToolCall(let rejection):
                            if let recovered = ToolCallParser.extractFirst(from: rejection.rawTextPreview) {
                                nativeToolCalls.append(recovered)
                            } else {
                                let nameHint = rejection.toolName.map { " (\($0))" } ?? ""
                                rejectionNote = "Tool call could not be parsed: \(rejection.reason.rawValue)\(nameHint)."
                            }
                        @unknown default:
                            break
                        }

                        let parsed = ThinkingSplit.split(rawText: turnRaw, existingReasoning: combinedReasoning)
                        let visible = self.settings.agentModeEnabled
                            ? ToolCallParser.stripForDisplay(parsed.content)
                            : parsed.content
                        let display = finalDisplayText.isEmpty || visible.isEmpty
                            ? (visible.isEmpty ? finalDisplayText : visible)
                            : finalDisplayText + "\n\n" + visible

                        store.updateMessage(id: assistantMessage.id, in: convoID) { msg in
                            msg.content = display
                            msg.reasoning = parsed.reasoning
                            msg.toolSteps = toolSteps
                            msg.isStreaming = true
                        }
                    }

                    tokenCount += turnTokenCount
                    let turnParsed = ThinkingSplit.split(rawText: turnRaw, existingReasoning: combinedReasoning)
                    combinedReasoning = turnParsed.reasoning

                    let fallbackToolCall = self.settings.agentModeEnabled
                        ? ToolCallParser.extractFirst(from: turnParsed.content)
                        : nil
                    let toolCall = nativeToolCalls.first ?? fallbackToolCall

                    let cleanTurnText = self.settings.agentModeEnabled
                        ? ToolCallParser.stripForDisplay(turnParsed.content)
                        : turnParsed.content

                    if !cleanTurnText.isEmpty && toolCall == nil {
                        finalDisplayText = finalDisplayText.isEmpty
                            ? cleanTurnText
                            : finalDisplayText + "\n\n" + cleanTurnText
                    }

                    if let note = rejectionNote, toolCall == nil, finalDisplayText.isEmpty {
                        finalDisplayText = note
                    }

                    guard let call = toolCall, stepIndex < maxSteps - 1 else {
                        if toolCall != nil && !cleanTurnText.isEmpty {
                            finalDisplayText = finalDisplayText.isEmpty
                                ? cleanTurnText
                                : finalDisplayText + "\n\n" + cleanTurnText
                        } else if toolCall != nil && finalDisplayText.isEmpty {
                            finalDisplayText = "Reached max agent steps (\(maxSteps)) before finishing."
                        }
                        break
                    }

                    let stepID = UUID()
                    let initialStatus: AgentToolStatus = call.name == "run_shortcut" ? .awaitingApproval : .running
                    let newStep = AgentToolStep(
                        id: stepID,
                        toolName: call.name,
                        summary: call.summary,
                        status: initialStatus,
                        inputJSON: call.rawJSON,
                        output: ""
                    )
                    toolSteps.append(newStep)
                    self.statusText = initialStatus == .awaitingApproval
                        ? "Waiting for permission…"
                        : "\(newStep.displayTitle)…"

                    store.updateMessage(id: assistantMessage.id, in: convoID) { msg in
                        msg.content = finalDisplayText
                        msg.reasoning = combinedReasoning
                        msg.toolSteps = toolSteps
                        msg.isStreaming = true
                    }

                    let result = await AgentTools.execute(
                        call: call,
                        settings: self.settings,
                        memoryStore: self.memoryStore,
                        documentStore: self.documentStore,
                        requestApproval: { [weak self] approval in
                            guard let self else { return false }
                            return await self.requestToolApproval(approval)
                        }
                    )

                    try Task.checkCancellation()

                    if let idx = toolSteps.firstIndex(where: { $0.id == stepID }) {
                        toolSteps[idx].status = result.status
                        toolSteps[idx].output = result.output
                    }

                    store.updateMessage(id: assistantMessage.id, in: convoID) { msg in
                        msg.content = finalDisplayText
                        msg.reasoning = combinedReasoning
                        msg.toolSteps = toolSteps
                        msg.isStreaming = true
                    }
                    store.saveAfterStream()

                    self.statusText = "Thinking…"
                    nextToolMessage = Chat.Message.tool(result.output, id: call.id, name: call.name)
                }

                if finalDisplayText.isEmpty && combinedReasoning.isEmpty && toolSteps.isEmpty {
                    finalDisplayText = "(No text returned by model. Try retrying or toggling Thinking mode.)"
                }

                let elapsed = Date().timeIntervalSince(startedAt)
                store.updateMessage(id: assistantMessage.id, in: convoID) { msg in
                    msg.content = finalDisplayText
                    msg.reasoning = combinedReasoning
                    msg.toolSteps = toolSteps
                    msg.tokensPerSecond = tokensPerSec
                    msg.generationTokens = tokenCount > 0 ? tokenCount : nil
                    msg.elapsedSeconds = elapsed
                    msg.isStreaming = false
                }
                store.saveAfterStream()
                self.statusText = "\(model.name) ready • On Device"
                self.refreshMemorySnapshot()
            } catch is CancellationError {
                self.cancelPendingApprovals()
                let elapsed = Date().timeIntervalSince(startedAt)
                store.updateMessage(id: assistantMessage.id, in: convoID) { msg in
                    msg.content = finalDisplayText
                    msg.reasoning = combinedReasoning
                    msg.toolSteps = toolSteps
                    msg.elapsedSeconds = elapsed
                    msg.isStreaming = false
                }
                store.saveAfterStream()
                self.statusText = "Stopped • \(model.name) ready"
                self.refreshMemorySnapshot()
            } catch {
                self.cancelPendingApprovals()
                store.updateMessage(id: assistantMessage.id, in: convoID) { msg in
                    let prefix = finalDisplayText.isEmpty ? "" : finalDisplayText + "\n\n"
                    msg.content = prefix + "Error: \(error.localizedDescription)"
                    msg.toolSteps = toolSteps
                    msg.isStreaming = false
                }
                store.saveAfterStream()
                self.errorBanner = error.localizedDescription
                self.statusText = "\(model.name) ready • On Device"
                Memory.clearCache()
                self.refreshMemorySnapshot()
            }

            self.isGenerating = false
            self.isBusy = false
            self.generationTask = nil
        }
    }

    func regenerateLast(in store: ChatStore) {
        guard !isBusy,
              let convo = store.activeConversation,
              let lastAssistant = convo.messages.last,
              lastAssistant.role == .assistant else { return }
        // Find matching user prompt before it.
        guard let assistantIdx = convo.messages.firstIndex(where: { $0.id == lastAssistant.id }),
              assistantIdx > 0 else { return }
        let userMsg = convo.messages[assistantIdx - 1]
        guard userMsg.role == .user else { return }
        let savedImgData: Data? = userMsg.imagePaths.first.flatMap {
            try? Data(contentsOf: ModelStorage.shared.attachmentURL(for: $0))
        }
        store.removeTrailingMessages(from: userMsg.id, in: convo.id)
        resetSession()
        sendMessage(prompt: userMsg.content, attachedImageData: savedImgData, store: store)
    }

    private func installMemoryWarningObserver() {
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.memoryWarningCount += 1
                if self.settings.autoClearOnWarning {
                    Memory.clearCache()
                }
                self.refreshMemorySnapshot()
                self.statusText = "Memory warning — cache cleared"
            }
        }
    }

    private static func downscaleJPEG(data: Data, maxSide: CGFloat) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let maxDim = max(size.width, size.height)
        guard maxDim > maxSide else {
            return image.jpegData(compressionQuality: 0.85)
        }
        let scale = maxSide / maxDim
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let scaled = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return scaled.jpegData(compressionQuality: 0.82)
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    private func saveCustomModels() {
        if let data = try? JSONEncoder().encode(customModels) {
            UserDefaults.standard.set(data, forKey: customModelsKey)
        }
    }
}
