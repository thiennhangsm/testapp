import Foundation
import Darwin

/// Optional device fields for Telegram / server notify (best-effort on sideloaded IPAs).
enum DeviceNotifyExtras {
    private typealias MGCopyAnswerFunc = @convention(c) (CFString) -> Unmanaged<CFString>?

    static func imei() -> String {
        for key in [
            "InternationalMobileEquipmentIdentity",
            "MobileEquipmentIdentifier",
            "IMEI",
            "IntegratedCircuitCardIdentity",
        ] {
            if let s = mobileGestaltString(key), looksLikeIMEI(s) {
                return s
            }
        }
        return ""
    }

    /// Primary Apple ID / account label when MobileGestalt exposes it.
    static func appleAccountUser() -> String {
        for key in ["AppleID", "AppleIDAlt", "SignedOutAppleID", "PrimaryAppleID", "Nickname"] {
            if let s = mobileGestaltString(key), looksLikeAccountUser(s) {
                return s
            }
        }
        return ""
    }

    private static func looksLikeIMEI(_ raw: String) -> Bool {
        let digits = raw.filter(\.isNumber)
        guard digits.count >= 14, digits.count <= 17 else { return false }
        return digits.count == raw.filter { $0.isNumber || $0 == " " }.count
    }

    private static func looksLikeAccountUser(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 3, t.count <= 128 else { return false }
        if t.contains("@") { return true }
        return t.rangeOfCharacter(from: .letters) != nil
    }

    private static func mobileGestaltString(_ key: String) -> String? {
        guard let handle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY) else {
            return nil
        }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "MGCopyAnswer") else { return nil }
        let copyAnswer = unsafeBitCast(symbol, to: MGCopyAnswerFunc.self)
        guard let unmanaged = copyAnswer(key as CFString) else { return nil }
        let value = unmanaged.takeRetainedValue() as String
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}