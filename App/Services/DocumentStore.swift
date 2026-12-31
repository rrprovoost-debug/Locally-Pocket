import Foundation
import PDFKit

struct IndexedDocument: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var filename: String
    var byteCount: Int64
    var chunkCount: Int
    var addedAt: Date = Date()
}

struct DocumentChunk: Codable, Equatable {
    var documentID: UUID
    var filename: String
    var label: String
    var text: String
}

private struct DocumentIndexPayload: Codable {
    var documents: [IndexedDocument]
    var chunks: [DocumentChunk]
}

@MainActor
final class DocumentStore: ObservableObject {
    @Published var documents: [IndexedDocument] = []
    @Published var lastImportMessage: String? = nil

    private var chunks: [DocumentChunk] = []
    private let indexURL: URL

    init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("AgentData/DocumentsRAG", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var rv = URLResourceValues()
        rv.isExcludedFromBackup = true
        var mutableDir = dir
        try? mutableDir.setResourceValues(rv)

        indexURL = dir.appendingPathComponent("index.json")
        load()
    }

    var totalChunks: Int {
        chunks.count
    }

    func importFile(from url: URL) throws -> IndexedDocument {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let filename = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        let byteCount = Int64(values?.fileSize ?? 0)
        let ext = url.pathExtension.lowercased()

        let docID = UUID()
        var extractedChunks: [DocumentChunk] = []

        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url) else {
                throw NSError(domain: "DocumentStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not open PDF file."])
            }
            let pageCount = min(pdf.pageCount, 300)
            for pageIndex in 0..<pageCount {
                guard let pageText = pdf.page(at: pageIndex)?.string else { continue }
                let cleaned = Self.normalizeWhitespace(pageText)
                guard !cleaned.isEmpty else { continue }
                let parts = Self.chunkText(cleaned, maxChars: 900, overlap: 120)
                for (subIdx, part) in parts.enumerated() {
                    let label = parts.count > 1
                        ? "p.\(pageIndex + 1).\(subIdx + 1)"
                        : "p.\(pageIndex + 1)"
                    extractedChunks.append(DocumentChunk(
                        documentID: docID,
                        filename: filename,
                        label: label,
                        text: part
                    ))
                }
            }
        } else {
            let data = try Data(contentsOf: url)
            if data.count > 10_000_000 {
                throw NSError(domain: "DocumentStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "File is larger than 10 MB."])
            }
            guard let raw = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else {
                throw NSError(domain: "DocumentStore", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unsupported text encoding."])
            }
            let cleaned = Self.normalizeWhitespace(raw)
            let parts = Self.chunkText(cleaned, maxChars: 900, overlap: 120)
            for (idx, part) in parts.enumerated() {
                extractedChunks.append(DocumentChunk(
                    documentID: docID,
                    filename: filename,
                    label: "chunk \(idx + 1)",
                    text: part
                ))
            }
        }

        guard !extractedChunks.isEmpty else {
            throw NSError(domain: "DocumentStore", code: 4, userInfo: [NSLocalizedDescriptionKey: "No readable text found in \(filename)."])
        }

        // Replace existing doc with same filename if re-imported.
        if let existing = documents.first(where: { $0.filename.lowercased() == filename.lowercased() }) {
            deleteDocument(id: existing.id)
        }

        let record = IndexedDocument(
            id: docID,
            filename: filename,
            byteCount: byteCount,
            chunkCount: extractedChunks.count,
            addedAt: Date()
        )
        documents.insert(record, at: 0)
        chunks.append(contentsOf: extractedChunks)
        persist()
        lastImportMessage = "Indexed \(filename) (\(extractedChunks.count) chunks)"
        return record
    }

    func deleteDocument(id: UUID) {
        documents.removeAll { $0.id == id }
        chunks.removeAll { $0.documentID == id }
        persist()
    }

    func clearAll() {
        documents.removeAll()
        chunks.removeAll()
        persist()
    }

    func listSummary() -> String {
        guard !documents.isEmpty else {
            return "No offline documents indexed yet. Ask the user to import files in Agent → Offline Docs."
        }
        return documents.map { doc in
            "- \(doc.filename) (\(doc.chunkCount) chunks, \(ModelStorage.formatBytes(doc.byteCount)))"
        }.joined(separator: "\n")
    }

    func search(query: String, limit: Int = 4, maxChars: Int = 2200) -> String {
        guard !chunks.isEmpty else {
            return "No offline documents indexed yet. Ask the user to import PDFs or text files in Agent → Offline Docs."
        }

        let lowered = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let terms = Array(Set(
            lowered
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 }
        ))
        guard !terms.isEmpty else {
            return "Please provide a more specific search query."
        }

        let totalDocs = Double(chunks.count)
        var docFreq: [String: Int] = [:]
        for term in terms {
            var count = 0
            for chunk in chunks {
                if chunk.text.lowercased().contains(term) { count += 1 }
            }
            docFreq[term] = count
        }

        var scored: [(DocumentChunk, Double)] = []
        scored.reserveCapacity(chunks.count)

        for chunk in chunks {
            let hay = (chunk.filename + " " + chunk.text).lowercased()
            var score = 0.0
            if lowered.count >= 4 && hay.contains(lowered) {
                score += 6.0
            }
            for term in terms {
                let tf = Self.occurrenceCount(of: term, in: hay)
                if tf > 0 {
                    let df = Double(docFreq[term] ?? 1)
                    let idf = log((totalDocs + 1.0) / (df + 0.5)) + 1.0
                    score += min(Double(tf), 5.0) * idf
                }
            }
            if score > 0 {
                scored.append((chunk, score))
            }
        }

        if scored.isEmpty {
            return "No matching passages found in \(documents.count) indexed document(s) for '\(query)'."
        }

        let top = scored.sorted { $0.1 > $1.1 }.prefix(limit)
        var out: [String] = []
        var used = 0
        for (chunk, _) in top {
            let block = "[\(chunk.filename) • \(chunk.label)]\n\(chunk.text)"
            let clipped = block.count > 750 ? String(block.prefix(750)) + "…" : block
            if used + clipped.count + 2 > maxChars && !out.isEmpty { break }
            out.append(clipped)
            used += clipped.count + 2
        }
        return out.joined(separator: "\n\n")
    }

    private static func occurrenceCount(of term: String, in text: String) -> Int {
        var count = 0
        var searchStart = text.startIndex
        while let range = text.range(of: term, range: searchStart..<text.endIndex) {
            count += 1
            searchStart = range.upperBound
            if count >= 6 { break }
        }
        return count
    }

    private static func normalizeWhitespace(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func chunkText(_ text: String, maxChars: Int, overlap: Int) -> [String] {
        guard !text.isEmpty else { return [] }
        if text.count <= maxChars { return [text] }
        var result: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: maxChars, limitedBy: text.endIndex) ?? text.endIndex
            var sliceEnd = end
            if end < text.endIndex {
                if let nl = text[start..<end].lastIndex(of: "\n"), text.distance(from: start, to: nl) > maxChars / 2 {
                    sliceEnd = nl
                } else if let sp = text[start..<end].lastIndex(of: " "), text.distance(from: start, to: sp) > maxChars / 2 {
                    sliceEnd = sp
                }
            }
            let chunk = String(text[start..<sliceEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { result.append(chunk) }
            if sliceEnd >= text.endIndex { break }
            let backOffset = min(overlap, text.distance(from: start, to: sliceEnd))
            start = text.index(sliceEnd, offsetBy: -backOffset)
            if result.count >= 400 { break }
        }
        return result
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let payload = try? JSONDecoder().decode(DocumentIndexPayload.self, from: data) else {
            return
        }
        documents = payload.documents
        chunks = payload.chunks
    }

    private func persist() {
        let payload = DocumentIndexPayload(documents: documents, chunks: chunks)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
