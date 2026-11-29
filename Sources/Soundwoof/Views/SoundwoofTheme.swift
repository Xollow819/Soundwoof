import AppKit
import SwiftUI

// The property wrapper is also available with Command Line Tools on macOS 27.
typealias ViewState<Value> = SwiftUI.State<Value>

@ViewBuilder
func presetChoices(_ presets: [MixerPreset], selectedID: String) -> some View {
    if !presets.contains(where: { $0.id == selectedID }) {
        Text("Custom").tag(selectedID)
    }
    ForEach(presets) { preset in
        Text(preset.name).tag(preset.id)
    }
}

/// Visual tokens, formatting helpers, and macOS 26+ Liquid Glass modifiers
/// with native AppKit/SwiftUI fallbacks for macOS 14.2–15.
enum SoundwoofTheme {
    /// Adaptive cyan accent for active audio state and keyboard focus.
    static let accent = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 0.16, green: 0.83, blue: 0.95, alpha: 1.0)
                : NSColor(srgbRed: 0.00, green: 0.49, blue: 0.68, alpha: 1.0)
        }
    )

    static let warning = Color.orange

    static let popoverWidth: CGFloat = 388
    static let cardCornerRadius: CGFloat = 12
    static let controlCornerRadius: CGFloat = 9
}

enum SoundwoofFormat {
    static func percentage(_ value: Double) -> String {
        let clamped = min(max(value, 0), 1)
        return "\(Int((clamped * 100).rounded()))%"
    }

    static func decibels(_ value: Double, includePlus: Bool = true) -> String {
        let rounded = (value * 10).rounded() / 10
        if abs(rounded) < 0.05 {
            return "0.0 dB"
        }
        let prefix = (rounded > 0 && includePlus) ? "+" : ""
        return String(format: "%@%.1f dB", prefix, rounded)
    }

    static func frequency(_ hz: Double) -> String {
        if hz >= 1000 {
            let kHz = hz / 1000
            if abs(kHz.rounded() - kHz) < 0.01 {
                return "\(Int(kHz.rounded())) kHz"
            }
            return String(format: "%.1f kHz", kHz)
        }
        return "\(Int(hz.rounded())) Hz"
    }

    static func shortFrequency(_ hz: Double) -> String {
        if hz >= 1000 {
            let kHz = hz / 1000
            if abs(kHz.rounded() - kHz) < 0.01 {
                return "\(Int(kHz.rounded()))k"
            }
            return String(format: "%.1fk", kHz)
        }
        return "\(Int(hz.rounded()))"
    }

    static func balance(_ value: Double) -> String {
        let clamped = min(max(value, -1), 1)
        let pct = Int((abs(clamped) * 100).rounded())
        if pct < 2 {
            return "Center"
        }
        return clamped < 0 ? "L \(pct)%" : "R \(pct)%"
    }
}

/// Native NSVisualEffectView wrapper used as a material backdrop on macOS 14.2–15
/// and when Liquid Glass is unavailable.
struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .followsWindowActiveState

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

/// Groups sibling Liquid Glass surfaces on macOS 26+ so they morph cleanly.
struct SoundwoofGlassContainer<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

struct SoundwoofGlassSurfaceModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var cornerRadius: CGFloat = SoundwoofTheme.cardCornerRadius
    var tinted: Bool = false
    var interactive: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        if reduceTransparency {
            content
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(
                    shape.strokeBorder(
                        tinted ? SoundwoofTheme.accent.opacity(0.75) : Color.primary.opacity(contrast == .increased ? 0.35 : 0.16),
                        lineWidth: contrast == .increased ? 1.5 : 1
                    )
                )
        } else if #available(macOS 26.0, *) {
            let baseGlass: Glass = tinted
                ? .regular.tint(SoundwoofTheme.accent.opacity(0.22))
                : .regular
            content
                .glassEffect(interactive ? baseGlass.interactive() : baseGlass, in: shape)
        } else {
            content
                .background(
                    VisualEffectBackdrop(material: .hudWindow, blendingMode: .withinWindow)
                        .clipShape(shape)
                )
                .background(
                    tinted ? SoundwoofTheme.accent.opacity(0.10) : Color.clear,
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(
                        tinted ? SoundwoofTheme.accent.opacity(0.45) : Color.primary.opacity(contrast == .increased ? 0.30 : 0.12),
                        lineWidth: 1
                    )
                )
        }
    }
}

