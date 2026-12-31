import SwiftUI

struct VoiceChatView: View {
    @EnvironmentObject private var engine: InferenceEngine
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss

    @StateObject private var voice = VoiceConversationService()
    @State private var activeAssistantMessageID: UUID? = nil

    private var orbColor: Color {
        switch voice.phase {
        case .listening: return LocallyTheme.accent
        case .thinking: return LocallyTheme.warning
        case .speaking: return LocallyTheme.success
        case .idle: return Color.white.opacity(0.35)
        case .error: return LocallyTheme.danger
        }
    }

    private var orbScale: CGFloat {
        switch voice.phase {
        case .listening: return 1.0 + CGFloat(voice.audioLevel) * 0.28
        case .speaking: return 1.08
        case .thinking: return 0.96
        default: return 1.0
        }
    }

    var body: some View {
        ZStack {
            LocallyTheme.bg.ignoresSafeArea()

            VStack(spacing: 24) {
                HStack {
                    BadgePill(
                        text: engine.loadedSpec?.name ?? "Offline",
                        color: LocallyTheme.success,
                        icon: "waveform"
                    )
                    Spacer()
                    Toggle("Auto-listen", isOn: $voice.autoListen)
                        .labelsHidden()
                    Text("Auto")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textSecondary)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                Spacer()

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [orbColor.opacity(0.45), orbColor.opacity(0.08), .clear],
                                center: .center,
                                startRadius: 16,
                                endRadius: 118
                            )
                        )
                        .frame(width: 236, height: 236)
                        .scaleEffect(orbScale)
                        .animation(.easeOut(duration: 0.16), value: orbScale)

                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 126, height: 126)
                        .overlay(
                            Circle()
                                .strokeBorder(orbColor.opacity(0.75), lineWidth: 1.5)
                        )

                    Image(systemName: orbIcon)
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(spacing: 10) {
                    Text(voice.phase.label)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(LocallyTheme.textPrimary)
                        .multilineTextAlignment(.center)

                    if let last = store.activeMessages.last, last.role == .assistant,
                       let step = last.toolSteps.last, step.status == .running || step.status == .awaitingApproval {
                        BadgePill(
                            text: "\(step.displayTitle) • \(step.summary)",
                            color: LocallyTheme.warning,
                            icon: step.iconName
                        )
                    }

                    if !voice.liveTranscript.isEmpty && (voice.phase == .listening || voice.phase == .thinking) {
                        Text("\"\(voice.liveTranscript)\"")
                            .font(.system(size: 15))
                            .foregroundStyle(LocallyTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 24)
                    } else if !voice.spokenReplyPreview.isEmpty {
                        ScrollView {
                            Text(voice.spokenReplyPreview)
                                .font(.system(size: 15))
                                .foregroundStyle(LocallyTheme.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                        }
                        .frame(maxHeight: 150)
                    }
                }

                if let approval = engine.pendingApproval {
                    VStack(spacing: 10) {
                        Text(approval.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(LocallyTheme.textPrimary)
                        HStack(spacing: 12) {
                            Button("Deny") {
                                engine.resolveApproval(id: approval.id, allow: false)
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(LocallyTheme.textPrimary)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .background(LocallyTheme.surfaceHigh, in: Capsule())

                            Button("Allow") {
                                engine.resolveApproval(id: approval.id, allow: true)
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .background(LocallyTheme.accent, in: Capsule())
                        }
                    }
                    .padding(14)
                    .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(LocallyTheme.warning.opacity(0.45), lineWidth: 0.8)
                    )
                    .padding(.horizontal, 20)
                }

                Spacer()

                HStack(spacing: 24) {
                    Button {
                        if voice.phase == .listening && !voice.liveTranscript.isEmpty {
                            voice.commitCurrentTurn()
                        } else if voice.phase == .listening || voice.phase == .speaking || voice.phase == .thinking {
                            voice.interrupt()
                            engine.stopGeneration()
                        } else {
                            Task { await voice.requestPermissionsAndStart() }
                        }
                        Haptics.medium()
                    } label: {
                        Image(systemName: primaryButtonIcon)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 68, height: 68)
                            .background(primaryButtonColor, in: Circle())
                    }

                    Button {
                        voice.stopSession()
                        engine.stopGeneration()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(LocallyTheme.textPrimary)
                            .frame(width: 56, height: 56)
                            .background(LocallyTheme.surfaceHigh, in: Circle())
                            .overlay(Circle().strokeBorder(LocallyTheme.borderStrong, lineWidth: 0.5))
                    }
                }
                .padding(.bottom, 34)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            voice.onTurnCompleted = { spokenText in
                let prevID = store.activeMessages.last?.id
                activeAssistantMessageID = nil
                engine.sendMessage(prompt: spokenText, attachedImageData: nil, store: store)
                if let last = store.activeMessages.last, last.role == .assistant, last.id != prevID {
                    activeAssistantMessageID = last.id
                } else {
                    voice.phase = .error(engine.errorBanner ?? "Could not start reply.")
                }
            }
            Task {
                await voice.requestPermissionsAndStart()
            }
        }
        .onDisappear {
            voice.stopSession()
            if engine.isGenerating {
                engine.stopGeneration()
            }
        }
        .onChange(of: store.activeMessages.last?.content) { _, newContent in
            guard let last = store.activeMessages.last,
                  last.role == .assistant,
                  last.id == activeAssistantMessageID,
                  let text = newContent else { return }
            if last.isStreaming {
                voice.speakDelta(fullText: text)
            }
        }
        .onChange(of: store.activeMessages.last?.isStreaming) { _, isStreaming in
            guard let last = store.activeMessages.last,
                  last.role == .assistant,
                  last.id == activeAssistantMessageID else { return }
            if isStreaming == false {
                voice.finishAssistantTurn(fullText: last.content)
            }
        }
    }

    private var orbIcon: String {
        switch voice.phase {
        case .listening: return "mic.fill"
        case .thinking: return "sparkles"
        case .speaking: return "waveform"
        case .error: return "exclamationmark.triangle.fill"
        case .idle: return "mic"
        }
    }

    private var primaryButtonIcon: String {
        switch voice.phase {
        case .listening:
            return voice.liveTranscript.isEmpty ? "stop.fill" : "arrow.up"
        case .thinking, .speaking:
            return "stop.fill"
        case .idle, .error:
            return "mic.fill"
        }
    }

    private var primaryButtonColor: Color {
        switch voice.phase {
        case .listening:
            return voice.liveTranscript.isEmpty ? LocallyTheme.danger : LocallyTheme.accent
        case .thinking, .speaking:
            return LocallyTheme.danger
        case .idle, .error:
            return LocallyTheme.accent
        }
    }
}
