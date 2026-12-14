import SwiftUI
import AppKit

// The whole look of the app is decided here and in `Theme`: spacing, corner radius, type, the control styles and the
// few shared surfaces of the Forest + Amber design (glass card, hero, feature tile, chips, section labels).
// Colours come from `Theme` (light and dark); nothing else names a colour.

// MARK: - Tokens

/// 4-point grid.
enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum Radius {
    /// Name pills, thumbnails.
    static let small: CGFloat = 6
    /// Selection plates, rows.
    static let medium: CGFloat = 10
    /// Floating panels, toasts.
    static let large: CGFloat = 16
}

/// Fixed sizes of things that are not spacing.
enum Metric {
    /// Large symbol of an empty, loading or error state.
    static let stateSymbol: CGFloat = 48
    /// The MacHands mark on the first-run screen.
    static let brandMark: CGFloat = 84
    /// The QR code a phone scans to pair.
    static let pairingCode: CGFloat = 200
    static let barHeight: CGFloat = 26
    static let listRowHeight: CGFloat = 26
    static let listIcon: CGFloat = 16
    static let gridCell = NSSize(width: 120, height: 152)
    static let gridIcon: CGFloat = 96
    static let filmCell = NSSize(width: 56, height: 56)
    /// Pictures only, packed closely.
    static let timelineCell = NSSize(width: 104, height: 104)
    static let groupHeader: CGFloat = 32
    static let previewIcon: CGFloat = 128
    /// Widest a column of explanatory text may get.
    static let textColumn: CGFloat = 400
    static let settingsWidth: CGFloat = 780
    static let settingsHeight: CGFloat = 560
    static let settingsSidebar: CGFloat = 200
    /// Room kept clear at the top of the settings window for the traffic lights.
    static let settingsTitlebar: CGFloat = 40
    static let settingsFolderName: CGFloat = 130
    static let settingsNote: CGFloat = 280

    /// Symbol point size and row height of the sidebar, as measured in Finder at the medium setting; small and
    /// large keep the same proportion.
    static func sidebar(_ size: NSTableView.RowSizeStyle) -> (symbol: CGFloat, row: CGFloat) {
        switch size {
        case .small: return (13, 28)
        case .large: return (17, 36)
        default: return (15, 32)
        }
    }

}

/// AppKit side of the type scale (`Theme.NSFonts`).
enum Fonts {
    /// 13 pt Inter: names, list cells.
    static var body: NSFont { Theme.NSFonts.body }
    /// 16 pt Bricolage: headings of panels and groups.
    /// Group headers and the preview's title: Bricolage 15 (window titles use Theme.NSFonts.title).
    static var title: NSFont { Theme.nsFont(Theme.Face.display, 15, fallback: .bold) }
    /// 12 pt Inter Medium: grid names, gallery text.
    static var label: NSFont { Theme.NSFonts.caption }
    /// 12 pt Inter: metadata.
    static var caption: NSFont { Theme.NSFonts.meta }
}

/// Subtle motion only, and none for people who asked for none.
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var standard: Animation? { reduced ? nil : .easeOut(duration: 0.2) }
}

enum Contrast {
    static var increased: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static var reducedTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
}

/// Colours that carry meaning. Everything else is a `Theme` token.
enum Tint {
    /// A failure, or a button that destroys.
    static var error: Color { Theme.error }
}

// MARK: - Controls
//
// Five, and no others:
//   primary      the one thing a screen is asking for: solid forest (cream in dark), 2 pt amber offset shadow, Return
//   secondary    every other push button: soft forest 7 % fill, hairline edge
//   destructive  removes something that cannot be undone from here
//   inline       borderless: icon buttons and quiet text actions inside bars, rows and toasts
//   toolbar      the small 30 pt versions (`BorderedChrome`) in the 60 pt bar
// The offset shadow is the design's signature: only the hero and the primary button carry it.

extension View {
    func primaryButton() -> some View { buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction) }
    func secondaryButton() -> some View { buttonStyle(SecondaryButtonStyle()) }
    /// Secondary beside the controls of a form.
    func formButton() -> some View { buttonStyle(BorderedChrome(height: 26)) }
    /// Compact secondary, for bars and popovers.
    func smallButton() -> some View { buttonStyle(BorderedChrome(height: 26)) }
    func destructiveButton() -> some View { buttonStyle(SecondaryButtonStyle(destructive: true)) }
    func inlineButton() -> some View { buttonStyle(.borderless) }
    /// The design's switch: the system switch in the palette's green.
    func brandSwitch() -> some View { toggleStyle(BrandSwitchStyle()) }
}

