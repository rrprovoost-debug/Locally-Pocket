import SwiftUI
import UIKit

enum LocallyTheme {
    static let bg = Color(red: 0.043, green: 0.043, blue: 0.059)         // #0B0B0F
    static let surface = Color(red: 0.082, green: 0.082, blue: 0.106)    // #15151B
    static let surfaceHigh = Color(red: 0.118, green: 0.118, blue: 0.153) // #1E1E27
    static let codeBg = Color(red: 0.031, green: 0.031, blue: 0.043)     // #08080B
    static let border = Color.white.opacity(0.08)
    static let borderStrong = Color.white.opacity(0.14)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.62)
    static let textMuted = Color.white.opacity(0.42)
    static let accent = Color(red: 0.27, green: 0.54, blue: 1.0)         // #458AFF
    static let userBubble = Color(red: 0.16, green: 0.30, blue: 0.56)
    static let success = Color(red: 0.20, green: 0.80, blue: 0.50)
    static let warning = Color(red: 0.96, green: 0.68, blue: 0.22)
    static let danger = Color(red: 0.96, green: 0.32, blue: 0.34)
}

enum Haptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

struct BadgePill: View {
    let text: String
    var color: Color = LocallyTheme.accent
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.5))
    }
}
