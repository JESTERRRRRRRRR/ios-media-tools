import SwiftUI
import UIKit

enum MVTheme {
    // Brand gradients
    static let primaryGradient = LinearGradient(
        colors: [Color(hex: 0x3B82F6), Color(hex: 0x06B6D4)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let deepAccentGradient = LinearGradient(
        colors: [Color(hex: 0x2563EB), Color(hex: 0x0891B2)],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let emeraldGradient = LinearGradient(
        colors: [Color(hex: 0x10B981), Color(hex: 0x059669)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // Adaptive surface tokens
    static let bgDarkTop = Color(hex: 0x080D1B)
    static let bgDarkBottom = Color(hex: 0x0D1528)
    static let bgLightTop = Color(hex: 0xF3F6FC)
    static let bgLightBottom = Color(hex: 0xE8EFFA)

    static func cardBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x131C2E).opacity(0.92) : Color.white.opacity(0.94)
    }

    static func elevatedBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x1A253B) : Color(hex: 0xF1F5FB)
    }

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color(hex: 0x0F172A).opacity(0.08)
    }

    static func subtleText(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x94A3B8) : Color(hex: 0x64748B)
    }

    static let accentBlue = Color(hex: 0x3B82F6)
    static let accentCyan = Color(hex: 0x06B6D4)
    static let success = Color(hex: 0x10B981)
    static let warning = Color(hex: 0xF59E0B)
    static let danger = Color(hex: 0xEF4444)
}

extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

struct AmbientCanvasBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [MVTheme.bgDarkTop, MVTheme.bgDarkBottom]
                    : [MVTheme.bgLightTop, MVTheme.bgLightBottom],
                startPoint: .top,
                endPoint: .bottom
            )

            // Ambient radial aurora lights
            RadialGradient(
                colors: [
                    Color(hex: 0x3B82F6).opacity(colorScheme == .dark ? 0.22 : 0.12),
                    Color.clear
                ],
                center: UnitPoint(x: 0.12, y: 0.04),
                startRadius: 10,
                endRadius: 340
            )

            RadialGradient(
                colors: [
                    Color(hex: 0x06B6D4).opacity(colorScheme == .dark ? 0.16 : 0.09),
                    Color.clear
                ],
                center: UnitPoint(x: 0.92, y: 0.18),
                startRadius: 10,
                endRadius: 320
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 20
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(MVTheme.cardBackground(for: colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.9),
                                        MVTheme.cardBorder(for: colorScheme)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.06),
                        radius: colorScheme == .dark ? 18 : 12,
                        x: 0,
                        y: 8
                    )
            )
    }
}

extension View {
    func mvGlassCard(cornerRadius: CGFloat = 20, padding: CGFloat = 16) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, padding: padding))
    }
}

struct PrimaryGlowButtonStyle: ButtonStyle {
    var isDisabled: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(MVTheme.primaryGradient)
                    .opacity(isDisabled ? 0.45 : (configuration.isPressed ? 0.86 : 1.0))
            )
            .shadow(
                color: Color(hex: 0x3B82F6).opacity(isDisabled ? 0.0 : 0.36),
                radius: configuration.isPressed ? 6 : 14,
                x: 0,
                y: configuration.isPressed ? 2 : 6
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

enum Haptics {
    static func light() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }

    static func medium() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.impactOccurred()
    }

    static func success() {
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.success)
    }

    static func error() {
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.error)
    }
}

enum Formatters {
    static func byteString(_ bytes: Int64?) -> String {
        guard let bytes = bytes, bytes > 0 else { return "" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func speedString(_ bytesPerSec: Double) -> String {
        guard bytesPerSec > 0 else { return "" }
        let kb = bytesPerSec / 1024.0
        if kb < 1024 {
            return String(format: "%.0f KB/s", kb)
        }
        return String(format: "%.1f MB/s", kb / 1024.0)
    }

    static func durationString(_ seconds: Double?) -> String {
        guard let seconds = seconds, seconds.isFinite, seconds > 0 else { return "" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}