struct SoundwoofContentCardModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var cornerRadius: CGFloat = SoundwoofTheme.cardCornerRadius

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let strokeColor = Color.primary.opacity(contrast == .increased ? 0.28 : 0.10)

        content
            .background(
                reduceTransparency
                    ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
                    : AnyShapeStyle(Color(nsColor: .controlBackgroundColor).opacity(0.88)),
                in: shape
            )
            .overlay(
                shape.strokeBorder(strokeColor, lineWidth: contrast == .increased ? 1.25 : 1)
            )
    }
}

struct SoundwoofPopoverBackdropModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(nsColor: .windowBackgroundColor))
        } else if #available(macOS 26.0, *) {
            content
                .background(.regularMaterial)
        } else {
            content
                .background(VisualEffectBackdrop(material: .popover, blendingMode: .behindWindow))
        }
    }
}

struct SoundwoofButtonStyleModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var prominent: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            if prominent {
                content
                    .buttonStyle(.glassProminent)
                    .tint(SoundwoofTheme.accent)
            } else {
                content
                    .buttonStyle(.glass)
            }
        } else {
            if prominent {
                content
                    .buttonStyle(.borderedProminent)
                    .tint(SoundwoofTheme.accent)
            } else {
                content
                    .buttonStyle(.bordered)
            }
        }
    }
}

extension View {
    func soundwoofGlassSurface(
        cornerRadius: CGFloat = SoundwoofTheme.cardCornerRadius,
        tinted: Bool = false,
        interactive: Bool = false
    ) -> some View {
        modifier(
            SoundwoofGlassSurfaceModifier(
                cornerRadius: cornerRadius,
                tinted: tinted,
                interactive: interactive
            )
        )
    }

    func soundwoofContentCard(cornerRadius: CGFloat = SoundwoofTheme.cardCornerRadius) -> some View {
        modifier(SoundwoofContentCardModifier(cornerRadius: cornerRadius))
    }

    func soundwoofPopoverBackdrop() -> some View {
        modifier(SoundwoofPopoverBackdropModifier())
    }

    func soundwoofAdaptiveButton(prominent: Bool = false) -> some View {
        modifier(SoundwoofButtonStyleModifier(prominent: prominent))
    }
}

/// Non-color-only status pill showing an icon + concise text label.
struct SoundwoofStatusPill: View {
    enum Tone {
        case active
        case starting
        case bypassed
        case warning
    }

    var title: String
    var symbol: String
    var tone: Tone

    @Environment(\.colorSchemeContrast) private var contrast

    private var foreground: Color {
        switch tone {
        case .active:
            return SoundwoofTheme.accent
        case .starting:
            return SoundwoofTheme.accent
        case .bypassed:
            return .secondary
        case .warning:
            return SoundwoofTheme.warning
        }
    }

    private var fill: Color {
        switch tone {
        case .active, .starting:
            return SoundwoofTheme.accent.opacity(contrast == .increased ? 0.22 : 0.13)
        case .bypassed:
            return Color.primary.opacity(contrast == .increased ? 0.14 : 0.07)
        case .warning:
            return SoundwoofTheme.warning.opacity(contrast == .increased ? 0.24 : 0.14)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if tone == .starting {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: symbol)
                    .font(.caption2.weight(.semibold))
            }
            Text(title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(fill, in: Capsule())
        .overlay(
            Capsule().strokeBorder(foreground.opacity(contrast == .increased ? 0.6 : 0.25), lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
    }
}
