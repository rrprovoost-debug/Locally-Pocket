import Foundation

enum ModelFit: String {
    case great = "Great Fit"
    case fast = "Ultra Fast"
    case tight = "Tight Fit"
    case custom = "Custom"
}

struct ModelSpec: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var name: String
    var family: String
    var subtitle: String
    var sizeGB: Double
    var isVision: Bool
    var supportsThinking: Bool
    var recommendedMinRAMGB: Int
    var recommendedForDefault: Bool
    var tags: [String]
    var isCustom: Bool = false

    func fit(forDeviceRAMGB ramGB: Double) -> ModelFit {
        if isCustom { return .custom }
        if sizeGB <= 1.0 { return .fast }
        let safeThreshold = ramGB >= 10 ? 4.2 : 2.3
        return sizeGB <= safeThreshold ? .great : .tight
    }

    var formattedApproxSize: String {
        if sizeGB <= 0 { return "Size unknown" }
        if sizeGB < 1.0 {
            return String(format: "%.0f MB", sizeGB * 1024)
        }
        return String(format: "%.1f GB", sizeGB)
    }
}

enum ModelCatalog {
    static let defaultModelID = "mlx-community/Qwen3.5-4B-MLX-4bit"

    static let curated: [ModelSpec] = [
        ModelSpec(
            id: "mlx-community/Qwen3.5-4B-MLX-4bit",
            name: "Qwen 3.5 4B",
            family: "Qwen",
            subtitle: "Best all-around local brain. Vision, thinking, and coding on iPhone 17 Pro.",
            sizeGB: 2.9,
            isVision: true,
            supportsThinking: true,
            recommendedMinRAMGB: 8,
            recommendedForDefault: true,
            tags: ["Recommended", "Vision", "Thinking", "Code"]
        ),
        ModelSpec(
            id: "mlx-community/Qwen3.5-2B-MLX-4bit",
            name: "Qwen 3.5 2B",
            family: "Qwen",
            subtitle: "Quick everyday chat and photo Q&A with very low battery draw.",
            sizeGB: 1.6,
            isVision: true,
            supportsThinking: true,
            recommendedMinRAMGB: 6,
            recommendedForDefault: false,
            tags: ["Vision", "Thinking", "Fast"]
        ),
        ModelSpec(
            id: "mlx-community/Qwen3.5-0.8B-MLX-4bit",
            name: "Qwen 3.5 0.8B",
            family: "Qwen",
            subtitle: "Instant replies and tiny footprint. Great quick helper offline.",
            sizeGB: 0.6,
            isVision: true,
            supportsThinking: true,
            recommendedMinRAMGB: 4,
            recommendedForDefault: false,
            tags: ["Vision", "Tiny", "Instant"]
        ),
        ModelSpec(
            id: "mlx-community/Qwen2.5-Coder-3B-Instruct-4bit",
            name: "Qwen 2.5 Coder 3B",
            family: "Qwen",
            subtitle: "Dedicated coding assistant for HTML, JS, Python, and Swift.",
            sizeGB: 1.9,
            isVision: false,
            supportsThinking: false,
            recommendedMinRAMGB: 6,
            recommendedForDefault: false,
            tags: ["Code", "Text Only"]
        ),
        ModelSpec(
            id: "mlx-community/Llama-3.2-1B-Instruct-4bit",
            name: "Llama 3.2 1B",
            family: "Meta",
            subtitle: "Classic ultra-fast text chat for short offline tasks.",
            sizeGB: 0.7,
            isVision: false,
            supportsThinking: false,
            recommendedMinRAMGB: 4,
            recommendedForDefault: false,
            tags: ["Text Only", "Fast"]
        ),
        ModelSpec(
            id: "mlx-community/Qwen3.5-9B-MLX-4bit",
            name: "Qwen 3.5 9B",
            family: "Qwen",
            subtitle: "Heavyweight reasoning and vision. Requires Increased Memory Limit on 12 GB RAM.",
            sizeGB: 5.6,
            isVision: true,
            supportsThinking: true,
            recommendedMinRAMGB: 12,
            recommendedForDefault: false,
            tags: ["Vision", "Thinking", "12 GB+"]
        ),
    ]

    static func spec(for id: String, customModels: [ModelSpec]) -> ModelSpec? {
        curated.first { $0.id == id } ?? customModels.first { $0.id == id }
    }
}
