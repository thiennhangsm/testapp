import Foundation

/// Request a full device reboot (TrollStore / privileged sideload contexts).
enum DeviceReboot {
    @MainActor
    static func trigger() -> Bool {
        VToolRebootDevice()
    }

    /// Full reboot via `RebootBridge`; NeoSpring fallback when private reboot APIs are blocked (V-Tool APP flow).
    @MainActor
    static func triggerWithFallback() -> Bool {
        if trigger() { return true }
        if NeoSpring.trigger() { return true }
        return VToolRebootNotifyHints()
    }
}