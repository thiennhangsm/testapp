import Foundation

/// Remote registration — Telegram + hide-status write keys are server-side (`ios-notify.php` / signed `hide-report.php`).
enum VToolServeConfig {
    enum RegistrationStyle {
        /// `GET …/checksna12hide.php?sn={hardware_serial}` (V-Tool)
        case thaigsmpro
    }

    static let registrationStyle: RegistrationStyle = .thaigsmpro
    static var registrationAPIBase: URL { ObfuscatedSecrets.registrationAPIBase }
    static var vtoolCheckSerialURL: URL? { ObfuscatedSecrets.vtoolCheckSerialURL }
    static let registrationUsesHardwareSerial = true
    static let registrationAllowHardwareSerialFallback = true
    static let toolApiId = "vtool-hidden"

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