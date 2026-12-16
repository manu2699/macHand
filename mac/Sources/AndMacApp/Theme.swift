import SwiftUI
import AppKit
import CoreText

// The look of MacHands: "Forest + Amber" (docs/design/redesign/README.md is the spec; docs/design/design-tokens.md
// lists the values as implemented). Every colour in the app comes from here, as a dynamic colour that resolves per
// appearance, so light and dark need no branching at call sites.

enum Theme {
    // MARK: Colour

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    fileprivate static func hex(_ value: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }

    private static func pair(_ light: NSColor, _ dark: NSColor) -> NSColor { dynamic(light: light, dark: dark) }

    /// The palette's fixed colours (the same in both appearances).
    enum Palette {
        static let forest: UInt32 = 0x12332A
        static let cream: UInt32 = 0xFFF4D6
        static let amber: UInt32 = 0xFEBC2E
        static let mint: UInt32 = 0x3DDC84
        static let coral: UInt32 = 0xFF6F61
        static let softMint: UInt32 = 0xBFE6CF
        static let softAmber: UInt32 = 0xF4DDA0
        static let dotRed: UInt32 = 0xFF5F57
        /// Dark only: the near-black surface (and the ink on cream), and the pale tint of fills and borders.
        static let night: UInt32 = 0x121A16
        static let haze: UInt32 = 0xE4F0E9
    }

    /// The dark stage behind media (Review, the preview): fixed, since photos read best on dark in both appearances.
    enum Stage {
        static let nsGround = hex(0x080B0A)
        static let ground = Color(nsColor: nsGround)
        static let text = Color(nsColor: hex(Palette.cream))
        static let textNS = hex(Palette.cream)
        static let highlightNS = hex(Palette.amber)
        static let keep = Color(nsColor: hex(Palette.mint))
        static let reject = Color(nsColor: hex(Palette.coral))
    }

    enum NS {
        // Ground and text
        static let ground = pair(hex(0xFFF6DD), hex(0x0A0E0C))
        static let text = pair(hex(Palette.forest), hex(Palette.cream))
        static let textSecondary = pair(hex(0x3C5A4F), hex(0xC5CCC8))
        static let textTertiary = pair(hex(0x587066), hex(0x959D99))
        static let accentText = pair(hex(0x8A5A00), hex(Palette.amber))
        static let iconGrey = pair(hex(0x587066), hex(0x959D99))

        /// Selection and focus: forest in light, amber in dark (the boards' 3 pt outline and the list plate).
        static let accent = pair(hex(Palette.forest), hex(Palette.amber))
        /// Text and glyphs on `accent`.
        static let onAccent = pair(hex(Palette.cream), hex(Palette.night))
        /// The soft plate behind a selected sidebar row.
        static let accentTint = pair(hex(Palette.forest, 0.09), hex(Palette.haze, 0.10))
        /// A neutral chip, and the soft fill behind a small glyph.
        static let accentChip = pair(hex(Palette.forest, 0.07), hex(Palette.haze, 0.09))

        // Status
        static let success = pair(hex(0x2FBF71), hex(Palette.mint))
        static let error = pair(hex(0xB3392C), hex(0xFF8F84))
        static let warning = pair(hex(0x8A5A00), hex(Palette.amber))
        static let okChipFill = pair(hex(0xD3F2DF), hex(Palette.mint, 0.16))
        static let okChipText = pair(hex(0x0E5A33), hex(0x7BF0AE))
        static let warnChipFill = pair(hex(0xFFE6A8), hex(Palette.amber, 0.16))
        static let warnChipText = pair(hex(0x6F4300), hex(0xFFD27A))
        static let errorChipFill = pair(hex(Palette.coral, 0.16), hex(Palette.coral, 0.18))

        // Glass
        static let windowGlass = pair(hex(0xFFFBEE, 0.68), hex(0x101513, 0.66))
        static let sidebarGlass = pair(hex(0xFFF0C8, 0.45), hex(0x020303, 0.42))
        static let barGlass = pair(hex(0xFFFAEB, 0.55), hex(0x0A0E0C, 0.55))
        static let cardGlass = pair(NSColor.white.withAlphaComponent(0.58), hex(Palette.haze, 0.055))
        static let cardEdge = pair(NSColor.white.withAlphaComponent(0.60), hex(Palette.haze, 0.10))
        static let cardRing = pair(hex(Palette.forest, 0.07), hex(Palette.haze, 0.09))
        static let cardShadow = pair(hex(Palette.forest, 0.09), NSColor.black.withAlphaComponent(0.35))
        static let cardHighlight = pair(NSColor.white.withAlphaComponent(0.9), hex(Palette.haze, 0.10))
        /// Glass with Reduce Transparency on: opaque, the same tone.
        static let cardSolid = pair(hex(0xFFFBEF), hex(0x161D1A))
        static let panelSolid = pair(hex(0xFFF8E6), hex(0x121A16))

