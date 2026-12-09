import SwiftUI
import AppKit

// The look of macHand, from the design artifact (docs/design/design-tokens.md). Every colour in the app comes
// from here, as a dynamic colour that resolves per appearance, so light and dark need no branching at call sites.

enum Theme {
    // MARK: Colour

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    private static func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }

    private static func pair(_ light: NSColor, _ dark: NSColor) -> NSColor { dynamic(light: light, dark: dark) }

    enum NS {
        static let accent = pair(hex(0x0A6CF0), hex(0x0A84FF))
        static let accentTint = pair(hex(0x0A6CF0, 0.14), hex(0x0A84FF, 0.28))
        static let accentChip = pair(hex(0xE8F0FE), hex(0x1F2F4D))
        static let text = pair(hex(0x1D1D1F), hex(0xF2F2F7))
        static let textSecondary = pair(hex(0x6E6E73), hex(0xA1A1A8))
        static let textTertiary = pair(hex(0x8E8E93), hex(0x8E8E93))
        static let iconGrey = hex(0x8A93A3)
        static let success = hex(0x34C759)
        static let error = hex(0xFF6961)
        static let warning = hex(0xFF9F0A)
        static let windowGlass = pair(hex(0xFFFFFF, 0.58), hex(0x1A1A20, 0.6))
        static let sidebarGlass = pair(hex(0xF6F6FA, 0.42), hex(0x282830, 0.5))
        static let barGlass = pair(hex(0xFFFFFF, 0.42), hex(0x242430, 0.42))
        static let controlBg = pair(hex(0xFFFFFF, 0.6), NSColor.white.withAlphaComponent(0.10))
        static let controlBorder = pair(hex(0xCFCFD4), hex(0x48484D))
        static let separator = pair(hex(0x3C3C43, 0.14), NSColor.white.withAlphaComponent(0.10))
        static let separatorSoft = pair(hex(0x3C3C43, 0.08), hex(0x2F2F33))
        static let field = pair(hex(0xECECEF), hex(0x3A3A3E))
        static let segmentTrack = pair(hex(0xE6E6EA), hex(0x3A3A3E))
        static let segmentThumb = pair(hex(0xFFFFFF, 0.6), NSColor.white.withAlphaComponent(0.14))
        static let rowStripe = pair(NSColor.black.withAlphaComponent(0.025), NSColor.white.withAlphaComponent(0.035))
        static let scrim = NSColor.black.withAlphaComponent(0.6)
        static let badge = hex(0x8E8E93)
        static let toggleOff = pair(hex(0xD1D1D6), hex(0x58585E))
        static let thumbs: [NSColor] = [
            pair(hex(0xC8D6CF), hex(0x35473F)), pair(hex(0xD9D3C7), hex(0x4A4538)), pair(hex(0xCFD8E6), hex(0x3A4457)),
            pair(hex(0xD6CBD3), hex(0x473C43)), pair(hex(0xC9CFD9), hex(0x3C4352)), pair(hex(0xE2D5C5), hex(0x4D4336)),
        ]
    }

    static let accent = Color(nsColor: NS.accent)
    static let accentTint = Color(nsColor: NS.accentTint)
    static let accentChip = Color(nsColor: NS.accentChip)
    static let text = Color(nsColor: NS.text)
    static let textSecondary = Color(nsColor: NS.textSecondary)
    static let textTertiary = Color(nsColor: NS.textTertiary)
    static let iconGrey = Color(nsColor: NS.iconGrey)
    static let success = Color(nsColor: NS.success)
    static let error = Color(nsColor: NS.error)
    static let warning = Color(nsColor: NS.warning)
    static let windowGlass = Color(nsColor: NS.windowGlass)
    static let sidebarGlass = Color(nsColor: NS.sidebarGlass)
    static let barGlass = Color(nsColor: NS.barGlass)
    static let controlBg = Color(nsColor: NS.controlBg)
    static let controlBorder = Color(nsColor: NS.controlBorder)
    static let separator = Color(nsColor: NS.separator)
    static let separatorSoft = Color(nsColor: NS.separatorSoft)
    static let field = Color(nsColor: NS.field)
    static let segmentTrack = Color(nsColor: NS.segmentTrack)
    static let segmentThumb = Color(nsColor: NS.segmentThumb)
    static let rowStripe = Color(nsColor: NS.rowStripe)
    static let scrim = Color(nsColor: NS.scrim)
    static let badge = Color(nsColor: NS.badge)
    static let toggleOff = Color(nsColor: NS.toggleOff)

    // MARK: Type (SF, sizes from the boards)

    enum Font {
        static let title = SwiftUI.Font.system(size: 15, weight: .semibold)
        static let titleSmall = SwiftUI.Font.system(size: 14, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 13)
        static let bodyStrong = SwiftUI.Font.system(size: 12.5, weight: .semibold)
        static let control = SwiftUI.Font.system(size: 12.5, weight: .medium)
        static let caption = SwiftUI.Font.system(size: 12)
        static let meta = SwiftUI.Font.system(size: 11)
        static let section = SwiftUI.Font.system(size: 11, weight: .semibold)
        static let badge = SwiftUI.Font.system(size: 11, weight: .semibold)
        static let duration = SwiftUI.Font.system(size: 10, weight: .semibold)
        static let metaCaps = SwiftUI.Font.system(size: 11.5, weight: .semibold)
        static let display = SwiftUI.Font.system(size: 30, weight: .semibold)
    }

    enum NSFonts {
        static let title = NSFont.systemFont(ofSize: 15, weight: .semibold)
        static let body = NSFont.systemFont(ofSize: 13)
        static let bodyStrong = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        static let control = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        static let caption = NSFont.systemFont(ofSize: 12)
        static let meta = NSFont.systemFont(ofSize: 11)
        static let section = NSFont.systemFont(ofSize: 11, weight: .semibold)
        static let duration = NSFont.systemFont(ofSize: 10, weight: .semibold)
    }

    // MARK: Metrics

    enum Size {
        static let sidebarWidth: CGFloat = 210
        static let sidebarRow: CGFloat = 28
        static let toolbarHeight: CGFloat = 52
        static let controlHeight: CGFloat = 26
        static let iconButtonWidth: CGFloat = 30
        static let segmentSize = CGSize(width: 30, height: 22)
        static let searchWidth: CGFloat = 140
        static let listRow: CGFloat = 24
        static let barHeight: CGFloat = 24
        static let gridCell = CGSize(width: 120, height: 152)
        static let gridThumb: CGFloat = 96
        static let deviceChip: CGFloat = 28
    }

    enum Radius {
        static let icon: CGFloat = 3
        static let pill: CGFloat = 4
        static let segment: CGFloat = 5
        static let control: CGFloat = 6
        static let chip: CGFloat = 7
        static let large: CGFloat = 8
        static let card: CGFloat = 10
        static let window: CGFloat = 12
        static let banner: CGFloat = 18
    }
}

