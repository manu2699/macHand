import SwiftUI
import AppKit

// The whole look of the app is decided here: spacing, corner radius, type, and the few control styles.
// Colours are never literals — only the system's semantic colours and the user's accent colour, so light,
// dark, Increase Contrast and the accent setting all work by themselves.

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
    static let small: CGFloat = 4
    /// Selection plates.
    static let medium: CGFloat = 8
    /// Floating panels, the pairing code.
    static let large: CGFloat = 12
}

/// Fixed sizes of things that are not spacing.
enum Metric {
    /// Large symbol of an empty, loading or error state.
    static let stateSymbol: CGFloat = 48
    /// The QR code a phone scans to pair.
    static let pairingCode: CGFloat = 200
    static let barHeight: CGFloat = 24
    static let listRowHeight: CGFloat = 24
    static let listIcon: CGFloat = 16
    static let gridCell = NSSize(width: 120, height: 152)
    static let gridIcon: CGFloat = 104
    static let filmCell = NSSize(width: 72, height: 72)
    /// Pictures only, packed closely.
    static let timelineCell = NSSize(width: 104, height: 104)
    static let groupHeader: CGFloat = 32
    static let previewIcon: CGFloat = 128
    /// Widest a column of explanatory text may get.
    static let textColumn: CGFloat = 400
    static let settingsWidth: CGFloat = 480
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

/// AppKit side of the type scale; SwiftUI uses the matching text styles directly.
enum Fonts {
    /// 13 pt: names, list cells.
    static var body: NSFont { .preferredFont(forTextStyle: .body) }
    static var title: NSFont { .preferredFont(forTextStyle: .headline) }
    /// 11 pt: grid names are 12, metadata 11.
    static var label: NSFont { .systemFont(ofSize: NSFont.systemFontSize(for: .small) + 1) }
    static var caption: NSFont { .preferredFont(forTextStyle: .subheadline) }
}

/// Subtle motion only, and none for people who asked for none.
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var standard: Animation? { reduced ? nil : .easeOut(duration: 0.2) }
}

enum Contrast {
    static var increased: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
}

/// Colours that carry meaning. Everything else is the accent or a semantic label colour.
enum Tint {
    /// A failure, or a button that destroys.
    static var error: Color { Color(nsColor: .systemRed) }
}

// MARK: - Controls
//
// Five, and no others:
//   primary      the one thing a screen is asking for (accent-filled, Return)
//   secondary    every other push button
//   destructive  removes something that cannot be undone from here
//   inline       borderless: icon buttons and quiet text actions inside bars, rows and toasts
//   toolbar      plain `Button` with a `Label` inside `.toolbar`; the system draws it

extension View {
    func primaryButton() -> some View { buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction) }
    func secondaryButton() -> some View { buttonStyle(.bordered).controlSize(.large) }
    /// Secondary at the system's own size, beside the controls of a form.
    func formButton() -> some View { buttonStyle(.bordered) }
    /// Compact secondary, for bars and popovers.
    func smallButton() -> some View { buttonStyle(.bordered).controlSize(.small) }
    func destructiveButton() -> some View { buttonStyle(.bordered).controlSize(.large).foregroundStyle(Tint.error) }
    func inlineButton() -> some View { buttonStyle(.borderless) }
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
        button.toolTip = name
        button.setAccessibilityLabel(name)
        return button
    }

    static func secondary(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        return button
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
                .foregroundStyle(.secondary)
                .frame(height: Metric.stateSymbol + Space.s)
                .accessibilityHidden(true)
            Text(title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            if !message.isEmpty {
                // No `fixedSize`: measured at zero width it asks for a very tall view and pushes the bars out.
                Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(4)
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