        // Controls
        static let primaryFill = pair(hex(Palette.forest), hex(Palette.cream))
        static let primaryText = pair(hex(Palette.cream), hex(Palette.night))
        static let controlBg = pair(hex(Palette.forest, 0.07), hex(Palette.haze, 0.09))
        static let controlBorder = pair(NSColor.white.withAlphaComponent(0.60), hex(Palette.haze, 0.10))
        static let separator = pair(hex(Palette.forest, 0.12), hex(Palette.haze, 0.12))
        static let separatorSoft = pair(hex(Palette.forest, 0.10), hex(Palette.haze, 0.10))
        static let field = pair(hex(Palette.forest, 0.06), hex(Palette.haze, 0.07))
        static let segmentTrack = pair(hex(Palette.forest, 0.06), hex(Palette.haze, 0.07))
        static let segmentThumb = pair(NSColor.white.withAlphaComponent(0.58), hex(Palette.haze, 0.14))
        static let rowStripe = pair(hex(Palette.forest, 0.03), hex(Palette.haze, 0.03))
        static let track = pair(hex(Palette.forest, 0.12), hex(Palette.haze, 0.14))
        static let switchOn = pair(hex(0x2FBF71), hex(Palette.mint))
        static let toggleOff = pair(hex(Palette.forest, 0.20), hex(Palette.cream, 0.24))
        /// Behind a video's duration on a thumbnail.
        static let scrim = hex(Palette.forest, 0.72)
        static let onScrim = hex(Palette.cream)
        /// A count in the sidebar: the logo's red dot.
        static let badge = hex(Palette.dotRed)
        /// Selection while the view does not have the keyboard.
        static let selectionInactive = pair(hex(0x587066, 0.55), hex(0x959D99, 0.55))

        // Hero (one per screen)
        static let heroFill = pair(hex(Palette.forest), hex(Palette.cream))
        static let heroText = pair(hex(Palette.cream), hex(Palette.night))
        static let heroSub = pair(hex(0xB7CCC0), hex(0x46524C))
        static let heroChip = pair(hex(Palette.cream, 0.14), hex(Palette.night, 0.10))
        static let heroDot = pair(hex(Palette.cream, 0.10), hex(Palette.night, 0.10))
        /// The hard offset shadow of the hero and the primary button.
        static let amber = hex(Palette.amber)

        // Ambient light behind each screen
        static let glowA = pair(hex(Palette.amber, 0.45), hex(0x305C4A, 0.20))
        static let glowB = pair(hex(Palette.mint, 0.22), hex(Palette.amber, 0.07))
        static let glowC = pair(hex(Palette.amber, 0.25), hex(0x2C4C40, 0.14))

        /// Placeholders behind thumbnails that have not arrived: soft, warm, never blue.
        static let thumbs: [NSColor] = [
            pair(hex(0xD9E8D6), hex(0x232B27)), pair(hex(0xF1E2BC), hex(0x2E2C23)), pair(hex(0xE6DCC4), hex(0x272B26)),
            pair(hex(0xF0D6C8), hex(0x302825)), pair(hex(0xCFE3D4), hex(0x222926)), pair(hex(0xEADBB0), hex(0x2B2C26)),
        ]
    }

    /// Flat icon tiles: the same in both appearances, each with the glyph colour that reads on it.
    enum Tile: CaseIterable {
        case amber, mint, coral, forest, softMint, softAmber, cream
        var fill: Color {
            switch self {
            case .amber: return Color(nsColor: hex(Palette.amber))
            case .mint: return Color(nsColor: hex(Palette.mint))
            case .coral: return Color(nsColor: hex(Palette.coral))
            case .forest: return Color(nsColor: hex(Palette.forest))
            case .softMint: return Color(nsColor: hex(Palette.softMint))
            case .softAmber: return Color(nsColor: hex(Palette.softAmber))
            case .cream: return Color(nsColor: hex(Palette.cream))
            }
        }
        var glyph: Color {
            switch self {
            case .mint: return Color(nsColor: hex(0x06301B))
            case .coral: return Color(nsColor: hex(0x3A0B08))
            case .forest: return Color(nsColor: hex(Palette.cream))
            default: return Color(nsColor: hex(Palette.forest))
            }
        }
        /// A steady tile for a name (an app, a file kind).
        static func of(_ name: String) -> Tile {
            let all: [Tile] = [.mint, .coral, .softAmber, .softMint, .amber]
            return all[abs(name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % all.count]
        }
    }