// MARK: - Surfaces

extension View {
    /// A hairline in the separator colour, on one edge.
    func edge(_ edge: Edge, color: Color = Theme.separator) -> some View {
        overlay(alignment: Alignment(horizontal: edge == .leading ? .leading : edge == .trailing ? .trailing : .center,
                                     vertical: edge == .top ? .top : edge == .bottom ? .bottom : .center)) {
            if edge == .leading || edge == .trailing {
                Rectangle().fill(color).frame(width: 1)
            } else {
                Rectangle().fill(color).frame(height: 1)
            }
        }
    }

    /// The bordered, softly filled chrome of a button or field.
    func controlChrome(fill: Color = Theme.controlBg, border: Color = Theme.controlBorder,
                       radius: CGFloat = Theme.Radius.control) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(border, lineWidth: 1))
    }
}

/// A translucent surface that lets the window's vibrancy through, tinted like the boards' glass.
struct Glass: View {
    var tint: Color
    var material: NSVisualEffectView.Material = .underWindowBackground
    var body: some View {
        ZStack {
            VisualEffect(material: material)
            tint
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode = .behindWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material; v.blendingMode = blending }
}

// MARK: - Components

/// A 6 pt green dot and the like: status colour.
struct StatusDot: View {
    var color: Color = Theme.success
    var body: some View { Circle().fill(color).frame(width: 6, height: 6) }
}

/// Sidebar count badge.
struct CountBadge: View {
    var count: Int
    var body: some View {
        Text("\(count)").font(Theme.Font.badge).foregroundStyle(.white)
            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(Theme.badge))
    }
}

/// The boards' bordered button: 26 pt, radius 6, soft fill, hairline border.
struct BorderedChrome: ButtonStyle {
    var prominent = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Font.control)
            .foregroundStyle(prominent ? Color.white : destructive ? Theme.error : Theme.text)
            .padding(.horizontal, 11)
            .frame(minHeight: Theme.Size.controlHeight)
            .controlChrome(fill: prominent ? Theme.accent : Theme.controlBg,
                           border: prominent ? Theme.accent : Theme.controlBorder)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

/// 30 × 26 icon button, the same chrome.
struct IconChrome: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(Theme.textSecondary)
            .frame(width: Theme.Size.iconButtonWidth, height: Theme.Size.controlHeight)
            .controlChrome()
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

/// A bare glyph button (back, forward) in the toolbar.
struct GlyphChrome: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 22, height: Theme.Size.controlHeight)
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
            .contentShape(Rectangle())
    }
}

/// Icon-only segmented control: a track, with the selected segment lifted.
struct Segmented<Value: Hashable>: View {
    struct Item { var value: Value; var symbol: String = ""; var title: String? = nil; var help: String }
    var items: [Item]
    @Binding var selection: Value
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                let on = item.value == selection
                Button { selection = item.value } label: {
                    Group {
                        if let title = item.title { Text(title).font(Theme.Font.caption).padding(.horizontal, 10) }
                        else { Image(systemName: item.symbol).font(.system(size: 12)).frame(width: Theme.Size.segmentSize.width) }
                    }
                        .foregroundStyle(on ? Theme.text : Theme.textSecondary)
                        .frame(height: Theme.Size.segmentSize.height)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: Theme.Radius.segment).fill(Theme.segmentThumb)
                                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(item.help).accessibilityLabel(item.help)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.chip).fill(Theme.segmentTrack))
    }
}
