import Foundation

/// Request a full device reboot (TrollStore / privileged sideload contexts).
enum DeviceReboot {
    @MainActor
    static func trigger() -> Bool {
        KratiusRebootDevice()
    }
}