/// Solid primary: 34 pt, radius 10, Inter SemiBold 13, the hard 2 pt amber shadow drawn as a second shape.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var radius: CGFloat = 10
    /// The amber offset shadow; off for the small primaries of toolbars and rows.
    var offsetShadow = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return configuration.label
            .font(Theme.Font.button)
            .foregroundStyle(Theme.primaryText)
            .padding(.horizontal, 16)
            .frame(minHeight: height)
            .background(shape.fill(Theme.primaryFill))
            .offset(x: pressed && offsetShadow ? 1 : 0, y: pressed && offsetShadow ? 1 : 0)
            .background {
                if offsetShadow && enabled { shape.fill(Theme.amber).offset(x: 2, y: 2) }
            }
            .padding(.trailing, offsetShadow ? 2 : 0).padding(.bottom, offsetShadow ? 2 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

/// Soft secondary: 34 pt, radius 10, forest 7 % (cream 10 % in dark), hairline edge.
struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var radius: CGFloat = 10
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Font.button)
            .foregroundStyle(destructive ? Theme.error : Theme.text)
            .padding(.horizontal, 18)
            .frame(minHeight: height)
            .controlChrome(radius: radius)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

/// The same set for the AppKit parts (the preview popup).
enum Controls {
    /// Borderless icon button with a name for VoiceOver and a tooltip.
    static func icon(_ symbol: String, _ name: String, size: CGFloat = 15) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)!
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))!
        let button = NSButton(image: image, target: nil, action: nil)
        button.bezelStyle = .accessoryBarAction
        button.showsBorderOnlyWhileMouseInside = true
        button.contentTintColor = Theme.NS.textSecondary
        button.toolTip = name
        button.setAccessibilityLabel(name)
        return button
    }

    static func secondary(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        button.font = Theme.NSFonts.control
        return button
    }
}

// MARK: - Surfaces

extension View {
    /// The boards' glass card: translucent fill over a blur, hairline edge, forest ring and a soft shadow.
    func glassCard(radius: CGFloat = Theme.Radius.card, padding: CGFloat = 18) -> some View {
        modifier(GlassCard(radius: radius, padding: padding))
    }

    /// Caps label tracking (+0.08 em).
    func sectionTracking() -> some View { tracking(Theme.sectionTracking) }
}

struct GlassCard: ViewModifier {
    var radius: CGFloat
    var padding: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .padding(padding)
            .background {
                // The shadow is the plate's only, so the text on the card casts none.
                Group {
                    if solid {
                        shape.fill(Theme.cardSolid)
                    } else {
                        shape.fill(Theme.cardGlass).background(.ultraThinMaterial, in: shape)
                    }
                }
                .shadow(color: Theme.cardShadow, radius: 14, y: 10)
            }
            .overlay(shape.strokeBorder(contrast == .increased ? Theme.separator : Theme.cardEdge, lineWidth: 1))
            .overlay(shape.inset(by: -1).stroke(Theme.cardRing, lineWidth: 1))
    }
}

/// The faint dot grid of the hero: 1 pt dots every 14 pt.
struct DotTexture: View {
    var color: Color = Theme.heroDot
    var body: some View {
        Canvas { context, size in
            var dots = Path()
            var y: CGFloat = 7
            while y < size.height {
                var x: CGFloat = 7
                while x < size.width {
                    dots.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    x += 14
                }
                y += 14
            }
            context.fill(dots, with: .color(color))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One per screen: says what is connected. Solid forest (cream in dark) with the dot texture, radius 26, and the
/// hard 5 pt amber offset shadow drawn as a second rounded rectangle behind it.
struct HeroCard<Content: View>: View {
    var radius: CGFloat = Theme.Radius.hero
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .padding(.horizontal, 28).padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Theme.heroText)
            .background(shape.fill(Theme.heroFill).overlay(DotTexture().clipShape(shape)))
            .background(shape.fill(Theme.amber).offset(x: 5, y: 5))
            .padding(.trailing, 5).padding(.bottom, 5)
    }
}

/// A small flat tile with a glyph or a letter: radius 27 % of its size.
struct IconTile: View {
    var symbol: String? = nil
    var letter: String? = nil
    var tile: Theme.Tile = .amber
    var size: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(tile.fill)
            .frame(width: size, height: size)
            .overlay {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: size * 0.45, weight: .medium)).foregroundStyle(tile.glyph)
                } else if let letter {
                    Text(letter).font(Theme.font(Theme.Face.display, size * 0.4, fallback: .bold)).foregroundStyle(tile.glyph)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A pill of status: neutral, ok (green), warn (amber), or on the hero.
struct Chip: View {
    enum Tone { case neutral, ok, warn, error, hero }
    var text: String
    var symbol: String? = nil
    var tone: Tone = .neutral

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
            Text(text).lineLimit(1)
        }
        .font(Theme.Font.chip)
        .foregroundStyle(foreground)
        .padding(.horizontal, tone == .hero ? 12 : 10).padding(.vertical, tone == .hero ? 8 : 6)
        .background(Capsule().fill(background))
        .fixedSize()
    }

    private var foreground: Color {
        switch tone {
        case .neutral: return Theme.text
        case .ok: return Theme.okChipText
        case .warn: return Theme.warnChipText
        case .error: return Theme.error
        case .hero: return Theme.heroText
        }
    }

    private var background: Color {
        switch tone {
        case .neutral: return Theme.accentChip
        case .ok: return Theme.okChipFill
        case .warn: return Theme.warnChipFill
        case .error: return Theme.errorChipFill
        case .hero: return Theme.heroChip
        }
    }
}

