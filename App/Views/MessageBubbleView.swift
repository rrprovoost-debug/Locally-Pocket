import SwiftUI
import WebKit

struct MessageBubbleView: View {
    let message: ChatMessage
    let autoCollapseThinking: Bool
    let showStatsFooter: Bool
    let isLastAssistant: Bool
    let onRegenerate: (() -> Void)?

    @State private var showThinking: Bool = false
    @State private var copiedAll: Bool = false

    var body: some View {
        if message.role == .user {
            userBubble
        } else {
            assistantBubble
        }
    }

    private var userBubble: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !message.imagePaths.isEmpty {
                HStack(spacing: 8) {
                    ForEach(message.imagePaths, id: \.self) { filename in
                        AttachmentThumbnail(filename: filename)
                    }
                }
            }
            Text(message.content)
                .font(.system(size: 16))
                .foregroundStyle(LocallyTheme.textPrimary)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(LocallyTheme.userBubble, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
    }

    private var assistantBubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.reasoning.isEmpty {
                thinkingDisclosure
            }

            if !message.toolSteps.isEmpty {
                VStack(spacing: 6) {
                    ForEach(message.toolSteps) { step in
                        ToolStepCard(step: step)
                    }
                }
            }

            if message.content.isEmpty && message.isStreaming && message.reasoning.isEmpty && message.toolSteps.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(LocallyTheme.accent)
                    Text("Thinking locally…")
                        .font(.system(size: 14))
                        .foregroundStyle(LocallyTheme.textSecondary)
                }
                .padding(.vertical, 4)
            } else if !message.content.isEmpty {
                let segments = MarkdownSegmenter.segments(of: message.content)
                ForEach(segments) { segment in
                    if let lang = segment.language {
                        CodeBlockCard(language: lang, code: segment.body, canRun: !message.isStreaming)
                    } else {
                        MarkdownProseView(text: segment.body)
                    }
                }
            }

            if !message.isStreaming && (!message.content.isEmpty || !message.reasoning.isEmpty || !message.toolSteps.isEmpty) {
                footerBar
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            showThinking = !autoCollapseThinking
        }
    }

    private var thinkingDisclosure: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    showThinking.toggle()
                }
                Haptics.light()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: message.isStreaming && message.content.isEmpty ? "brain.head.profile" : "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LocallyTheme.accent)
                    Text(message.isStreaming && message.content.isEmpty ? "Reasoning…" : "Thought Process")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textSecondary)
                    Spacer(minLength: 4)
                    Image(systemName: showThinking ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textMuted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
            .buttonStyle(.plain)

            if showThinking {
                Text(message.reasoning)
                    .font(.system(size: 13))
                    .foregroundStyle(LocallyTheme.textSecondary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            }
        }
        .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LocallyTheme.border, lineWidth: 0.5)
        )
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            Button {
                UIPasteboard.general.string = message.content
                copiedAll = true
                Haptics.light()
                Task {
                    try? await Task.sleep(for: .seconds(1.4))
                    copiedAll = false
                }
            } label: {
                Label(copiedAll ? "Copied" : "Copy", systemImage: copiedAll ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(copiedAll ? LocallyTheme.success : LocallyTheme.textMuted)
            }
            .buttonStyle(.plain)

            if isLastAssistant, let onRegenerate {
                Button(action: onRegenerate) {
                    Label("Retry", systemImage: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LocallyTheme.textMuted)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 4)

            if showStatsFooter {
                HStack(spacing: 6) {
                    if let tps = message.tokensPerSecond, tps > 0 {
                        Text(String(format: "%.1f tok/s", tps))
                    }
                    if let count = message.generationTokens, count > 0 {
                        Text("• \(count) tok")
                    }
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(LocallyTheme.textMuted)
            }
        }
        .padding(.top, 2)
    }
}

private struct ToolStepCard: View {
    let step: AgentToolStep
    @State private var expanded = false

    private var accentColor: Color {
        switch step.status {
        case .running: return LocallyTheme.accent
        case .awaitingApproval: return LocallyTheme.warning
        case .completed: return LocallyTheme.success
        case .failed: return LocallyTheme.danger
        case .cancelled: return LocallyTheme.textMuted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    expanded.toggle()
                }
                Haptics.light()
            } label: {
                HStack(spacing: 8) {
                    if step.status == .running {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(LocallyTheme.accent)
                    } else {
                        Image(systemName: statusIcon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }

                    Image(systemName: step.iconName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textSecondary)

                    Text(step.displayTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textPrimary)

                    if !step.summary.isEmpty {
                        Text(step.summary)
                            .font(.system(size: 12))
                            .foregroundStyle(LocallyTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(LocallyTheme.textMuted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    if !step.inputJSON.isEmpty {
                        Text("Input: \(step.inputJSON)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(LocallyTheme.textMuted)
                            .textSelection(.enabled)
                    }
                    if !step.output.isEmpty {
                        Text(step.output)
                            .font(.system(size: 12))
                            .foregroundStyle(LocallyTheme.textSecondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
        }
        .background(LocallyTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.5)
        )
    }

    private var statusIcon: String {
        switch step.status {
        case .running: return "ellipsis.circle"
        case .awaitingApproval: return "hand.raised.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle.fill"
        }
    }
}

private struct AttachmentThumbnail: View {
    let filename: String

    var body: some View {
        let url = ModelStorage.shared.attachmentURL(for: filename)
        if let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 120, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(LocallyTheme.borderStrong, lineWidth: 0.5)
                )
        }
    }
}

private struct MarkdownProseView: View {
    let text: String

    var body: some View {
        if let attributed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
                .font(.system(size: 16))
                .lineSpacing(3)
                .foregroundStyle(LocallyTheme.textPrimary)
                .textSelection(.enabled)
        } else {
            Text(text)
                .font(.system(size: 16))
                .lineSpacing(3)
                .foregroundStyle(LocallyTheme.textPrimary)
                .textSelection(.enabled)
        }
    }
}

struct CodeBlockCard: View {
    let language: String
    let code: String
    let canRun: Bool

    @State private var copied = false
    @State private var showRunner = false

    private var runnablePage: String? {
        guard canRun else { return nil }
        return MarkdownSegmenter.runnableHTML(language: language, code: code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(LocallyTheme.textSecondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Haptics.light()
                    Task {
                        try? await Task.sleep(for: .seconds(1.2))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(copied ? LocallyTheme.success : LocallyTheme.textSecondary)
                }
                .buttonStyle(.plain)

                ShareLink(item: code) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(LocallyTheme.textSecondary)
                }

                if runnablePage != nil {
                    Button {
                        showRunner = true
                        Haptics.medium()
                    } label: {
                        Label("Run", systemImage: "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(LocallyTheme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.04))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Color(white: 0.92))
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(LocallyTheme.codeBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LocallyTheme.borderStrong, lineWidth: 0.5)
        )
        .sheet(isPresented: $showRunner) {
            NavigationStack {
                SandboxedWebView(html: runnablePage ?? "")
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Live Preview")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showRunner = false }
                        }
                    }
            }
        }
    }
}

struct SandboxedWebView: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = UIColor(LocallyTheme.bg)
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            // Allow only initial inline HTML/about:blank so generated code stays 100% offline.
            if let scheme = navigationAction.request.url?.scheme?.lowercased(),
               scheme == "about" || scheme == "data" || scheme == "blob" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}
