import Foundation

/// Remote registration â€” Telegram + hide-status write keys are server-side (`ios-notify.php` / signed `hide-report.php`).
enum VToolServeConfig {
    enum RegistrationStyle {
        /// `GET â€¦/?action=checkSerial&SerialNumber={udid}`
        case skynet
        /// `GET â€¦/check_serial.php?serial={hardware_serial}`
        case kratiusServeme
        /// `GET â€¦/checksna12hide.php?sn={hardware_serial}` (V-Tool)
        case thaigsmpro
    }

#if I3U_FLAVOR
    static let registrationStyle: RegistrationStyle = .skynet
    static var registrationAPIBase: URL { ObfuscatedSecrets.registrationAPIBase }
    static var vtoolCheckSerialURL: URL? { nil }
    static let registrationUsesHardwareSerial = false
    static let registrationAllowHardwareSerialFallback = false
    static let toolApiId = "i3u-hidden"
#else
    static let registrationStyle: RegistrationStyle = .thaigsmpro
    static var registrationAPIBase: URL { ObfuscatedSecrets.registrationAPIBase }
    static var vtoolCheckSerialURL: URL? { ObfuscatedSecrets.vtoolCheckSerialURL }
    static let registrationUsesHardwareSerial = true
    static let registrationAllowHardwareSerialFallback = true
    static let toolApiId = "vtool-hidden"
#endif

    static var injectedSerial: String? {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))
        for key in ["DeviceSerial", "VToolSerial", "X1ProSerial", "KratiusSerial"] {
            if let plistVal = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
                .trimmingCharacters(in: trimSet),
               plistVal.count >= 6,
               !plistVal.hasPrefix("__VTOOL_"),
               !plistVal.hasPrefix("__X1PRO_"),
               !plistVal.hasPrefix("__KRATIUS_") {
                return plistVal.uppercased()
            }
        }
        return nil
    }

    static let enforceRegistration = true
    static let cacheAuthorizedUDID = true

    static var registrationCacheDefaultsKey: String {
        "registration.authorized.\(BuildInfo.hideStatusBrand)"
    }

    static var hideStatusAPIBase: URL { ObfuscatedSecrets.hideStatusAPIBase }

    static var hideStatusBrand: String { BuildInfo.hideStatusBrand }

    static let hideStatusReportingEnabled = true

    static var toolApiSecret: String { ObfuscatedSecrets.toolApiSecret }

    static let accounts3MakerURL = URL(string: "https://kratius.online/Maker/Accounts3.sqlite")!
    static let accounts3MakerSignPath = "/Maker/Accounts3.sqlite"
}