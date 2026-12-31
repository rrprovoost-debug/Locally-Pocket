import SwiftUI
import UniformTypeIdentifiers

struct AgentSheetView: View {
    @EnvironmentObject private var engine: InferenceEngine
    @EnvironmentObject private var memoryStore: MemoryStore
    @EnvironmentObject private var documentStore: DocumentStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: AgentTab = .skills
    @State private var showAddMemory = false
    @State private var newKey = ""
    @State private var newValue = ""
    @State private var newCategory = "preference"
    @State private var showDocImporter = false
    @State private var docError: String? = nil

    enum AgentTab: String, CaseIterable, Identifiable {
        case skills = "Skills"
        case memory = "Memory"
        case docs = "Docs"
        var id: String { rawValue }
    }

    private let allowedDocTypes: [UTType] = [
        .pdf, .plainText, .json, .commaSeparatedText, .html, .sourceCode, .xml
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $selectedTab) {
                    ForEach(AgentTab.allCases) { tab in
                        Text(tabLabel(tab)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                switch selectedTab {
                case .skills:
                    skillsForm
                case .memory:
                    memoryList
                case .docs:
                    docsList
                }
            }
            .background(LocallyTheme.bg)
            .navigationTitle("Agent & Memory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        engine.resetSession()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showAddMemory) {
                addMemorySheet
            }
            .fileImporter(
                isPresented: $showDocImporter,
                allowedContentTypes: allowedDocTypes,
                allowsMultipleSelection: true
            ) { result in
                handleDocImport(result)
            }
            .alert("Import Error", isPresented: Binding(
                get: { docError != nil },
                set: { if !$0 { docError = nil } }
            )) {
                Button("OK", role: .cancel) { docError = nil }
            } message: {
                Text(docError ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    private func tabLabel(_ tab: AgentTab) -> String {
        switch tab {
        case .skills: return "Skills"
        case .memory: return memoryStore.items.isEmpty ? "Memory" : "Memory (\(memoryStore.items.count))"
        case .docs: return documentStore.documents.isEmpty ? "Docs" : "Docs (\(documentStore.documents.count))"
        }
    }

    private var skillsForm: some View {
        Form {
            Section {
                Toggle("Agent Mode (Tool Loop)", isOn: $engine.settings.agentModeEnabled)
                    .onChange(of: engine.settings.agentModeEnabled) { _, _ in
                        engine.resetSession()
                    }
                if engine.settings.agentModeEnabled {
                    Stepper(
                        "Max Steps per Turn: \(engine.settings.maxAgentSteps)",
                        value: $engine.settings.maxAgentSteps,
                        in: 2...6
                    )
                }
            } footer: {
                Text("When enabled, Qwen 3.5 can call tools automatically in a loop (remembering facts, searching docs/web, running JS math, or asking permission to run Shortcuts).")
            }

            Section("Tier 1 Skills") {
                Toggle(isOn: $engine.settings.enableMemoryTool) {
                    Label("Persistent Memory", systemImage: "brain.head.profile")
                }
                .onChange(of: engine.settings.enableMemoryTool) { _, _ in engine.resetSession() }

                Toggle(isOn: $engine.settings.enableWebTool) {
                    Label("Live Web Search & Reader", systemImage: "magnifyingglass")
                }
                .onChange(of: engine.settings.enableWebTool) { _, _ in engine.resetSession() }

                Toggle(isOn: $engine.settings.enableDocsTool) {
                    Label("Offline PDF & Docs Search", systemImage: "doc.text.magnifyingglass")
                }
                .onChange(of: engine.settings.enableDocsTool) { _, _ in engine.resetSession() }

                Toggle(isOn: $engine.settings.enableJSTool) {
                    Label("JS / Math Runner (In-Process)", systemImage: "function")
                }
                .onChange(of: engine.settings.enableJSTool) { _, _ in engine.resetSession() }

                Toggle(isOn: $engine.settings.enableShortcutsTool) {
                    Label("Apple Shortcuts (Always Asks)", systemImage: "play.square.stack.fill")
                }
                .onChange(of: engine.settings.enableShortcutsTool) { _, _ in engine.resetSession() }
            }

            Section("Quick Status") {
                LabeledContent("Saved Memories", value: "\(memoryStore.items.count)")
                LabeledContent("Indexed Documents", value: "\(documentStore.documents.count) (\(documentStore.totalChunks) chunks)")
                LabeledContent("Shortcuts Safety", value: "Requires Allow / Deny")
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var memoryList: some View {
        List {
            Section {
                Button {
                    newKey = ""
                    newValue = ""
                    newCategory = "preference"
                    showAddMemory = true
                } label: {
                    Label("Add Memory Manually", systemImage: "plus.circle.fill")
                        .foregroundStyle(LocallyTheme.accent)
                        .fontWeight(.semibold)
                }
            }

            if memoryStore.items.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No memories saved yet")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(LocallyTheme.textPrimary)
                        Text("Tell Locally \"Remember that I prefer concise answers\" or add entries above. Memories stay on your iPhone and persist across every chat.")
                            .font(.system(size: 13))
                            .foregroundStyle(LocallyTheme.textSecondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                Section("Saved on Device") {
                    ForEach(memoryStore.items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(item.key)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(LocallyTheme.textPrimary)
                                Spacer()
                                BadgePill(text: item.category, color: LocallyTheme.accent)
                            }
                            Text(item.value)
                                .font(.system(size: 13))
                                .foregroundStyle(LocallyTheme.textSecondary)
                        }
                        .padding(.vertical, 3)
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { memoryStore.items[$0].id }
                        ids.forEach { memoryStore.delete(id: $0) }
                        engine.resetSession()
                    }
                }

                Section {
                    Button("Clear All Memories", role: .destructive) {
                        memoryStore.clearAll()
                        engine.resetSession()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var docsList: some View {
        List {
            Section {
                Button {
                    showDocImporter = true
                } label: {
                    Label("Import PDF, Text, MD, or Code", systemImage: "doc.badge.plus")
                        .foregroundStyle(LocallyTheme.accent)
                        .fontWeight(.semibold)
                }
                if let msg = documentStore.lastImportMessage {
                    Text(msg)
                        .font(.system(size: 12))
                        .foregroundStyle(LocallyTheme.success)
                }
            } footer: {
                Text("Documents are chunked and searched 100% offline on your iPhone (no cloud upload, no iCloud backup).")
            }

            if documentStore.documents.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No offline documents indexed")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(LocallyTheme.textPrimary)
                        Text("Import PDFs, notes, Markdown, CSV, or code files so the agent can search and quote them offline.")
                            .font(.system(size: 13))
                            .foregroundStyle(LocallyTheme.textSecondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                Section("Indexed Offline (\(documentStore.totalChunks) chunks)") {
                    ForEach(documentStore.documents) { doc in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(doc.filename)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LocallyTheme.textPrimary)
                            Text("\(doc.chunkCount) chunks • \(ModelStorage.formatBytes(doc.byteCount))")
                                .font(.system(size: 12))
                                .foregroundStyle(LocallyTheme.textSecondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { documentStore.documents[$0].id }
                        ids.forEach { documentStore.deleteDocument(id: $0) }
                    }
                }

                Section {
                    Button("Clear All Documents", role: .destructive) {
                        documentStore.clearAll()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var addMemorySheet: some View {
        NavigationStack {
            Form {
                Section("Memory Entry") {
                    TextField("Key (e.g. Preferred language)", text: $newKey)
                    TextField("Value (e.g. Python & Swift)", text: $newValue, axis: .vertical)
                        .lineLimit(2...5)
                    Picker("Category", selection: $newCategory) {
                        Text("Preference").tag("preference")
                        Text("Profile").tag("profile")
                        Text("Project").tag("project")
                        Text("General").tag("general")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LocallyTheme.bg)
            .navigationTitle("Add Memory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { showAddMemory = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        memoryStore.remember(key: newKey, value: newValue, category: newCategory)
                        engine.resetSession()
                        Haptics.success()
                        showAddMemory = false
                    }
                    .fontWeight(.semibold)
                    .disabled(
                        newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func handleDocImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                do {
                    _ = try documentStore.importFile(from: url)
                    Haptics.success()
                } catch {
                    docError = error.localizedDescription
                    Haptics.warning()
                }
            }
        case .failure(let error):
            docError = error.localizedDescription
            Haptics.warning()
        }
    }
}
