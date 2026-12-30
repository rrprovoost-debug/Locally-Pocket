import Foundation

@MainActor
final class ChatStore: ObservableObject {
    @Published var conversations: [Conversation] = []
    @Published var activeConversationID: UUID? = nil

    private let fileURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        fileURL = docs.appendingPathComponent("locally_chats.json")
        load()
    }

    var activeConversation: Conversation? {
        guard let id = activeConversationID else { return nil }
        return conversations.first { $0.id == id }
    }

    var activeMessages: [ChatMessage] {
        activeConversation?.messages ?? []
    }

    var sortedConversations: [Conversation] {
        conversations.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    func startNewChat(modelID: String?) {
        activeConversationID = nil
        _ = modelID
    }

    @discardableResult
    func ensureActiveConversation(firstPrompt: String, modelID: String?) -> UUID {
        if let id = activeConversationID, conversations.contains(where: { $0.id == id }) {
            return id
        }
        let convo = Conversation(
            title: Conversation.titleFrom(firstPrompt),
            messages: [],
            modelID: modelID
        )
        conversations.insert(convo, at: 0)
        activeConversationID = convo.id
        persist()
        return convo.id
    }

    func appendMessage(_ message: ChatMessage, to conversationID: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].messages.append(message)
        conversations[idx].updatedAt = Date()
        if conversations[idx].messages.count == 1 && message.role == .user {
            conversations[idx].title = Conversation.titleFrom(message.content)
        }
        persist()
    }

    func updateMessage(id messageID: UUID, in conversationID: UUID, mutate: (inout ChatMessage) -> Void) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let mIdx = conversations[cIdx].messages.firstIndex(where: { $0.id == messageID }) else { return }
        mutate(&conversations[cIdx].messages[mIdx])
        conversations[cIdx].updatedAt = Date()
    }

    func saveAfterStream() {
        persist()
    }

    func removeTrailingMessages(from messageID: UUID, in conversationID: UUID) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let mIdx = conversations[cIdx].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[cIdx].messages.removeSubrange(mIdx...)
        conversations[cIdx].updatedAt = Date()
        persist()
    }

    func selectConversation(_ id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        activeConversationID = id
    }

    func togglePin(_ id: UUID) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].isPinned.toggle()
        persist()
    }

    func rename(_ id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].title = trimmed
        conversations[idx].updatedAt = Date()
        persist()
    }

    func delete(_ id: UUID) {
        if let convo = conversations.first(where: { $0.id == id }) {
            for msg in convo.messages {
                for file in msg.imagePaths {
                    let url = ModelStorage.shared.attachmentURL(for: file)
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        conversations.removeAll { $0.id == id }
        if activeConversationID == id {
            activeConversationID = sortedConversations.first?.id
        }
        persist()
    }

    func exportMarkdown(_ conversation: Conversation) -> String {
        var lines: [String] = ["# \(conversation.title)", ""]
        for msg in conversation.messages {
            let label = msg.role == .user ? "## You" : "## \(msg.modelName ?? "Assistant")"
            lines.append(label)
            if !msg.reasoning.isEmpty {
                lines.append("<details><summary>Thinking</summary>\n\n\(msg.reasoning)\n\n</details>\n")
            }
            lines.append(msg.content)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Conversation].self, from: data) else {
            return
        }
        conversations = decoded
        activeConversationID = sortedConversations.first?.id
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(conversations) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
