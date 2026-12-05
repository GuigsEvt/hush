import AppKit
import SwiftUI

/// Visual language shared by every screen: app icon colours, glass surfaces, a soft lift on hover.
enum DS {
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    /// Radii from 6 to 14 pt, as on the website.
    enum Radius {
        static let control: CGFloat = 6
        static let button: CGFloat = 8
        static let card: CGFloat = 12
        static let tile: CGFloat = 14
    }

    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.78)
}

/// Colour tokens taken from the app icon: near-black body, warm white to lavender "h", lime dot.
/// Dark first; the light variants keep the same roles.
enum Palette {
    static let background = dynamic(dark: 0x0E0D10, light: 0xF7F5F2)
    static let surface = dynamic(dark: 0x17161A, light: 0xFFFFFF)
    static let surfaceHover = dynamic(dark: 0x211F25, light: 0xEFECE8)
    /// The icon's lime dot, as a fill (primary button, progress, live state). Text on it uses `onAccent`.
    static let accent = Color(hex: 0xD4F56A)
    static let onAccent = Color(hex: 0x0E0D10)
    /// The accent as text, icon or thin mark: lime on dark, deep olive on light (lime on white is unreadable).
    static let accentText = dynamic(dark: 0xD4F56A, light: 0x4D6600)
    /// Lavender from the foot of the icon's "h", for secondary marks.
    static let lavender = dynamic(dark: 0xCFC6DE, light: 0x6E6385)
    /// The icon's "h": warm white to lavender.
    static let brand = LinearGradient(colors: [Color(hex: 0xFFFDF9), Color(hex: 0xD2C8DF)], startPoint: .top, endPoint: .bottom)
    static let text = dynamic(dark: 0xF7F3EE, light: 0x141216)
    static let body = dynamic(dark: 0xA7A2AD, light: 0x57525C)
    static let muted = Color(hex: 0x78737E)
    static let success = Color(hex: 0x10B981)
    static let destructive = Color(hex: 0xEF4444)
    static let warning = Color(hex: 0xF59E0B)
    /// White at 8 % on dark, black at 8 % on light.
    static let border = Color(nsColor: NSColor(name: nil) {
        isDark($0) ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.08)
    })

    private static func isDark(_ a: NSAppearance) -> Bool { a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    private static func dynamic(dark: UInt32, light: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { isDark($0) ? NSColor(hex: dark) : NSColor(hex: light) })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

// MARK: - Glass

/// Glass surface: Liquid Glass on macOS 26+, a material with a light rim and soft shadow before.
struct GlassSurface: ViewModifier {
    var radius: CGFloat
    var interactive: Bool
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let lifted = interactive && hovering
        Group {
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular, in: shape)
            } else {
                content
                    .background(shape.fill(.ultraThinMaterial))
                    .background(shape.fill(Palette.surface.opacity(0.55)))
            }
        }
        .overlay(shape.strokeBorder(Palette.border, lineWidth: 1))
        .overlay(shape.fill(Color.white.opacity(lifted ? 0.04 : 0)).allowsHitTesting(false))
        .shadow(color: .black.opacity(lifted ? 0.28 : 0.14), radius: lifted ? 14 : 6, y: lifted ? 8 : 3)
        .animation(DS.spring, value: lifted)
        .onHover { if interactive { hovering = $0 } }
    }
}

/// Plain card on the surface colour: most content uses this, glass is kept for a few accents.
struct CardSurface: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(Palette.surface))
            .overlay(shape.strokeBorder(Palette.border, lineWidth: 1))
    }
}

extension View {
    func glass(radius: CGFloat = DS.Radius.tile, interactive: Bool = false) -> some View {
        modifier(GlassSurface(radius: radius, interactive: interactive))
    }

    func card(radius: CGFloat = DS.Radius.card) -> some View {
        modifier(CardSurface(radius: radius))
    }
}

// MARK: - Buttons

/// Capsule button: accent fill when `prominent`, a quiet surface otherwise.
struct HushButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        HushButtonBody(configuration: configuration, prominent: prominent, destructive: destructive).pointerStyle(.link)
    }
}

private struct HushButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    let destructive: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.button, style: .continuous)
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, DS.Space.m).padding(.vertical, 6)
            .foregroundStyle(prominent ? Palette.onAccent : (destructive ? Palette.destructive : Palette.text))
            .background {
                shape.fill(prominent ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Palette.surfaceHover))
                shape.fill(Color.white.opacity(hovering ? 0.08 : 0))
            }
            .overlay(shape.strokeBorder(Palette.border, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(DS.spring, value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .contentShape(shape)
    }
}

/// Small square icon button for row actions (play, copy, ...).
struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration).pointerStyle(.link)
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(hovering ? Palette.text : Palette.body)
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(hovering ? Palette.surfaceHover : Color.clear))
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .onHover { hovering = $0 }
            .contentShape(Rectangle())
    }
}

// MARK: - Brand mark

/// The app icon drawn in SwiftUI, for the sidebar: dark tile, gradient "h", lime dot.
struct BrandMark: View {
    var size: CGFloat = 28

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        HStack(alignment: .lastTextBaseline, spacing: size * 0.04) {
            Text("h").font(.system(size: size * 0.7, weight: .heavy, design: .rounded)).foregroundStyle(Palette.brand)
            Circle().fill(Palette.accent).frame(width: size * 0.15, height: size * 0.15)
                .shadow(color: Palette.accent.opacity(0.6), radius: size * 0.08)
        }
        .offset(y: -size * 0.03)
        .frame(width: size, height: size)
        .background(tile.fill(LinearGradient(colors: [Color(hex: 0x1F1C22), Color(hex: 0x0B0A0D)], startPoint: .top, endPoint: .bottom)))
        .overlay(tile.strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

// MARK: - Text styles

extension View {
    func sectionTitle() -> some View {
        font(.system(size: 11, weight: .semibold)).textCase(.uppercase).tracking(0.6).foregroundStyle(Palette.muted)
    }
}

/// Bytes as "1.6 GB".
func formatBytes(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}
