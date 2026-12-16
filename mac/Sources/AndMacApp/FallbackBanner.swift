import AppKit

/// The banner for a build macOS will not deliver notifications for (no Apple-issued signature: `UNErrorDomain 1`).
/// It used to go through `osascript`, which macOS files under "Script Editor". This is MacHands' own window, so the
/// banner carries the app's name and icon. A signed build uses the system banners instead (`PhoneNotifications.show`).
@MainActor
enum FallbackBanner {
    /// A click on the toast: the panel the news belongs to.
    static var onClick: () -> Void = {}

    private static var live: [ToastPanel] = []
    private static let width: CGFloat = 340
    private static let gap: CGFloat = 8
    private static let systemBannerClearance: CGFloat = 100
    private static let seconds: TimeInterval = 6

    static func show(title: String, subtitle: String, body: String) {
        let panel = ToastPanel(title: title, subtitle: subtitle, body: body, width: width)
        panel.onClick = { [weak panel] in
            onClick()
            if let panel { dismiss(panel) }
        }
        live.append(panel)
        layout(animatingFrom: panel)
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak panel] in
            if let panel { dismiss(panel) }
        }
    }

    private static func dismiss(_ panel: ToastPanel) {
        guard let at = live.firstIndex(of: panel) else { return }
        live.remove(at: at)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 },
                                             completionHandler: { panel.orderOut(nil) })
        layout(animatingFrom: nil)
    }

    /// Newest at the top right, below the menu bar, older ones pushed down.
    private static func layout(animatingFrom fresh: ToastPanel?) {
        let here = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(here, $0.frame, false) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        // Below where macOS puts its own banners (same corner, about 80 pt tall): a Mac app that notifies for the same
        // message (WhatsApp, Slack) otherwise has its banner hidden under this one, and the two read as one broken banner.
        var top = area.maxY - systemBannerClearance
        for panel in live.reversed() {
            let size = panel.frame.size
            let origin = NSPoint(x: area.maxX - size.width - 12, y: top - size.height)
            if panel === fresh {
                panel.setFrameOrigin(NSPoint(x: origin.x + 40, y: origin.y))
                panel.alphaValue = 0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    panel.animator().setFrameOrigin(origin)
                    panel.animator().alphaValue = 1
                }
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    panel.animator().setFrameOrigin(origin)
                }
            }
            top = origin.y - gap
        }
    }
}

private final class ToastPanel: NSPanel {
    var onClick: () -> Void = {}

    init(title: String, subtitle: String, body: String, width: CGFloat) {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false

        func label(_ text: String, _ font: NSFont, _ color: NSColor, lines: Int) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: text)
            l.font = font; l.textColor = color
            l.maximumNumberOfLines = lines
            l.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping   // past the line cap it ends in …
            l.isSelectable = false
            l.preferredMaxLayoutWidth = width - 70   // icon, gaps and margins: lets a long body wrap before it is measured
            return l
        }
        let name = label("MacHands" + (subtitle.isEmpty ? "" : " · " + subtitle), .systemFont(ofSize: 11, weight: .medium),
                         .secondaryLabelColor, lines: 1)
        let head = label(title, .systemFont(ofSize: 13, weight: .semibold), .labelColor, lines: 1)
        let text = body.isEmpty ? [name, head] : [name, head, label(body, .systemFont(ofSize: 12), .labelColor, lines: 3)]
        let stack = NSStackView(views: text)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false

        let card = NSVisualEffectView()
        card.material = .popover; card.blendingMode = .behindWindow; card.state = .active
        card.wantsLayer = true
        card.layer?.cornerRadius = 14; card.layer?.masksToBounds = true
        card.addSubview(icon); card.addSubview(stack)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            icon.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            icon.widthAnchor.constraint(equalToConstant: 36), icon.heightAnchor.constraint(equalToConstant: 36),
            stack.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            card.widthAnchor.constraint(equalToConstant: width),
        ])
        card.layoutSubtreeIfNeeded()
        let height = max(card.fittingSize.height, 60)

        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = card
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .statusBar
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func mouseDown(with event: NSEvent) { onClick() }
}
