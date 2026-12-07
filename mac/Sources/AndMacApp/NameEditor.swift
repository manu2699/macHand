import AppKit
import AndMacCore

/// The text field a rename is typed into, laid over the name it replaces, in either view. Return or clicking
/// away keeps the new name, Esc keeps the old one.
@MainActor
final class NameEditor: NSTextField, NSTextFieldDelegate {
    let entry: FileEntry
    private var done: ((String?) -> Void)?

    init(_ entry: FileEntry, frame: NSRect, centred: Bool, done: @escaping (String?) -> Void) {
        self.entry = entry
        self.done = done
        super.init(frame: frame)
        stringValue = entry.name
        font = centred ? Fonts.label : Fonts.body
        alignment = centred ? .center : .natural
        isBordered = true
        bezelStyle = .squareBezel
        usesSingleLineMode = true
        cell?.isScrollable = true
        delegate = self
        setAccessibilityLabel("Name")
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Takes the keyboard with the part before the extension selected.
    func begin() {
        window?.makeFirstResponder(self)
        currentEditor()?.selectedRange = NSRange(location: 0, length: Names.stemLength(entry.name, isFolder: entry.kind == .directory))
    }

    func finish(keeping: Bool) {
        guard let done else { return }
        self.done = nil
        let name = stringValue
        let hadKeyboard = currentEditor() != nil
        let back = superview
        removeFromSuperview()
        if hadKeyboard { back?.window?.makeFirstResponder(back) }
        done(keeping && !name.isEmpty ? name : nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): finish(keeping: true)
        case #selector(NSResponder.cancelOperation(_:)): finish(keeping: false)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) { finish(keeping: true) }
}

/// Finder's second, slower click: on the name of the only selected item it starts a rename. A double-click, a
/// drag or any other click in between calls it off.
@MainActor
final class ClickToRename {
    private var pending: DispatchWorkItem?

    func cancel() { pending?.cancel(); pending = nil }

    func clicked(_ event: NSEvent, onSelectedName: Bool, then start: @escaping () -> Void) {
        cancel()
        guard onSelectedName, event.clickCount == 1,
              event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty else { return }
        let work = DispatchWorkItem(block: start)
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval + 0.1, execute: work)
    }
}