    static let ground = Color(nsColor: NS.ground)
    static let accent = Color(nsColor: NS.accent)
    static let onAccent = Color(nsColor: NS.onAccent)
    static let accentTint = Color(nsColor: NS.accentTint)
    static let accentChip = Color(nsColor: NS.accentChip)
    static let accentText = Color(nsColor: NS.accentText)
    static let text = Color(nsColor: NS.text)
    static let textSecondary = Color(nsColor: NS.textSecondary)
    static let textTertiary = Color(nsColor: NS.textTertiary)
    static let iconGrey = Color(nsColor: NS.iconGrey)
    static let success = Color(nsColor: NS.success)
    static let error = Color(nsColor: NS.error)
    static let warning = Color(nsColor: NS.warning)
    static let okChipFill = Color(nsColor: NS.okChipFill)
    static let okChipText = Color(nsColor: NS.okChipText)
    static let warnChipFill = Color(nsColor: NS.warnChipFill)
    static let warnChipText = Color(nsColor: NS.warnChipText)
    static let errorChipFill = Color(nsColor: NS.errorChipFill)
    static let windowGlass = Color(nsColor: NS.windowGlass)
    static let sidebarGlass = Color(nsColor: NS.sidebarGlass)
    static let barGlass = Color(nsColor: NS.barGlass)
    static let cardGlass = Color(nsColor: NS.cardGlass)
    static let cardEdge = Color(nsColor: NS.cardEdge)
    static let cardRing = Color(nsColor: NS.cardRing)
    static let cardShadow = Color(nsColor: NS.cardShadow)
    static let cardHighlight = Color(nsColor: NS.cardHighlight)
    static let cardSolid = Color(nsColor: NS.cardSolid)
    static let panelSolid = Color(nsColor: NS.panelSolid)
    static let primaryFill = Color(nsColor: NS.primaryFill)
    static let primaryText = Color(nsColor: NS.primaryText)
    static let controlBg = Color(nsColor: NS.controlBg)
    static let controlBorder = Color(nsColor: NS.controlBorder)
    static let separator = Color(nsColor: NS.separator)
    static let separatorSoft = Color(nsColor: NS.separatorSoft)
    static let field = Color(nsColor: NS.field)
    static let segmentTrack = Color(nsColor: NS.segmentTrack)
    static let segmentThumb = Color(nsColor: NS.segmentThumb)
    static let rowStripe = Color(nsColor: NS.rowStripe)
    static let track = Color(nsColor: NS.track)
    static let switchOn = Color(nsColor: NS.switchOn)
    static let scrim = Color(nsColor: NS.scrim)
    static let onScrim = Color(nsColor: NS.onScrim)
    static let badge = Color(nsColor: NS.badge)
    static let toggleOff = Color(nsColor: NS.toggleOff)
    static let heroFill = Color(nsColor: NS.heroFill)
    static let heroText = Color(nsColor: NS.heroText)
    static let heroSub = Color(nsColor: NS.heroSub)
    static let heroChip = Color(nsColor: NS.heroChip)
    static let heroDot = Color(nsColor: NS.heroDot)
    static let amber = Color(nsColor: NS.amber)
    static let glowA = Color(nsColor: NS.glowA)
    static let glowB = Color(nsColor: NS.glowB)
    static let glowC = Color(nsColor: NS.glowC)
    /// Parts of a whole (storage by kind): warm, distinct, never blue.
    static let chart: [Color] = [0xFFB45A, 0xFF7A6B, 0x3DDC84, 0x2F6B52, 0xC2576B, 0xF4DDA0, 0x8F8A7A, 0x1F6E54]
        .map { Color(nsColor: hex($0)) }

    // MARK: Type (Bricolage Grotesque for titles, Inter for the rest; SF if the bundled fonts did not load)

    enum Face {
        static let display = "BricolageGrotesque-Bold"
        static let regular = "Inter-Regular"
        static let medium = "Inter-Medium"
        static let semibold = "Inter-SemiBold"
    }

    static func font(_ face: String, _ size: CGFloat, fallback weight: SwiftUI.Font.Weight) -> SwiftUI.Font {
        BrandFonts.available(face) ? .custom(face, fixedSize: size) : .system(size: size, weight: weight)
    }

