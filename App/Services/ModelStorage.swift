import Foundation

final class ModelStorage {
    static let shared = ModelStorage()

    let modelsCacheURL: URL
    let attachmentsURL: URL
    private let fm = FileManager.default

    private init() {
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        modelsCacheURL = appSupport.appendingPathComponent("ModelsCache", isDirectory: true)
        attachmentsURL = appSupport.appendingPathComponent("Attachments", isDirectory: true)
        prepareDirectories()
    }

    private func prepareDirectories() {
        for url in [modelsCacheURL, attachmentsURL] {
            if !fm.fileExists(atPath: url.path) {
                try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            }
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            var mutableURL = url
            try? mutableURL.setResourceValues(resourceValues)
        }
        // Mirror cache path for any underlying Hugging Face utilities reading the environment.
        setenv("HF_HUB_CACHE", modelsCacheURL.path, 1)
    }

    /// Python/Swift Hugging Face Hub cache folder convention: `models--org--name`
    func repoDirectory(for modelID: String) -> URL {
        let sanitized = modelID.replacingOccurrences(of: "/", with: "--")
        return modelsCacheURL.appendingPathComponent("models--\(sanitized)", isDirectory: true)
    }

    func legacyRepoDirectory(for modelID: String) -> URL {
        modelsCacheURL.appendingPathComponent(modelID, isDirectory: true)
    }

    /// Returns candidate directories where this model might live inside `ModelsCache`.
    private func candidateDirectories(for modelID: String) -> [URL] {
        [repoDirectory(for: modelID), legacyRepoDirectory(for: modelID)]
    }

    func isDownloaded(_ modelID: String) -> Bool {
        for dir in candidateDirectories(for: modelID) {
            if hasWeights(in: dir) { return true }
        }
        return false
    }

    private func hasWeights(in dir: URL) -> Bool {
        guard fm.fileExists(atPath: dir.path),
              let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return false
        }
        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            if ext == "safetensors" {
                let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if size > 1_000_000 { return true }
            }
        }
        return false
    }

    func diskBytes(for modelID: String) -> Int64 {
        var total: Int64 = 0
        for dir in candidateDirectories(for: modelID) {
            total += directorySize(at: dir)
        }
        return total
    }

    func totalModelsBytes() -> Int64 {
        directorySize(at: modelsCacheURL)
    }

    private func directorySize(at url: URL) -> Int64 {
        guard fm.fileExists(atPath: url.path),
              let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    func deleteModel(_ modelID: String) throws {
        for dir in candidateDirectories(for: modelID) {
            if fm.fileExists(atPath: dir.path) {
                try fm.removeItem(at: dir)
            }
        }
    }

    func saveAttachmentImage(_ data: Data) -> String? {
        let filename = "\(UUID().uuidString).jpg"
        let url = attachmentsURL.appendingPathComponent(filename)
        do {
            try data.write(to: url, options: .atomic)
            return filename
        } catch {
            return nil
        }
    }

    func attachmentURL(for filename: String) -> URL {
        attachmentsURL.appendingPathComponent(filename)
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static var deviceRAMGB: Double {
        Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    }
}
