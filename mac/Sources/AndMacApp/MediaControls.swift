import AppKit
import AVFoundation

/// The transport bar under audio and video in the preview and the gallery: play/pause, the time bar, the clock
/// and mute. AVPlayerView's own inline bar is not used: its time bar did not react to clicks inside the preview
/// sheet, so this one is ours, and click, drag and keyboard on it are handled here.
@MainActor
final class MediaControls: NSView {
    static let height: CGFloat = 40

    private let player: AVPlayer
    private let fallbackDuration: TimeInterval
    private let play = NSButton()
    private let mute = NSButton()
    private let elapsed = MediaControls.clock()
    private let remaining = MediaControls.clock()
    private let bar = TimeBar()
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var ended: NSObjectProtocol?
    private var resumeAfterScrub = false

    init(player: AVPlayer, duration: TimeInterval) {
        self.player = player
        fallbackDuration = duration
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        layer?.cornerRadius = Radius.medium

        for b in [play, mute] {
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.contentTintColor = Theme.Stage.textNS
            b.focusRingType = .none
            b.target = self
            addSubview(b)
        }
        play.action = #selector(togglePlay)
        mute.action = #selector(toggleMute)
        play.setAccessibilityLabel("Play or pause")
        mute.setAccessibilityLabel("Mute")
        for l in [elapsed, remaining] { addSubview(l) }
        remaining.alignment = .right
        addSubview(bar)

        bar.onBegin = { [weak self] in self?.beginScrub() }
        bar.onMove = { [weak self] fraction, final in self?.scrub(to: fraction, final: final) }
        bar.onStep = { [weak self] seconds in self?.step(by: seconds) }

        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshIcons() }
        })
        observations.append(player.observe(\.isMuted, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshIcons() }
        })
        if let item = player.currentItem {
            observations.append(item.observe(\.duration, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            })
            ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(); self?.refreshIcons() }
            }
        }
        refresh()
        refreshIcons()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Call before the player goes away.
    func stop() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations = []
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
    }

    private static func clock() -> NSTextField {
        let l = NSTextField(labelWithString: "0:00")
        l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        l.textColor = Theme.Stage.textNS
        return l
    }

    private var duration: TimeInterval {
        let d = player.currentItem?.duration.seconds ?? 0
        return d.isFinite && d > 0 ? d : fallbackDuration
    }

    private var position: TimeInterval {
        let t = player.currentTime().seconds
        return t.isFinite ? max(0, t) : 0
    }

    private static func text(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds.rounded(.down)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func refresh() {
        guard !bar.dragging else { return }
        show(min(position, max(duration, position)))
    }

    private func show(_ t: TimeInterval) {
        let d = duration
        bar.value = d > 0 ? min(1, max(0, t / d)) : 0
        elapsed.stringValue = Self.text(t)
        remaining.stringValue = d > 0 ? "-" + Self.text(max(0, d - t)) : "--:--"
        bar.setAccessibilityValue("\(Self.text(t)) of \(Self.text(d))")
    }

    private func refreshIcons() {
        func symbol(_ name: String, _ label: String) -> NSImage? {
            NSImage(systemSymbolName: name, accessibilityDescription: label)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        }
        let playing = player.timeControlStatus != .paused
        play.image = symbol(playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play")
        mute.image = symbol(player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", player.isMuted ? "Unmute" : "Mute")
    }

    // MARK: Actions

    @objc func togglePlay() {
        if player.timeControlStatus != .paused { return player.pause() }
        if duration > 0, position >= duration - 0.25 { player.seek(to: .zero) }
        player.play()
    }

    @objc private func toggleMute() { player.isMuted.toggle() }

    private func beginScrub() {
        resumeAfterScrub = player.timeControlStatus != .paused
        player.pause()
    }

    /// While dragging the player follows loosely, which is quick over the network. On release it lands on the
    /// exact spot and plays on if it was playing.
    private func scrub(to fraction: Double, final: Bool) {
        let t = fraction * duration
        show(t)
        let target = CMTime(seconds: t, preferredTimescale: 600)
        if final {
            let resume = resumeAfterScrub
            resumeAfterScrub = false
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                guard resume else { return }
                Task { @MainActor in self?.player.play() }
            }
        } else {
            player.seek(to: target, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity)
        }
    }

    private func step(by seconds: TimeInterval) {
        let t = min(max(0, position + seconds), duration)
        show(t)
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let pad = Space.m, button: CGFloat = 28, label: CGFloat = 48
        let y = (bounds.height - button) / 2
        play.frame = NSRect(x: pad, y: y, width: button, height: button)
        mute.frame = NSRect(x: bounds.width - pad - button, y: y, width: button, height: button)
        for l in [elapsed, remaining] { l.sizeToFit() }
        let labelY = (bounds.height - elapsed.frame.height) / 2
        elapsed.frame = NSRect(x: play.frame.maxX + Space.s, y: labelY, width: label, height: elapsed.frame.height)
        remaining.frame = NSRect(x: mute.frame.minX - Space.s - label, y: labelY, width: label, height: remaining.frame.height)
        let x = elapsed.frame.maxX + Space.xs
        bar.frame = NSRect(x: x, y: 0, width: max(0, remaining.frame.minX - Space.xs - x), height: bounds.height)
    }

    // The bar sits over the picture: a click on it must not fall through to "click the video to pause".
    override func mouseDown(with event: NSEvent) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The time bar: a click jumps there, a drag scrubs, arrow keys step. Reports a fraction 0…1.
@MainActor
private final class TimeBar: NSView {
    var value: Double = 0 { didSet { if !dragging { needsDisplay = true } } }
    private(set) var dragging = false
    var onBegin: () -> Void = {}
    var onMove: (Double, Bool) -> Void = { _, _ in }
    var onStep: (TimeInterval) -> Void = { _ in }

    private var shown: Double = 0
    private var hovering = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Position")
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private var track: NSRect {
        let inset: CGFloat = 7
        return NSRect(x: inset, y: bounds.midY - 2, width: max(0, bounds.width - inset * 2), height: 4)
    }

    private func fraction(_ event: NSEvent) -> Double {
        let t = track
        guard t.width > 0 else { return 0 }
        return min(1, max(0, Double((convert(event.locationInWindow, from: nil).x - t.minX) / t.width)))
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        onBegin()
        let f = fraction(event)
        shown = f
        needsDisplay = true
        onMove(f, false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let f = fraction(event)
        shown = f
        needsDisplay = true
        onMove(f, false)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        let f = fraction(event)
        shown = f
        dragging = false
        needsDisplay = true
        onMove(f, true)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onStep(-5)
        case 124: onStep(5)
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformIncrement() -> Bool { onStep(5); return true }
    override func accessibilityPerformDecrement() -> Bool { onStep(-5); return true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let t = track
        let f = dragging ? shown : value
        NSColor.white.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: t, xRadius: 2, yRadius: 2).fill()
        var done = t
        done.size.width = t.width * f
        Theme.Stage.textNS.setFill()
        NSBezierPath(roundedRect: done, xRadius: 2, yRadius: 2).fill()
        let knob: CGFloat = dragging || hovering ? 14 : 10
        let k = NSRect(x: t.minX + t.width * f - knob / 2, y: bounds.midY - knob / 2, width: knob, height: knob)
        Theme.Stage.highlightNS.setFill()
        NSBezierPath(ovalIn: k).fill()
    }
}
