import Foundation

struct MemoryItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var key: String
    var value: String
    var category: String = "general"
    var updatedAt: Date = Date()
}

@MainActor
final class MemoryStore: ObservableObject {
    @Published var items: [MemoryItem] = []

    private let fileURL: URL

    init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("AgentData", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        var mutableDir = dir
        try? mutableDir.setResourceValues(rv)

        fileURL = dir.appendingPathComponent("memory.json")
        load()
    }

    @discardableResult
    func remember(key: String, value: String, category: String = "general") -> MemoryItem {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalCat = cleanCat.isEmpty ? "general" : cleanCat.lowercased()

        let normalized = cleanKey.lowercased()
        if let idx = items.firstIndex(where: { $0.key.lowercased() == normalized }) {
            items[idx].key = cleanKey
            items[idx].value = cleanValue
            items[idx].category = finalCat
            items[idx].updatedAt = Date()
            let updated = items[idx]
            persist()
            return updated
        } else {
            let item = MemoryItem(key: cleanKey, value: cleanValue, category: finalCat, updatedAt: Date())
            items.insert(item, at: 0)
            persist()
            return item
        }
    }

    func recall(query: String, limit: Int = 10) -> [MemoryItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sorted = items.sorted { $0.updatedAt > $1.updatedAt }
        if trimmed.isEmpty {
            return Array(sorted.prefix(limit))
        }
        let tokens = trimmed
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }

        let scored: [(MemoryItem, Int)] = sorted.compactMap { item in
            let hay = "\(item.key) \(item.value) \(item.category)".lowercased()
            var score = 0
            if hay.contains(trimmed) { score += 5 }
            for token in tokens where hay.contains(token) {
                score += 2
            }
            return score > 0 ? (item, score) : nil
        }
        return scored
            .sorted { $0.1 == $1.1 ? $0.0.updatedAt > $1.0.updatedAt : $0.1 > $1.1 }
            .prefix(limit)
            .map { $0.0 }
    }

    @discardableResult
    func forget(query: String) -> Int {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return 0 }
        let before = items.count
        items.removeAll { item in
            item.key.lowercased() == trimmed
                || item.key.lowercased().contains(trimmed)
                || item.value.lowercased().contains(trimmed)
        }
        let removed = before - items.count
        if removed > 0 { persist() }
        return removed
    }

    func delete(id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func clearAll() {
        items.removeAll()
        persist()
    }

    func systemPromptBlock(maxItems: Int = 14, maxChars: Int = 1100) -> String {
        guard !items.isEmpty else { return "" }
        let sorted = items.sorted { $0.updatedAt > $1.updatedAt }
        var lines: [String] = []
        var total = 0
        for item in sorted.prefix(maxItems) {
            let line = "- [\(item.category)] \(item.key): \(item.value)"
            if total + line.count + 1 > maxChars { break }
            lines.append(line)
            total += line.count + 1
        }
        guard !lines.isEmpty else { return "" }
        return "Persistent Memory (facts saved across chats):\n" + lines.joined(separator: "\n")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([MemoryItem].self, from: data) else {
            return
        }
        items = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
