import Foundation
import Darwin

enum DeviceSerial {
    enum Source: String {
        case iokit = "IOKit"
        case mobileGestalt = "MobileGestalt"
        case pairingPlist = "Pairing export"
        case pairingUdid = "Pairing UDID"
        case pasted = "Settings → About"
        case lockdown = "Lockdown"
        case none = "Unavailable"
    }

    /// Hardware / pasted serial only — never substitutes pairing-file UDID (show UDID via `maskedUdidFromPairingFile`).
    static func displaySerial(pairingFile: URL?, manualFromAbout: String? = nil) -> (value: String, isHardware: Bool, source: Source) {
        if let hw = hardwareSerial() {
            return (hw, true, lastResolvedSource)
        }
        if let pasted = normalizedManualSerial(manualFromAbout) {
            return (pasted, true, .pasted)
        }
        if let url = pairingFile, let exported = serialFromPairingPlist(url) {
            return (exported, true, .pairingPlist)
        }
        if let udid = DeviceUDID.current, !udid.isEmpty {
            return (udid, false, .mobileGestalt)
        }
        return ("—", false, .none)
    }

    static func maskedUdidFromPairingFile(_ url: URL?) -> (full: String, masked: String)? {
        guard let url, let full = udidFromPairingPlist(url), !full.isEmpty else { return nil }
        let masked = full.count > 8 ? "…" + String(full.suffix(8)) : "…\(full)"
        return (full, masked)
    }

    private static func normalizedManualSerial(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard looksLikeDeviceSerial(t) else { return nil }
        return t
    }

    static func udidFromPairingPlist(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let u = (plist["UDID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !u.isEmpty
        else { return nil }
        return u
    }

    private(set) static var lastResolvedSource: Source = .none

    static var isHardwareSerial: Bool {
        hardwareSerial() != nil
    }

    static func serialFromPairingPlist(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        for key in ["SerialNumber", "Serial", "serial"] {
            if let s = plist[key] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            }
        }
        return nil
    }

    private static let gestaltSerialKeys = [
        "SerialNumber",
        "MLBSerialNumber",
        "DieId",
        "ChipSerialNo",
    ]

    /// Reads the factory serial on-device (Gestalt first on iOS 27+; IOKit fallback).
    static func hardwareSerial() -> String? {
        if IOSVersionPolicy.prefersGestaltSerialForRegistration {
            if let s = gestaltHardwareSerial() { return s }
            if let s = iokitPlatformSerial() {
                lastResolvedSource = .iokit
                return s
            }
        } else {
            if let s = iokitPlatformSerial() {
                lastResolvedSource = .iokit
                return s
            }
            if let s = gestaltHardwareSerial() { return s }
        }
        lastResolvedSource = .none
        return nil
    }

    private static func gestaltHardwareSerial() -> String? {
        for key in gestaltSerialKeys {
            if let s = mobileGestaltString(key), looksLikeDeviceSerial(s) {
                lastResolvedSource = .mobileGestalt
                return s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            }
        }
        return nil
    }

    /// Short retry loop — Gestalt/IOKit can return empty for a few hundred ms after cold launch on iOS 27.x.
    static func hardwareSerialWithRetries(
        attempts: Int = 12,
        intervalNanoseconds: UInt64 = 250_000_000
    ) async -> String? {
        if let fast = cachedOrHardwareSerial(), looksLikeDeviceSerial(fast) {
            return fast.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        for attempt in 0..<attempts {
            await Task.yield()
            if let raw = cachedOrHardwareSerial() ?? hardwareSerial() ?? lockdownSerialIfAvailable(),
               looksLikeDeviceSerial(raw) {
                let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                recordLockdownSerial(normalized)
                return normalized
            }
            if attempt + 1 < attempts {
                try? await Task.sleep(nanoseconds: intervalNanoseconds)
            }
        }
        return nil
    }

    private static let persistedSerialKey = "vtool.cachedHardwareSerial"

    static func recordLockdownSerial(_ value: String?) {
        guard let value, looksLikeDeviceSerial(value) else { return }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        lastResolvedSource = .lockdown
        cachedLockdownSerial = normalized
        UserDefaults.standard.set(normalized, forKey: persistedSerialKey)
    }

    private static var cachedLockdownSerial: String?

    /// Lockdown / minimuxer serial without starting a full hide session.
    static func lockdownSerialIfAvailable() -> String? {
        guard MinimuxerBridge.isLinked,
              let s = MinimuxerBridge.hardwareSerial,
              looksLikeDeviceSerial(s) else { return nil }
        recordLockdownSerial(s)
        return cachedLockdownSerial
    }

    /// Reads Serial injected via MDM Managed App Configuration (`com.apple.configuration.managed`).
    static func managedConfigSerial() -> String? {
        guard let managed = UserDefaults.standard.dictionary(forKey: "com.apple.configuration.managed") else {
            return nil
        }
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))
        for key in ["DeviceSerial", "SerialNumber", "VToolSerial", "VToolDeviceSerial", "serial", "sn", "SN"] {
            if let raw = managed[key] as? String {
                let t = raw.trimmingCharacters(in: trimSet).uppercased()
                if looksLikeDeviceSerial(t) { return t }
            }
        }
        return nil
    }

    static func cachedOrHardwareSerial() -> String? {
        if let injected = VToolServeConfig.injectedSerial, looksLikeDeviceSerial(injected) {
            return injected
        }
        if let managed = managedConfigSerial() {
            recordLockdownSerial(managed)
            return managed
        }
        if let c = cachedLockdownSerial { return c }
        if let stored = UserDefaults.standard.string(forKey: persistedSerialKey),
           looksLikeDeviceSerial(stored) {
            cachedLockdownSerial = stored.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            lastResolvedSource = .lockdown
            return cachedLockdownSerial
        }
        if let hw = hardwareSerial() {
            let normalized = hw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            cachedLockdownSerial = normalized
            UserDefaults.standard.set(normalized, forKey: persistedSerialKey)
            return normalized
        }
        return lockdownSerialIfAvailable()
    }

    private static func looksLikeDeviceSerial(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 6, t.count <= 32 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        return t.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func iokitPlatformSerial() -> String? {
        guard let cstr = kratius_platform_serial_cstr(), cstr.pointee != 0 else { return nil }
        let s = String(cString: cstr)
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))
        let t = s.trimmingCharacters(in: trimSet).uppercased()
        guard looksLikeDeviceSerial(t) else { return nil }
        return t
    }

    private typealias MGCopyAnswerFunc = @convention(c) (CFString) -> Unmanaged<CFString>?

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