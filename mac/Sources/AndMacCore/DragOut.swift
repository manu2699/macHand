/// What a drag out of the window does to the original on the phone.
public enum DragOut {
    /// Finder's rule around the user's default: Option forces a copy, Command forces a move. Option wins when
    /// both are held, because a copy loses nothing.
    public static func moves(byDefault: Bool, option: Bool, command: Bool) -> Bool {
        if option { return false }
        return command || byDefault
    }
}
