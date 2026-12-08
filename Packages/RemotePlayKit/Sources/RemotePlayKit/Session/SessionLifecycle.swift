import Foundation

/// How long a session survives the app leaving the foreground, and how reconnects wait for the console.
/// Pure timing logic, so it can be tested; the app supplies the clock and the platform's limits.
public enum SessionLifecycle {
    /// Time kept back from iOS's background budget so rest mode + DISCONNECT + close finish before suspension.
    public static let teardownReserve: Duration = .seconds(4)

    /// When to start the clean teardown after leaving the foreground.
    /// - grace: the user's "Keep session when I leave" (nil = off → tear down now).
    /// - backgroundBudget: iOS's remaining background time (nil on macOS, which doesn't suspend).
    public static func teardownDelay(grace: Duration?, backgroundBudget: Duration?) -> Duration {
        guard let grace else { return .zero }
        guard let budget = backgroundBudget else { return grace }
        return max(.zero, min(grace, budget - teardownReserve))
    }

    /// Waits between init attempts when the console still holds the previous session
    /// ("connection refused" or 0x80108b10 "in use"): about 15 s in total, then give up.
    public static let reconnectDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(3), .seconds(4), .seconds(5)]

    /// Errors worth retrying: the console refusing TCP or reporting Remote Play in use. S-011 pairing.md 4.
    public static func isRetryable(_ error: Error) -> Bool {
        if case RegistrationError.console(reason: 0x8010_8B10) = error { return true }
        if case RegistrationError.network(let text) = error, text.localizedCaseInsensitiveContains("refused") { return true }
        if let posix = error as? POSIXError, posix.code == .ECONNREFUSED { return true }
        return String(describing: error).localizedCaseInsensitiveContains("refused")
    }
}

extension StreamSettings {
    /// "Keep session when I leave".
    public enum KeepSession: Int, Sendable, Codable, CaseIterable, Identifiable {
        case off = 0, s15 = 15, s30 = 30, m1 = 60, m5 = 300
        public var id: Self { self }
        public var title: String {
            switch self {
            case .off: "Off"
            case .s15: "15 seconds"
            case .s30: "30 seconds"
            case .m1: "1 minute"
            case .m5: "5 minutes"
            }
        }
        public var duration: Duration? { self == .off ? nil : .seconds(rawValue) }
    }
}