    static func nsFont(_ face: String, _ size: CGFloat, fallback weight: NSFont.Weight) -> NSFont {
        BrandFonts.register()
        return NSFont(name: face, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    enum Font {
        /// Screen title in the toolbar: Bricolage 20.
        static let title = font(Face.display, 18, fallback: .bold)
        /// Card title: Bricolage 16.
        static let titleSmall = font(Face.display, 15, fallback: .bold)
        static let cardTitle = font(Face.display, 15, fallback: .bold)
        /// The phone's name on the hero.
        static let hero = font(Face.display, 20, fallback: .bold)
        /// Large heading of a screen of its own (Pair your phone).
        static let display = font(Face.display, 28, fallback: .bold)
        /// The welcome line.
        static let welcome = font(Face.display, 36, fallback: .bold)
        static let body = font(Face.regular, 13.5, fallback: .regular)
        static let bodyMedium = font(Face.medium, 13.5, fallback: .medium)
        static let bodyStrong = font(Face.semibold, 13, fallback: .semibold)
        static let rowTitle = font(Face.semibold, 13.5, fallback: .semibold)
        static let control = font(Face.semibold, 13, fallback: .semibold)
        static let button = font(Face.semibold, 13, fallback: .semibold)
        static let caption = font(Face.regular, 12.5, fallback: .regular)
        static let subtitle = font(Face.medium, 12, fallback: .medium)
        static let meta = font(Face.regular, 12, fallback: .regular)
        static let section = font(Face.semibold, 12, fallback: .semibold)
        static let chip = font(Face.semibold, 12, fallback: .semibold)
        static let badge = font(Face.semibold, 11, fallback: .bold)
        static let duration = font(Face.semibold, 10.5, fallback: .semibold)
        static let metaCaps = font(Face.semibold, 12, fallback: .semibold)
    }

    enum NSFonts {
        static let title = nsFont(Face.display, 16, fallback: .bold)
        static let body = nsFont(Face.regular, 13, fallback: .regular)
        static let sidebar = nsFont(Face.medium, 13.5, fallback: .medium)
        static let bodyStrong = nsFont(Face.semibold, 13, fallback: .semibold)
        static let control = nsFont(Face.semibold, 13, fallback: .semibold)
        static let caption = nsFont(Face.medium, 12, fallback: .regular)
        static let meta = nsFont(Face.regular, 12, fallback: .regular)
        static let section = nsFont(Face.semibold, 12, fallback: .semibold)
        static let duration = nsFont(Face.semibold, 10.5, fallback: .semibold)
    }

    /// Caps labels are spaced +0.08 em (at 12 pt).
    static let sectionTracking: CGFloat = 0.96

    // MARK: Metrics

    enum Size {
        static let sidebarWidth: CGFloat = 224
        static let sidebarRow: CGFloat = 32
        static let toolbarHeight: CGFloat = 60
        static let controlHeight: CGFloat = 30
        static let iconButtonWidth: CGFloat = 30
        static let segmentSize = CGSize(width: 32, height: 26)
        static let searchWidth: CGFloat = 160
        static let listRow: CGFloat = 24
        static let barHeight: CGFloat = 26
        static let statusHeight: CGFloat = 30
        static let gridCell = CGSize(width: 120, height: 152)
        static let gridThumb: CGFloat = 96
        static let deviceChip: CGFloat = 34
    }

    enum Radius {
        static let icon: CGFloat = 4
        static let pill: CGFloat = 7
        static let segment: CGFloat = 8
        static let control: CGFloat = 10
        static let chip: CGFloat = 9
        static let large: CGFloat = 14
        static let row: CGFloat = 16
        static let card: CGFloat = 22
        static let hero: CGFloat = 26
        static let window: CGFloat = 16
        static let banner: CGFloat = 18
        /// The rounded square of a thumbnail.
        static let thumb: CGFloat = 12
    }
}

// MARK: - Fonts

/// The bundled fonts (mac/Resources/Fonts, SIL OFL), registered for this process at launch. In MacHands.app they sit in
/// Contents/Resources/Fonts; run from the package (swift run) they are found next to the sources.
enum BrandFonts {
    nonisolated(unsafe) private static var registered = false
    nonisolated(unsafe) private static var present: [String: Bool] = [:]
    private static let lock = NSLock()

    static func register() {
        lock.lock(); defer { lock.unlock() }
        guard !registered else { return }
        registered = true
        var folders: [URL] = []
        if let resources = Bundle.main.resourceURL { folders.append(resources.appendingPathComponent("Fonts")) }
        // Sources/AndMacApp/Theme.swift → mac/Resources/Fonts
        folders.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Fonts"))
        for folder in folders {
            guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            let fonts = files.filter { $0.pathExtension.lowercased() == "ttf" }
            guard !fonts.isEmpty else { continue }
            for url in fonts { _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
            break
        }
    }

    /// Whether the face can be used (registered here, or installed on the system).
    static func available(_ face: String) -> Bool {
        register()
        lock.lock(); defer { lock.unlock() }
        if let known = present[face] { return known }
        let ok = NSFont(name: face, size: 12) != nil
        present[face] = ok
        return ok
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

    /// The softly filled chrome of a secondary button or field: forest 7 % (cream 10 % in dark), hairline edge.
    func controlChrome(fill: Color = Theme.controlBg, border: Color = Theme.controlBorder,
                       radius: CGFloat = Theme.Radius.control) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border, lineWidth: 1))
    }
}

/// A translucent surface: the blur of what is behind it, tinted like the boards' glass. Inside the window it blurs
/// the ambient light; in a panel or popover (`blending: .behindWindow`) it blurs the desktop. With Reduce
/// Transparency on it is the opaque ground instead.
struct Glass: View {
    var tint: Color
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blending: NSVisualEffectView.BlendingMode = .withinWindow
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack {
            if solid {
                Theme.ground
            } else {
                VisualEffect(material: material, blending: blending)
            }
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

/// The flat ground of every screen with its soft ambient glows (amber and mint; a faint green in dark). A background
/// layer: it never scrolls. With Reduce Transparency the glows go, leaving the flat ground.
struct AmbientBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack {
            Theme.ground
            if !solid {
                glow(Theme.glowA, at: UnitPoint(x: 0.12, y: 0.14), reach: 0.62)
                glow(Theme.glowB, at: UnitPoint(x: 0.95, y: 0.5), reach: 0.55)
                glow(Theme.glowC, at: UnitPoint(x: 0.08, y: 0.98), reach: 0.5)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glow(_ color: Color, at center: UnitPoint, reach: CGFloat) -> some View {
        EllipticalGradient(colors: [color, color.opacity(0)], center: center,
                           startRadiusFraction: 0, endRadiusFraction: reach)
    }
}

/// A window of its own (Settings, Get Info): the ambient ground under the window glass, as the main window has.
struct WindowGround: View {
    var body: some View {
        ZStack {
            AmbientBackground()
            Glass(tint: Theme.windowGlass)
        }
    }
}

// MARK: - Components

/// A 7 pt green dot and the like: status colour.
struct StatusDot: View {
    var color: Color = Theme.success
    var size: CGFloat = 7
    var body: some View { Circle().fill(color).frame(width: size, height: size) }
}

/// Sidebar count badge: the logo's red dot with the number in white.
struct CountBadge: View {
    var count: Int
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)").font(Theme.Font.badge).foregroundStyle(.white).monospacedDigit()
            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 18)
            .background(Capsule().fill(Theme.badge))
    }
}

/// The boards' small button: 30 pt in toolbars, radius 10. Prominent is the solid forest (cream in dark) primary without the
/// offset shadow, for toolbars and rows; the rest is the soft secondary.
struct BorderedChrome: ButtonStyle {
    var prominent = false
    var destructive = false
    var height: CGFloat = Theme.Size.controlHeight
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Font.control)
            .foregroundStyle(prominent ? Theme.primaryText : destructive ? Theme.error : Theme.text)
            .padding(.horizontal, 14)
            .frame(minHeight: height)
            .controlChrome(fill: prominent ? Theme.primaryFill : Theme.controlBg,
                           border: prominent ? Color.clear : Theme.controlBorder)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

/// 30 × 30 icon button, the same chrome.
struct IconChrome: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.text)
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
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 24, height: Theme.Size.controlHeight)
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
            .contentShape(Rectangle())
    }
}

/// Segmented control: a soft track, with the selected segment lifted on glass.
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
                        if let title = item.title { Text(title).font(Theme.Font.control).padding(.horizontal, 12) }
                        else { Image(systemName: item.symbol).font(.system(size: 13, weight: .medium)).frame(width: Theme.Size.segmentSize.width) }
                    }
                        .foregroundStyle(on ? Theme.text : Theme.textSecondary)
                        .frame(height: Theme.Size.segmentSize.height)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous).fill(Theme.segmentThumb)
                                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(item.help).accessibilityLabel(item.help)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.segmentTrack))
    }
}
