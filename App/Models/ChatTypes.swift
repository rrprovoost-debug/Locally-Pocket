import Foundation

enum MessageRole: String, Codable {
    case user
    case assistant
}

struct ChatMessage: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var role: MessageRole
    var content: String
    var reasoning: String = ""
    var imagePaths: [String] = []
    var createdAt: Date = Date()
    var modelName: String? = nil
    var tokensPerSecond: Double? = nil
    var generationTokens: Int? = nil
    var elapsedSeconds: Double? = nil
    var isStreaming: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, role, content, reasoning, imagePaths, createdAt
        case modelName, tokensPerSecond, generationTokens, elapsedSeconds
    }

    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        reasoning: String = "",
        imagePaths: [String] = [],
        createdAt: Date = Date(),
        modelName: String? = nil,
        tokensPerSecond: Double? = nil,
        generationTokens: Int? = nil,
        elapsedSeconds: Double? = nil,
        isStreaming: Bool = false
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.imagePaths = imagePaths
        self.createdAt = createdAt
        self.modelName = modelName
        self.tokensPerSecond = tokensPerSecond
        self.generationTokens = generationTokens
        self.elapsedSeconds = elapsedSeconds
        self.isStreaming = isStreaming
    }
}

struct Conversation: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var messages: [ChatMessage]
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var isPinned: Bool = false
    var modelID: String? = nil

    static func titleFrom(_ text: String) -> String {
        let cleaned = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        if cleaned.isEmpty { return "New Chat" }
        return cleaned.count > 48 ? String(cleaned.prefix(48)) + "…" : cleaned
    }
}

struct SystemPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: String
    let prompt: String

    static let all: [SystemPreset] = [
        SystemPreset(
            id: "default",
            name: "Locally",
            icon: "sparkles",
            prompt: "You are a helpful, direct AI assistant running privately on the user's iPhone. Give clear, concise answers with well-structured markdown."
        ),
        SystemPreset(
            id: "coder",
            name: "Coder",
            icon: "chevron.left.forwardslash.chevron.right",
            prompt: "You are an expert coding assistant running offline on iPhone. Return complete, working code inside fenced code blocks with a language tag. For apps, games, or interactive tools, produce one self-contained HTML file with inline CSS and JavaScript and zero external links or CDNs. Keep explanations short."
        ),
        SystemPreset(
            id: "concise",
            name: "Concise",
            icon: "bolt.fill",
            prompt: "Respond briefly and directly. Prefer short paragraphs or bullet points. Skip filler."
        ),
        SystemPreset(
            id: "vision",
            name: "Analyst",
            icon: "eye",
            prompt: "You analyze images and text carefully and accurately. Describe only what is actually visible, note uncertainties clearly, and answer in crisp structured bullets."
        ),
    ]
}

enum KVCacheMode: String, Codable, CaseIterable, Identifiable {
    case off = "Off (Full)"
    case q8 = "8-bit"
    case q4 = "4-bit"

    var id: String { rawValue }

    var bits: Int? {
        switch self {
        case .off: return nil
        case .q8: return 8
        case .q4: return 4
        }
    }
}

enum CacheLimitPreset: Int, Codable, CaseIterable, Identifiable {
    case mb128 = 128
    case mb256 = 256
    case mb512 = 512
    case mb1024 = 1024

    var id: Int { rawValue }

    var label: String {
        rawValue >= 1024 ? "\(rawValue / 1024) GB" : "\(rawValue) MB"
    }

    var bytes: Int {
        rawValue * 1024 * 1024
    }
}

struct AppSettings: Codable, Equatable {
    var temperature: Float = 0.7
    var topP: Float = 0.9
    var maxTokens: Int = 1024
    var repetitionPenalty: Float = 1.05
    var kvCacheMode: KVCacheMode = .q8
    var maxKVSize: Int = 4096
    var enableThinking: Bool = true
    var autoCollapseThinking: Bool = true
    var showStatsFooter: Bool = true
    var systemPresetID: String = "default"
    var systemPrompt: String = SystemPreset.all[0].prompt
    var cacheLimitMB: Int = 256
    var autoClearOnWarning: Bool = true
}

enum ThinkingSplit {
    static func split(rawText: String, existingReasoning: String) -> (content: String, reasoning: String) {
        var reasoning = existingReasoning
        var text = rawText

        while let start = text.range(of: "<think>") {
            if let end = text.range(of: "</think>", range: start.upperBound..<text.endIndex) {
                let thought = String(text[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !thought.isEmpty {
                    reasoning = reasoning.isEmpty ? thought : reasoning + "\n" + thought
                }
                text.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                let thought = String(text[start.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !thought.isEmpty {
                    reasoning = reasoning.isEmpty ? thought : reasoning + "\n" + thought
                }
                text.removeSubrange(start.lowerBound..<text.endIndex)
                break
            }
        }

        return (text.trimmingCharacters(in: .newlines), reasoning)
    }
}

struct ReplySegment: Identifiable {
    let id: Int
    let language: String? // nil == prose/markdown
    let body: String
}

enum MarkdownSegmenter {
    static func segments(of text: String) -> [ReplySegment] {
        var result: [ReplySegment] = []
        let parts = text.components(separatedBy: "```")
        for (index, part) in parts.enumerated() {
            if index % 2 == 0 {
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    result.append(ReplySegment(id: index, language: nil, body: trimmed))
                }
            } else {
                let split = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                let lang = split.first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
                let code = split.count > 1 ? String(split[1]) : ""
                result.append(ReplySegment(id: index, language: lang, body: code))
            }
        }
        return result
    }

    static func runnableHTML(language: String, code: String) -> String? {
        let csp = """
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data: blob:">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        """
        switch language {
        case "html", "htm":
            return csp + code
        case "js", "javascript":
            let data = (try? JSONEncoder().encode(code)) ?? Data("\"\"".utf8)
            let literal = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "</", with: "<\\/")
            return """
            \(csp)
            <style>
              body { margin: 0; padding: 16px; background: #0e0e12; color: #f2f2f7; font: 14px/1.5 ui-monospace, Menlo, monospace; }
              pre { white-space: pre-wrap; word-break: break-word; margin: 0; }
            </style>
            <pre id="out"></pre>
            <script>
              const out = document.getElementById("out");
              const write = (...args) => { out.textContent += args.map(a => typeof a === "object" ? JSON.stringify(a, null, 2) : String(a)).join(" ") + "\\n"; };
              console.log = write;
              console.error = (...a) => write("ERROR:", ...a);
              try { (0, eval)(\(literal)); } catch (e) { write("ERROR:", e.message || e); }
            </script>
            """
        default:
            return nil
        }
    }
}