/// Caps label above a group: Inter SemiBold 11, +0.08 em, muted.
/// A filter pill (board: the notification categories): the selected one solid forest (cream in dark), the rest glass.
struct FilterChip: View {
    var title: String
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Theme.font(Theme.Face.semibold, 13, fallback: .semibold))
                .foregroundStyle(selected ? Theme.primaryText : Theme.textSecondary)
                .padding(.horizontal, 15).frame(height: 32)
                .background(Capsule().fill(selected ? Theme.primaryFill : Theme.cardGlass))
                .overlay(Capsule().strokeBorder(selected ? Color.clear : Theme.cardEdge, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text.uppercased()).font(Theme.Font.section).tracking(Theme.sectionTracking)
            .foregroundStyle(Theme.textTertiary).accessibilityAddTraits(.isHeader)
    }
}

/// A feature as a tile: icon tile and switch, title, a one-line description and a live status chip. A click on the
/// tile opens the feature; the switch turns it on or off. No switch when the feature cannot be turned on here.
struct FeatureTile: View {
    var symbol: String
    var tile: Theme.Tile
    var title: String
    var detail: String
    var status: String
    var statusTone: Chip.Tone = .ok
    var isOn: Binding<Bool>? = nil
    var open: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                IconTile(symbol: symbol, tile: tile, size: 40)
                Spacer(minLength: 0)
                if let isOn {
                    Toggle(title, isOn: isOn).labelsHidden().brandSwitch()
                }
            }
            Text(title).font(Theme.Font.cardTitle).foregroundStyle(Theme.text).padding(.top, 14)
            Text(detail).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).lineLimit(2).padding(.top, 3)
            Spacer(minLength: 10)
            Chip(text: status, tone: statusTone)
        }
        .frame(maxWidth: .infinity, minHeight: 144, alignment: .topLeading)
        .glassCard(padding: 16)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
        .onTapGesture { open?() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(open == nil ? [] : .isButton)
    }
}

/// A rounded progress bar: forest 12 % track, green fill.
struct ProgressBar: View {
    var value: Double
    var height: CGFloat = 6
    var fill: Color = Theme.success
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(fill).frame(width: g.size.width * CGFloat(min(1, max(0, value))))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue("\(Int(min(1, max(0, value)) * 100)) percent")
    }
}

// MARK: - States

/// Every empty, waiting and error screen: symbol, title, one sentence, then at most a couple of actions.
struct StateView<Actions: View>: View {
    var symbol: String
    var title: String
    var message: String = ""
    var busy = false
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: Space.m) {
            Image(systemName: symbol)
                .font(.system(size: Metric.stateSymbol, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Theme.iconGrey)
                .frame(height: Metric.stateSymbol + Space.s)
                .accessibilityHidden(true)
            Text(title).font(Theme.Font.titleSmall).foregroundStyle(Theme.text).multilineTextAlignment(.center)
            if !message.isEmpty {
                // No `fixedSize`: measured at zero width it asks for a very tall view and pushes the bars out.
                Text(message).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center).lineLimit(4)
            }
            // A fixed slot, so switching between "busy" and "waiting" does not move anything.
            ProgressView().controlSize(.small).opacity(busy ? 1 : 0).accessibilityHidden(!busy)
            actions
        }
        .frame(maxWidth: Metric.textColumn)
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension StateView where Actions == EmptyView {
    init(symbol: String, title: String, message: String = "", busy: Bool = false) {
        self.init(symbol: symbol, title: title, message: message, busy: busy) { EmptyView() }
    }
}

// MARK: - Formatting

enum Format {
    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    static func bytes(_ n: UInt64) -> String { bytes(Int64(clamping: n)) }

    private static let dates: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    static func date(ms: Int64) -> String {
        ms > 0 ? dates.string(from: Date(timeIntervalSince1970: Double(ms) / 1000)) : "--"
    }

    static func clock(ms: UInt64) -> String {
        let s = Int(ms / 1000)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func count(_ n: Int, _ noun: String) -> String { "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")" }
}


/// The boards' switch: a flat capsule, mint when on, a soft track when off, a cream knob. Drawn by hand because the
/// native switch greys out in a background window and mutes its tint on glass.
struct BrandSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            Capsule().fill(on ? Theme.switchOn : Theme.text.opacity(0.22))
                .frame(width: 40, height: 24)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(Color.white).frame(width: 18, height: 18).padding(3)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: on)
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
