import Foundation

extension StreamSettings.MenuShortcut {
    /// The buttons that open the stream menu when held for 0.6 s (UX_SPEC §3.6, §3.8).
    public var buttons: ControllerState.Buttons {
        switch self {
        case .optionsCreate: [.options, .create]
        case .holdTouchpad: [.touchpad]
        }
    }
}

/// Whether to show touch controls when a stream starts: only with no controller. The default setting
/// shows them straight away (the old one-time "Show touch controls?" offer was easy to miss, and then
/// they stayed hidden, leaving no way to play). "Never" still hides them; the stream menu toggles them.
public enum TouchControlsPolicy {
    public enum Decision: Equatable, Sendable {
        case show, hide, ask
    }

    public static func atStreamStart(
        setting: StreamSettings.TouchControls,
        controllerConnected: Bool,
        alreadyAsked: Bool
    ) -> Decision {
        if controllerConnected { return .hide }
        switch setting {
        case .never: return .hide
        case .always: return .show
        case .ask: return .show
        }
    }
}
