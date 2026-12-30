import SwiftUI

struct ModelsSheetView: View {
    @EnvironmentObject private var engine: InferenceEngine
    @Environment(\.dismiss) private var dismiss

    @State private var modelPendingDelete: ModelSpec? = nil
    @State private var showCustomSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    deviceMemoryCard

                    VStack(alignment: .leading, spacing: 10) {
                        Text("ON-DEVICE MODELS")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(LocallyTheme.textMuted)
                            .tracking(0.8)
                            .padding(.horizontal, 4)

                        ForEach(engine.allModels) { model in
                            modelCard(model)
                        }
                    }

                    Button {
                        showCustomSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill")
                            Text("Add Custom Hugging Face MLX Model")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(LocallyTheme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(LocallyTheme.border, lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .background(LocallyTheme.bg)
            .navigationTitle("Models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        engine.refreshStorageInventory()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                engine.refreshStorageInventory()
            }
            .alert(
                "Delete from phone?",
                isPresented: Binding(
                    get: { modelPendingDelete != nil },
                    set: { if !$0 { modelPendingDelete = nil } }
                ),
                presenting: modelPendingDelete
            ) { model in
                Button("Delete", role: .destructive) {
                    engine.deleteDownloadedModel(model.id)
                }
                Button("Cancel", role: .cancel) {}
            } message: { model in
                Text("This removes \(model.name) weights from local storage. You can re-download anytime over Wi-Fi.")
            }
            .sheet(isPresented: $showCustomSheet) {
                AddCustomModelSheet { repoID, isVision, supportsThinking in
                    engine.addCustomModel(repoID: repoID, isVision: isVision, supportsThinking: supportsThinking)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var deviceMemoryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("iPhone Memory & Storage")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textPrimary)
                    Text(String(format: "%.1f GB unified RAM • Models excluded from iCloud backup", engine.deviceRAMGB))
                        .font(.system(size: 12))
                        .foregroundStyle(LocallyTheme.textSecondary)
                }
                Spacer()
                if engine.loadedModelID != nil {
                    Button("Unload") {
                        engine.unloadModel()
                        Haptics.light()
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LocallyTheme.warning)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(LocallyTheme.warning.opacity(0.14), in: Capsule())
                }
            }

            HStack(spacing: 10) {
                metricBox(title: "Saved Models", value: ModelStorage.formatBytes(engine.totalDiskBytes))
                metricBox(title: "MLX Active", value: String(format: "%.0f MB", engine.activeMemoryMB))
                metricBox(title: "MLX Cache", value: String(format: "%.0f MB", engine.cacheMemoryMB))
            }

            if engine.cacheMemoryMB > 10 {
                Button {
                    engine.purgeMLXCache()
                } label: {
                    Label("Clear GPU Buffer Cache", systemImage: "trash.slash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LocallyTheme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LocallyTheme.borderStrong, lineWidth: 0.5)
        )
    }

    private func metricBox(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(LocallyTheme.textMuted)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(LocallyTheme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(LocallyTheme.surfaceHigh, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func modelCard(_ model: ModelSpec) -> some View {
        let isLoaded = engine.loadedModelID == model.id
        let isLoading = engine.loadingModelID == model.id
        let isDownloaded = engine.isDownloaded(model.id)
        let bytesOnDisk = engine.modelDiskBytes[model.id] ?? 0
        let fit = model.fit(forDeviceRAMGB: engine.deviceRAMGB)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.name)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(LocallyTheme.textPrimary)
                        fitBadge(fit)
                    }
                    Text(model.subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(LocallyTheme.textSecondary)
                }
                Spacer(minLength: 4)
                Text(bytesOnDisk > 1_000_000 ? ModelStorage.formatBytes(bytesOnDisk) : model.formattedApproxSize)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isDownloaded ? LocallyTheme.success : LocallyTheme.textMuted)
            }

            HStack(spacing: 6) {
                if model.isVision {
                    BadgePill(text: "Vision", color: .purple, icon: "eye")
                }
                if model.supportsThinking {
                    BadgePill(text: "Thinking", color: .cyan, icon: "brain")
                }
                if isDownloaded {
                    BadgePill(text: "On Phone", color: LocallyTheme.success, icon: "internaldrive")
                }
                Spacer()
            }

            if isLoading {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: engine.downloadProgress)
                        .tint(LocallyTheme.accent)
                    HStack {
                        Text(engine.statusText)
                            .font(.system(size: 12))
                            .foregroundStyle(LocallyTheme.textSecondary)
                        Spacer()
                        Button("Cancel") {
                            engine.cancelLoad()
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LocallyTheme.danger)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    if isLoaded {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Active")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LocallyTheme.success)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(LocallyTheme.success.opacity(0.14), in: Capsule())
                    } else {
                        Button {
                            engine.loadModel(model)
                            Haptics.medium()
                        } label: {
                            Text(isDownloaded ? "Load Offline" : "Download & Load")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(LocallyTheme.accent, in: Capsule())
                        }
                        .disabled(engine.isBusy)
                    }

                    Spacer()

                    if isDownloaded {
                        Button {
                            modelPendingDelete = model
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(LocallyTheme.danger)
                                .frame(width: 36, height: 36)
                                .background(LocallyTheme.danger.opacity(0.12), in: Circle())
                        }
                    } else if model.isCustom {
                        Button {
                            engine.removeCustomModel(model.id)
                        } label: {
                            Image(systemName: "minus.circle")
                                .font(.system(size: 16))
                                .foregroundStyle(LocallyTheme.textMuted)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            isLoaded ? LocallyTheme.surfaceHigh : LocallyTheme.surface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isLoaded ? LocallyTheme.accent.opacity(0.6) : LocallyTheme.border, lineWidth: isLoaded ? 1.2 : 0.5)
        )
    }

    private func fitBadge(_ fit: ModelFit) -> some View {
        let color: Color
        switch fit {
        case .great: color = LocallyTheme.success
        case .fast: color = LocallyTheme.accent
        case .tight: color = LocallyTheme.warning
        case .custom: color = .purple
        }
        return BadgePill(text: fit.rawValue, color: color)
    }
}

private struct AddCustomModelSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var repoID = "mlx-community/"
    @State private var isVision = false
    @State private var supportsThinking = false

    let onAdd: (String, Bool, Bool) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Hugging Face MLX Repository") {
                    TextField("mlx-community/Model-Name-4bit", text: $repoID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Capabilities") {
                    Toggle("Supports Vision (images)", isOn: $isVision)
                    Toggle("Supports Thinking Mode", isOn: $supportsThinking)
                }
                Section {
                    Text("Use 4-bit MLX repositories for best speed and memory safety on iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Custom Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add") {
                        onAdd(repoID, isVision, supportsThinking)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!repoID.contains("/") || repoID.hasSuffix("/"))
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
