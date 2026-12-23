import SwiftUI
import UIKit

enum XSTheme {
    static let primaryGradient = LinearGradient(
        colors: [Color(hex: 0xFF6B4A), Color(hex: 0xEC4899), Color(hex: 0x8B5CF6)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let coralRoseGradient = LinearGradient(
        colors: [Color(hex: 0xFF6B4A), Color(hex: 0xEC4899)],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let gifBadgeGradient = LinearGradient(
        colors: [Color(hex: 0xEC4899), Color(hex: 0x8B5CF6)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let bgDarkTop = Color(hex: 0x0D0B14)
    static let bgDarkBottom = Color(hex: 0x171122)
    static let bgLightTop = Color(hex: 0xFAF7FA)
    static let bgLightBottom = Color(hex: 0xF3ECF6)

    static let accentCoral = Color(hex: 0xFF6B4A)
    static let accentRose = Color(hex: 0xEC4899)
    static let accentViolet = Color(hex: 0x8B5CF6)
    static let success = Color(hex: 0x10B981)
    static let danger = Color(hex: 0xEF4444)

    static func cardBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x1A1526).opacity(0.92) : Color.white.opacity(0.95)
    }

    static func elevatedBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x241D34) : Color(hex: 0xF6F2F8)
    }

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color(hex: 0x1F1630).opacity(0.08)
    }

    static func subtleText(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xA89DBB) : Color(hex: 0x6B627B)
    }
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

struct XSnapAmbientBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [XSTheme.bgDarkTop, XSTheme.bgDarkBottom]
                    : [XSTheme.bgLightTop, XSTheme.bgLightBottom],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [
                    XSTheme.accentCoral.opacity(colorScheme == .dark ? 0.20 : 0.11),
                    Color.clear
                ],
                center: UnitPoint(x: 0.14, y: 0.05),
                startRadius: 10,
                endRadius: 320
            )

            RadialGradient(
                colors: [
                    XSTheme.accentViolet.opacity(colorScheme == .dark ? 0.22 : 0.10),
                    Color.clear
                ],
                center: UnitPoint(x: 0.88, y: 0.16),
                startRadius: 10,
                endRadius: 340
            )
        }
        .ignoresSafeArea()
    }
}

struct XSnapGlassCard: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 20
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(XSTheme.cardBackground(for: colorScheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        colorScheme == .dark ? Color.white.opacity(0.15) : Color.white.opacity(0.92),
                                        XSTheme.cardBorder(for: colorScheme)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.06),
                        radius: colorScheme == .dark ? 18 : 12,
                        x: 0,
                        y: 8
                    )
            )
    }
}

extension View {
    func xsGlassCard(cornerRadius: CGFloat = 20, padding: CGFloat = 16) -> some View {
        modifier(XSnapGlassCard(cornerRadius: cornerRadius, padding: padding))
    }
}

struct XSnapPrimaryButtonStyle: ButtonStyle {
    var isDisabled: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(XSTheme.primaryGradient)
                    .opacity(isDisabled ? 0.45 : (configuration.isPressed ? 0.85 : 1.0))
            )
            .shadow(
                color: XSTheme.accentRose.opacity(isDisabled ? 0 : 0.38),
                radius: configuration.isPressed ? 6 : 15,
                x: 0,
                y: configuration.isPressed ? 2 : 6
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

enum XSHaptics {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

enum XSFormatters {
    static func byteString(_ bytes: Int64?) -> String {
        guard let bytes = bytes, bytes > 0 else { return "" }
        let fmt = ByteCountFormatter()
        fmt.allowedUnits = [.useKB, .useMB]
        fmt.countStyle = .file
        return fmt.string(fromByteCount: bytes)
    }
}
