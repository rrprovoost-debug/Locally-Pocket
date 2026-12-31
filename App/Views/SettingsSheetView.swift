import SwiftUI

struct SettingsSheetView: View {
    @EnvironmentObject private var engine: InferenceEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("System Prompt") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SystemPreset.all) { preset in
                                let selected = engine.settings.systemPresetID == preset.id
                                Button {
                                    engine.settings.systemPresetID = preset.id
                                    engine.settings.systemPrompt = preset.prompt
                                    engine.resetSession()
                                    Haptics.light()
                                } label: {
                                    Label(preset.name, systemImage: preset.icon)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(selected ? .white : LocallyTheme.textSecondary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(
                                            selected ? LocallyTheme.accent : LocallyTheme.surfaceHigh,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    TextEditor(text: $engine.settings.systemPrompt)
                        .frame(minHeight: 88)
                        .font(.system(size: 14))
                        .onChange(of: engine.settings.systemPrompt) { _, _ in
                            engine.resetSession()
                        }
                }

                Section("Agent & Tools") {
                    Toggle("Agent Mode (Tool Loop)", isOn: $engine.settings.agentModeEnabled)
                        .onChange(of: engine.settings.agentModeEnabled) { _, _ in
                            engine.resetSession()
                        }
                    LabeledContent("Skills") {
                        Text("Memory, Web, Docs, JS, Shortcuts")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Manage", value: "Tap ⚡ in header")
                }

                Section("Thinking & Display") {
                    Toggle("Enable Thinking (Qwen 3.5)", isOn: $engine.settings.enableThinking)
                        .onChange(of: engine.settings.enableThinking) { _, _ in
                            engine.resetSession()
                        }
                    Toggle("Auto-collapse Thought Process", isOn: $engine.settings.autoCollapseThinking)
                    Toggle("Show Speed (tok/s) Footer", isOn: $engine.settings.showStatsFooter)
                }

                Section("Generation Parameters") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Temperature")
                            Spacer()
                            Text(String(format: "%.2f", engine.settings.temperature))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $engine.settings.temperature, in: 0.0...1.5, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Top-P")
                            Spacer()
                            Text(String(format: "%.2f", engine.settings.topP))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $engine.settings.topP, in: 0.1...1.0, step: 0.05)
                    }

                    Stepper("Max Output Tokens: \(engine.settings.maxTokens)", value: $engine.settings.maxTokens, in: 256...4096, step: 256)

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Repetition Penalty")
                            Spacer()
                            Text(String(format: "%.2f", engine.settings.repetitionPenalty))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $engine.settings.repetitionPenalty, in: 1.0...1.3, step: 0.01)
                    }
                }

                Section {
                    Picker("KV Cache Quantization", selection: $engine.settings.kvCacheMode) {
                        ForEach(KVCacheMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .onChange(of: engine.settings.kvCacheMode) { _, _ in
                        engine.resetSession()
                    }

                    Picker("Max Context Window", selection: $engine.settings.maxKVSize) {
                        Text("2,048 tokens").tag(2048)
                        Text("4,096 tokens").tag(4096)
                        Text("8,192 tokens").tag(8192)
                        Text("16,384 tokens").tag(16384)
                        Text("Unlimited").tag(0)
                    }
                    .onChange(of: engine.settings.maxKVSize) { _, _ in
                        engine.resetSession()
                    }

                    Picker("MLX Buffer Cache Limit", selection: $engine.settings.cacheLimitMB) {
                        ForEach(CacheLimitPreset.allCases) { preset in
                            Text(preset.label).tag(preset.rawValue)
                        }
                    }
                    .onChange(of: engine.settings.cacheLimitMB) { _, _ in
                        engine.applyMemoryLimit()
                    }

                    Toggle("Auto-clear cache on memory warning", isOn: $engine.settings.autoClearOnWarning)

                    LabeledContent("Active / Peak MLX RAM") {
                        Text(String(format: "%.0f / %.0f MB", engine.activeMemoryMB, engine.peakMemoryMB))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    if engine.memoryWarningCount > 0 {
                        LabeledContent("Memory warnings handled") {
                            Text("\(engine.memoryWarningCount)")
                                .foregroundStyle(LocallyTheme.warning)
                        }
                    }

                    Button("Clear MLX Buffer Cache") {
                        engine.purgeMLXCache()
                    }
                } header: {
                    Text("Memory Guard (Anti-Crash)")
                } footer: {
                    Text("8-bit KV cache + a 256 MB Metal buffer limit keeps Qwen 3.5 4B rock-solid on iPhone 17 Pro while leaving room for iOS.")
                }

                Section("Privacy") {
                    LabeledContent("Execution", value: "100% On-Device (MLX)")
                    LabeledContent("Cloud / Telemetry", value: "None (optional Web tool)")
                    LabeledContent("Model Storage", value: "Local • No iCloud Backup")
                }
            }
            .scrollContentBackground(.hidden)
            .background(LocallyTheme.bg)
            .navigationTitle("Settings")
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
            .onAppear {
                engine.refreshMemorySnapshot()
            }
        }
        .preferredColorScheme(.dark)
    }
}
