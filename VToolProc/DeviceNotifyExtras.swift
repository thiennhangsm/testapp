import Foundation
import Darwin

/// Optional device fields for Telegram / server notify (best-effort on sideloaded IPAs).
enum DeviceNotifyExtras {
    private typealias MGCopyAnswerFunc = @convention(c) (CFString) -> Unmanaged<CFString>?

    static func imei() -> String {
        for key in [
            "InternationalMobileEquipmentIdentity",
            "InternationalMobileEquipmentIdentity2",
            "MobileEquipmentIdentifier",
            "IMEI",
        ] {
            if let s = mobileGestaltString(key), looksLikeIMEI(s) {
                return normalizeIMEIDigits(s)
            }
        }
        return ""
    }

    private static func normalizeIMEIDigits(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        guard digits.count >= 14, digits.count <= 17 else { return "" }
        return digits
    }

    private static func looksLikeIMEI(_ raw: String) -> Bool {
        let digits = raw.filter(\.isNumber)
        guard digits.count >= 14, digits.count <= 17 else { return false }
        return digits.count == raw.filter { $0.isNumber || $0 == " " }.count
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