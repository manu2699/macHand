/// What a drag out of the window does to the original on the phone.
public enum DragOut {
    /// Finder's rule around the user's default: Option forces a copy, Command forces a move. Option wins when
    /// both are held, because a copy loses nothing.
    public static func moves(byDefault: Bool, option: Bool, command: Bool) -> Bool {
        if option { return false }
        return command || byDefault
    }
}

/// The keys held during one drag. The drag's end is reported after the drop, by which time ⌥ may already be up,
/// so they are watched while the mouse button is still down and the last sight of them counts.
public struct DragKeys: Sendable {
    private var option = false, command = false

    public init() {}

    public mutating func sample(option: Bool, command: Bool, buttonDown: Bool) {
        guard buttonDown else { return }
        self.option = option
        self.command = command
    }

    public func moves(byDefault: Bool, optionNow: Bool, commandNow: Bool) -> Bool {
        DragOut.moves(byDefault: byDefault, option: option || optionNow, command: command || commandNow)
    }
}
