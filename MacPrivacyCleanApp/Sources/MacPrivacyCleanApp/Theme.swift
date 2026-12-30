import SwiftUI

/// Window backdrop: soft vertical gradient with two blurred colored glows for depth.
struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.10, green: 0.11, blue: 0.15), Color(red: 0.06, green: 0.07, blue: 0.10)]
                    : [Color(red: 0.95, green: 0.96, blue: 0.99), Color(red: 0.89, green: 0.92, blue: 0.97)],
                startPoint: .top,
                endPoint: .bottom
            )
            Circle()
                .fill(Color.blue.opacity(scheme == .dark ? 0.22 : 0.16))
                .frame(width: 420, height: 420)
                .blur(radius: 90)
                .offset(x: -260, y: -240)
            Circle()
                .fill(Color.purple.opacity(scheme == .dark ? 0.16 : 0.10))
                .frame(width: 380, height: 380)
                .blur(radius: 100)
                .offset(x: 280, y: 260)
        }
        .ignoresSafeArea()
    }
}

/// Frosted-glass card: material fill, top-lit gradient rim, and layered shadows.
struct GlassCard: ViewModifier {
    var selected: Bool = false
    var cornerRadius: CGFloat = 16
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                ZStack {
                    shape.fill(.regularMaterial)
                    // Soft top highlight gives a lit-from-above feel.
                    shape.fill(
                        LinearGradient(
                            colors: [Color.white.opacity(scheme == .dark ? 0.07 : 0.55), Color.white.opacity(0)],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    if selected {
                        shape.fill(Color.accentColor.opacity(0.07))
                    }
                }
            )
            .overlay(
                shape.strokeBorder(
                    selected
                        ? AnyShapeStyle(LinearGradient(
                            colors: [Color.accentColor.opacity(0.95), Color.accentColor.opacity(0.35)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(LinearGradient(
                            colors: [Color.white.opacity(scheme == .dark ? 0.22 : 0.9), Color.black.opacity(scheme == .dark ? 0.35 : 0.08)],
                            startPoint: .top, endPoint: .bottom)),
                    lineWidth: selected ? 1.5 : 1
                )
            )
            .clipShape(shape)
            .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.10), radius: 14, x: 0, y: 8)
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.06), radius: 2, x: 0, y: 1)
            .shadow(color: selected ? Color.accentColor.opacity(0.28) : .clear, radius: 18, x: 0, y: 0)
    }
}

extension View {
    func glassCard(selected: Bool = false, cornerRadius: CGFloat = 16) -> some View {
        modifier(GlassCard(selected: selected, cornerRadius: cornerRadius))
    }

    /// Translucent bar (header / footer) with a hairline highlight.
    func glassBar() -> some View {
        background(.ultraThinMaterial)
    }
}

/// Glossy gradient button with inner highlight, colored glow and press feedback.
struct GlossyButtonStyle: ButtonStyle {
    var tint: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                ZStack {
                    shape.fill(LinearGradient(
                        colors: [tint.opacity(0.95), tint.opacity(0.70)],
                        startPoint: .top, endPoint: .bottom))
                    shape.fill(LinearGradient(
                        colors: [Color.white.opacity(0.38), Color.white.opacity(0)],
                        startPoint: .top, endPoint: .center))
                }
            )
            .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
            .shadow(color: tint.opacity(isEnabled ? 0.45 : 0), radius: configuration.isPressed ? 3 : 10, x: 0, y: configuration.isPressed ? 1 : 5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Subtle frosted secondary button.
struct GlassButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(shape.fill(.regularMaterial))
            .overlay(shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(scheme == .dark ? 0.25 : 0.9), Color.black.opacity(0.12)],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: 1))
            .shadow(color: .black.opacity(configuration.isPressed ? 0.04 : 0.12), radius: configuration.isPressed ? 1 : 5, x: 0, y: configuration.isPressed ? 0 : 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Glossy badge used for the header logo.
struct GlossyBadge: View {
    let symbol: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 0.35, green: 0.62, blue: 1.0), Color(red: 0.16, green: 0.32, blue: 0.90)],
                    startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color.white.opacity(0.45), Color.white.opacity(0)],
                    startPoint: .top, endPoint: .center))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.4), lineWidth: 1)
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        }
        .frame(width: 48, height: 48)
        .shadow(color: Color.blue.opacity(0.45), radius: 12, x: 0, y: 6)
    }
}
