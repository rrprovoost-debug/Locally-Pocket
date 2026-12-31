import Foundation
import UIKit
import MLXLMCommon

struct ParsedToolCall: Equatable {
    var name: String
    var arguments: [String: Any]
    var rawJSON: String
    var id: String? = nil

    static func == (lhs: ParsedToolCall, rhs: ParsedToolCall) -> Bool {
        lhs.name == rhs.name && lhs.rawJSON == rhs.rawJSON && lhs.id == rhs.id
    }

    static func from(nativeToolCall call: ToolCall) -> ParsedToolCall {
        let args: [String: Any] = call.function.arguments.mapValues { $0.anyValue }
        let json: String
        if JSONSerialization.isValidJSONObject(args),
           let data = try? JSONSerialization.data(withJSONObject: ["name": call.function.name, "arguments": args], options: []),
           let str = String(data: data, encoding: .utf8) {
            json = str
        } else {
            json = "{\"name\":\"\(call.function.name)\"}"
        }
        return ParsedToolCall(name: call.function.name, arguments: args, rawJSON: json, id: call.id)
    }

    func stringArg(_ key: String) -> String {
        if let s = arguments[key] as? String { return s }
        if let n = arguments[key] as? NSNumber { return n.stringValue }
        return ""
    }

    var summary: String {
        switch name {
        case "remember_fact":
            let k = stringArg("key")
            return k.isEmpty ? "Saving note" : k
        case "recall_memory":
            let q = stringArg("query")
            return q.isEmpty ? "All memories" : q
        case "forget_memory":
            return stringArg("query")
        case "web_search":
            return stringArg("query")
        case "fetch_page":
            return stringArg("url")
        case "search_docs":
            return stringArg("query")
        case "list_docs":
            return "Indexed files"
        case "eval_js":
            let code = stringArg("code").replacingOccurrences(of: "\n", with: " ")
            return code.count > 48 ? String(code.prefix(48)) + "…" : code
        case "run_shortcut":
            return stringArg("name")
        default:
            return name
        }
    }
}

struct PendingToolApproval: Identifiable, Equatable {
    var id: UUID = UUID()
    var toolName: String
    var title: String
    var detail: String
}

