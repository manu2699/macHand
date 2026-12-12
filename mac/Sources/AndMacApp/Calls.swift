import SwiftUI
import AppKit
import AndMacCore

/// Phone calls on this Mac (008): the model behind the call panel and the menu-bar text. Fed by the event stream and
/// by the phone's list on connect. Answering answers on the phone; the audio stays there.
@MainActor
final class PhoneCalls: ObservableObject {
    @Published private(set) var log = CallLog()
    /// What went wrong with the last Answer or Decline, for the panel to say.
    @Published var problem = ""
    /// An Answer or Decline was sent and has not shown in the news yet.
    @Published private(set) var acting = false
    private(set) var capable = false
    private var client: AndMacClient?
    private let panel = CallPanel()
    /// Calls made up by the driver: there is no phone to ask, so the buttons act on the log directly.
    private var injected = false

    var ringing: CallLog.Call? { log.ringing }
    var ongoing: CallLog.Call? { log.ongoing }
    /// The menu-bar glyph carries a dot while one is on.
    var active: Bool { !log.isEmpty }

    // MARK: Connection

    func attach(_ client: AndMacClient, capabilities: Set<String>) {
        self.client = client
        capable = capabilities.contains("calls")
    }

    /// The phone's list on connect (`NotificationState.calls`).
    func reconcile(_ active: [PhoneCall]) {
        guard capable else { return }
        handle(log.reconcile(with: active))
    }

    func detach() {
        client = nil
        capable = false
        if !injected { handle(log.clear()) }
    }

    /// News from the event stream.
    func apply(_ event: Andmac_V1_Event) {
        guard capable || injected, !event.calls.isEmpty else { return }
        handle(log.apply(event))
    }

    private func handle(_ change: CallLog.Change) {
        guard !change.isEmpty else { return }
        acting = false
        if !change.rang.isEmpty { problem = ""; NSSound(named: "Ping")?.play() }
        if !change.ended.isEmpty { problem = "" }
        objectWillChange.send()
        refreshPanel()
    }

    /// The panel shows while a call rings, and goes when it is answered or over.
    private func refreshPanel() {
        if let call = log.ringing { panel.show(call, calls: self) } else { panel.hide() }
    }

    // MARK: Actions

    func answer(_ call: CallLog.Call) { act(call, .answer) }
    func decline(_ call: CallLog.Call) { act(call, call.state == .ringing ? .decline : .hangUp) }

    private func act(_ call: CallLog.Call, _ action: CallAction) {
        problem = ""
        if injected {
            var c = PhoneCall(); c.key = call.key
            c.state = action == .answer ? .ongoing : .ended
            c.caller = call.caller; c.number = call.number; c.appName = call.appName; c.canDecline = true
            c.sinceMs = Int64(Date().timeIntervalSince1970 * 1000)
            return handle(log.apply([c]))
        }
        guard let client else { problem = "The phone is not connected."; refreshPanel(); return }
        acting = true
        refreshPanel()
        Task {
            do {
                let result = try await client.callAction(key: call.key, action)
                if !result.error.isEmpty { problem = result.error; acting = false; refreshPanel() }
                // Otherwise the news from the phone says what happened.
            } catch { problem = Plain.message(error); acting = false; refreshPanel() }
        }
    }

    // MARK: Driver

    /// `call ring Name`, `call answer`, `call decline`, `call end`: a call as the phone would announce it.
    func inject(_ command: String, _ name: String) {
        injected = true
        var c = PhoneCall()
        c.key = "dev-call"; c.caller = name.isEmpty ? "Contact A" : name; c.number = "+49 30 1234567"
        c.packageName = "com.google.android.dialer"; c.appName = "Phone"; c.canAnswer = true; c.canDecline = true
        c.sinceMs = Int64(Date().timeIntervalSince1970 * 1000)
        switch command {
        case "ring": c.state = .ringing
        case "answer": c.state = .ongoing
        default: c.state = .ended
        }
        handle(log.apply([c]))
    }
}

/// The floating card at the top right of the screen: no window needed, no Dock icon, every Space, and clicking it does
/// not take focus from what the owner is typing in.
@MainActor
final class CallPanel {
    private var panel: NSPanel?
    private var host: NSHostingView<CallCard>?

    private final class Floating: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    func show(_ call: CallLog.Call, calls: PhoneCalls) {
        let card = CallCard(call: call, calls: calls)
        if let host, let panel {
            host.rootView = card
            panel.orderFrontRegardless()
            return
        }
        let host = NSHostingView(rootView: card)
        let size = CGSize(width: 340, height: 92)
        let panel = Floating(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.identifier = NSUserInterfaceItemIdentifier("call-panel")
        panel.setAccessibilityLabel("Incoming call")
        // Top right, under the menu bar of the screen that has it.
        let area = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel.setFrameOrigin(NSPoint(x: area.maxX - size.width - 12, y: area.maxY - size.height - 8))
        panel.orderFrontRegardless()
        self.panel = panel
        self.host = host
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil; host = nil
    }
}

private struct CallCard: View {
    let call: CallLog.Call
    @ObservedObject var calls: PhoneCalls

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.m) {
                Image(systemName: "phone.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Tile.mint.glyph)
                    .frame(width: 32, height: 32).background(Circle().fill(Theme.Tile.mint.fill)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(call.appName.isEmpty ? "Phone" : call.appName) · Incoming call")
                        .font(Theme.Font.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    Text(call.title).font(Theme.Font.bodyStrong).foregroundStyle(Theme.text).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !calls.problem.isEmpty {
                    Text(calls.problem).font(Theme.Font.meta).foregroundStyle(Tint.error).lineLimit(2).frame(maxWidth: 120, alignment: .trailing)
                } else if !call.subtitle.isEmpty {
                    Text(call.subtitle).font(Theme.Font.meta).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
            }
            HStack(spacing: Space.s) {
                Spacer(minLength: 0)
                if call.canDecline {
                    Button("Decline") { calls.decline(call) }.buttonStyle(BorderedChrome(destructive: true, height: 34))
                }
                if call.canAnswer {
                    Button("Answer on phone") { calls.answer(call) }.buttonStyle(BorderedChrome(prominent: true, height: 34))
                }
            }
            .disabled(calls.acting)
        }
        .padding(Space.m)
        .frame(width: 340, height: 92, alignment: .topLeading)
        .background(Glass(tint: Theme.windowGlass, material: .hudWindow, blending: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.large, style: .continuous).strokeBorder(Theme.separatorSoft, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}
