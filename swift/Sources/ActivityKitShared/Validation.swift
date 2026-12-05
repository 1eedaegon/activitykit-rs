import Foundation

extension EndPolicy {
    /// Any time from 1970 on: the system removes the ended activity at it or four hours after the end, whichever comes
    /// first, and a past time removes it at once.
    public func validate() throws {
        if ["default", "immediate"].contains(kind), at == nil { return }
        guard kind == "after", let at = at, at >= 0 else {
            throw ActivityFailure("INVALID_INPUT", "Invalid dismissal policy.")
        }
    }
}

/// ActivityKit's limits: about 4 KB of encoded attributes and 4 KB of encoded content state, each on its own.
public enum PayloadLimit {
    /// A start's attributes and first content together, a stricter check than ActivityKit's.
    public static let bytes = 4096
    /// An update's or an end's content state. ActivityKit dropped content states from 4007 bytes (of this layer's
    /// encoding) on iOS 18.0 and from about 4100 on iOS 16.2 and 26.3, without an error: the check keeps below both.
    public static let stateBytes = 3900
}