enum ToolCallParser {
    /// Returns the first complete `<tool_call>...</tool_call>` block found in `text`.
    static func extractFirst(from text: String) -> ParsedToolCall? {
        guard let openRange = text.range(of: "<tool_call>"),
              let closeRange = text.range(of: "</tool_call>", range: openRange.upperBound..<text.endIndex) else {
            return nil
        }
        var inner = String(text[openRange.upperBound..<closeRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip optional fenced code block wrappers that small models occasionally emit.
        if inner.hasPrefix("```") {
            if let firstNewline = inner.firstIndex(of: "\n") {
                inner = String(inner[inner.index(after: firstNewline)...])
            }
            if let endFence = inner.range(of: "```", options: .backwards) {
                inner = String(inner[..<endFence.lowerBound])
            }
            inner = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let data = inner.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = obj["name"] as? String else {
            return nil
        }

        let args: [String: Any]
        if let dict = obj["arguments"] as? [String: Any] {
            args = dict
        } else if let str = obj["arguments"] as? String,
                  let argData = str.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: argData) as? [String: Any] {
            args = dict
        } else {
            args = [:]
        }

        return ParsedToolCall(name: name.trimmingCharacters(in: .whitespacesAndNewlines), arguments: args, rawJSON: inner)
    }

    /// Removes completed and incomplete trailing `<tool_call>` blocks from visible assistant text.
    static func stripForDisplay(_ text: String) -> String {
        var s = text
        while let openRange = s.range(of: "<tool_call>") {
            if let closeRange = s.range(of: "</tool_call>", range: openRange.upperBound..<s.endIndex) {
                s.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
            } else {
                s.removeSubrange(openRange.lowerBound..<s.endIndex)
                break
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum AgentTools {
    private static func makeToolSpec(
        name: String,
        description: String,
        properties: [String: [String: any Sendable]],
        required: [String]
    ) -> ToolSpec {
        let propDict: [String: any Sendable] = properties.mapValues { $0 as any Sendable }
        let params: [String: any Sendable] = [
            "type": "object",
            "properties": propDict,
            "required": required
        ]
        let fn: [String: any Sendable] = [
            "name": name,
            "description": description,
            "parameters": params
        ]
        return [
            "type": "function",
            "function": fn
        ]
    }

    /// Native MLXLMCommon JSON-Schema tool specs so Qwen 3.5's chat template and ToolCallProcessor accept calls.
    static func toolSpecs(for settings: AppSettings) -> [ToolSpec] {
        guard settings.agentModeEnabled else { return [] }
        var specs: [ToolSpec] = []

        if settings.enableMemoryTool {
            specs.append(makeToolSpec(
                name: "remember_fact",
                description: "Save a durable fact, preference, name, or project note across all future chats.",
                properties: [
                    "key": ["type": "string", "description": "Short label for the memory"],
                    "value": ["type": "string", "description": "Fact to remember"],
                    "category": ["type": "string", "description": "preference, profile, project, or general"]
                ],
                required: ["key", "value"]
            ))
            specs.append(makeToolSpec(
                name: "recall_memory",
                description: "Search saved persistent memories by keyword.",
                properties: [
                    "query": ["type": "string", "description": "Keywords to search (empty to list recent)"]
                ],
                required: []
            ))
            specs.append(makeToolSpec(
                name: "forget_memory",
                description: "Delete saved memory entries matching a key or phrase.",
                properties: [
                    "query": ["type": "string", "description": "Key or phrase to delete"]
                ],
                required: ["query"]
            ))
        }

        if settings.enableWebTool {
            specs.append(makeToolSpec(
                name: "web_search",
                description: "Search the live web when online for current events or facts.",
                properties: [
                    "query": ["type": "string", "description": "Search query"]
                ],
                required: ["query"]
            ))
            specs.append(makeToolSpec(
                name: "fetch_page",
                description: "Fetch readable text from an http/https webpage URL.",
                properties: [
                    "url": ["type": "string", "description": "Full https:// or http:// URL"]
                ],
                required: ["url"]
            ))
        }

        if settings.enableDocsTool {
            specs.append(makeToolSpec(
                name: "search_docs",
                description: "Search user-imported offline PDFs, notes, and code files.",
                properties: [
                    "query": ["type": "string", "description": "Search keywords"]
                ],
                required: ["query"]
            ))
            specs.append(makeToolSpec(
                name: "list_docs",
                description: "List all indexed offline documents.",
                properties: [:],
                required: []
            ))
        }

        if settings.enableJSTool {
            specs.append(makeToolSpec(
                name: "eval_js",
                description: "Execute JavaScript deterministically for exact math, compound interest, dates, JSON, or logic (no DOM/network). Use return or console.log.",
                properties: [
                    "code": ["type": "string", "description": "JavaScript code to evaluate"]
                ],
                required: ["code"]
            ))
        }

        if settings.enableShortcutsTool {
            specs.append(makeToolSpec(
                name: "run_shortcut",
                description: "Run an Apple Shortcut by exact name (always asks the user for approval first).",
                properties: [
                    "name": ["type": "string", "description": "Exact Shortcut name"],
                    "input": ["type": "string", "description": "Optional text input"]
                ],
                required: ["name"]
            ))
        }

        return specs
    }

    static func systemPrompt(for settings: AppSettings) -> String {
        guard settings.agentModeEnabled, !toolSpecs(for: settings).isEmpty else { return "" }
        return """
        You have tools available via your native tool-calling interface.
        Guidelines:
        - Call remember_fact when the user shares a lasting preference, name, goal, or asks you to remember something.
        - Call eval_js for non-trivial math, unit conversions, compound interest, dates, or data processing instead of estimating.
        - Call web_search for current events or facts after your training cutoff, and cite URLs in your final answer.
        - Call search_docs when answering questions about the user's imported files.
        - After receiving a tool response, give a clear, concise final answer to the user.
        """
    }

    @MainActor
    static func execute(
        call: ParsedToolCall,
        settings: AppSettings,
        memoryStore: MemoryStore?,
        documentStore: DocumentStore?,
        requestApproval: (PendingToolApproval) async -> Bool
    ) async -> (status: AgentToolStatus, output: String) {
        switch call.name {
        case "remember_fact":
            guard settings.enableMemoryTool, let memoryStore else {
                return (.failed, "Memory tool is disabled.")
            }
            let key = call.stringArg("key")
            let value = call.stringArg("value")
            let category = call.stringArg("category")
            guard !key.isEmpty, !value.isEmpty else {
                return (.failed, "Both 'key' and 'value' are required for remember_fact.")
            }
            let saved = memoryStore.remember(key: key, value: value, category: category)
            return (.completed, "Saved memory [\(saved.category)] \(saved.key): \(saved.value)")

        case "recall_memory":
            guard settings.enableMemoryTool, let memoryStore else {
                return (.failed, "Memory tool is disabled.")
            }
            let query = call.stringArg("query")
            let found = memoryStore.recall(query: query)
            if found.isEmpty {
                return (.completed, query.isEmpty ? "No saved memories yet." : "No memories matched '\(query)'.")
            }
            let lines = found.map { "- [\($0.category)] \($0.key): \($0.value)" }
            return (.completed, lines.joined(separator: "\n"))

        case "forget_memory":
            guard settings.enableMemoryTool, let memoryStore else {
                return (.failed, "Memory tool is disabled.")
            }
            let query = call.stringArg("query")
            let removed = memoryStore.forget(query: query)
            return (.completed, removed > 0 ? "Removed \(removed) matching memory entry/entries." : "No matching memory found for '\(query)'.")

        case "web_search":
            guard settings.enableWebTool else {
                return (.failed, "Web search tool is disabled.")
            }
            let query = call.stringArg("query")
            let result = await WebToolService.webSearch(query: query)
            return (.completed, result)

        case "fetch_page":
            guard settings.enableWebTool else {
                return (.failed, "Web fetch tool is disabled.")
            }
            let url = call.stringArg("url")
            let result = await WebToolService.fetchPage(urlString: url)
            return (.completed, result)

        case "search_docs":
            guard settings.enableDocsTool, let documentStore else {
                return (.failed, "Offline Docs tool is disabled.")
            }
            let query = call.stringArg("query")
            return (.completed, documentStore.search(query: query))

        case "list_docs":
            guard settings.enableDocsTool, let documentStore else {
                return (.failed, "Offline Docs tool is disabled.")
            }
            return (.completed, documentStore.listSummary())

        case "eval_js":
            guard settings.enableJSTool else {
                return (.failed, "JavaScript/Math tool is disabled.")
            }
            let code = call.stringArg("code")
            let result = await JSEvaluator.evaluate(code)
            let isErr = result.hasPrefix("Error:")
            return (isErr ? .failed : .completed, result)

        case "run_shortcut":
            guard settings.enableShortcutsTool else {
                return (.failed, "Shortcuts tool is disabled.")
            }
            let name = call.stringArg("name").trimmingCharacters(in: .whitespacesAndNewlines)
            let input = call.stringArg("input")
            guard !name.isEmpty else {
                return (.failed, "Shortcut 'name' is required.")
            }
            let detail = input.isEmpty
                ? "Run Apple Shortcut \"\(name)\""
                : "Run Apple Shortcut \"\(name)\" with input:\n\(String(input.prefix(240)))"
            let approval = PendingToolApproval(
                toolName: "run_shortcut",
                title: "Allow Shortcut \"\(name)\"?",
                detail: detail
            )
            let allowed = await requestApproval(approval)
            guard allowed else {
                return (.cancelled, "User denied running Shortcut '\(name)'.")
            }
            let opened = await openShortcut(name: name, input: input)
            return opened
                ? (.completed, "Opened Apple Shortcut '\(name)'.")
                : (.failed, "Could not launch Shortcuts app for '\(name)'.")

        default:
            return (.failed, "Unknown tool '\(call.name)'.")
        }
    }

    @MainActor
    private static func openShortcut(name: String, input: String) async -> Bool {
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        var items = [URLQueryItem(name: "name", value: name)]
        if !input.isEmpty {
            items.append(URLQueryItem(name: "input", value: "text"))
            items.append(URLQueryItem(name: "text", value: input))
        }
        components.queryItems = items
        guard let url = components.url else { return false }
        return await withCheckedContinuation { continuation in
            UIApplication.shared.open(url, options: [:]) { success in
                continuation.resume(returning: success)
            }
        }
    }
}
