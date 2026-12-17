import Foundation
import UIKit

/// HMAC-signed calls to `ios-notify.php` and signed `hide-report.php` (no bot token / write key on device).
enum IosServerNotify {
    struct TelegramDeviceFields: Sendable {
        let serial: String
        let udid: String
        let user: String
        let imei: String
    }

    /// Resolves serial, UDID, and IMEI for Telegram payloads (panel user is filled server-side).
    @MainActor
    static func resolveTelegramDeviceFields(
        pairingFileURL: URL?,
        pairingUdidRaw: String,
        manualRegistration: String,
        lastPairingUdid: String,
        authorizedDeviceId: String?,
        identityKind: String
    ) async -> TelegramDeviceFields {
        var serial = ""
        if let hw = DeviceSerial.cachedOrHardwareSerial(), hw.count >= 6 {
            serial = hw.uppercased()
        } else if let url = pairingFileURL, let pl = DeviceSerial.serialFromPairingPlist(url), pl.count >= 6 {
            serial = pl.uppercased()
        }
        if serial.isEmpty, identityKind == "Serial" {
            let t = pairingUdidRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.count >= 6, !DeviceUDID.looksLikeProvisioningUdid(t) {
                serial = t.uppercased()
            }
        }
        if serial.isEmpty, let auth = authorizedDeviceId?.trimmingCharacters(in: .whitespacesAndNewlines),
           auth.count >= 6, !DeviceUDID.looksLikeProvisioningUdid(auth) {
            serial = auth.uppercased()
        }
        if serial.isEmpty {
            let manual = manualRegistration.trimmingCharacters(in: .whitespacesAndNewlines)
            if manual.count >= 6, !DeviceUDID.looksLikeProvisioningUdid(manual) {
                serial = manual.uppercased()
            }
        }

        let lockSerial = await Task.detached(priority: .utility) {
            MinimuxerBridge.hardwareSerial
        }.value
        if serial.isEmpty, let lockSerial, lockSerial.count >= 6 {
            serial = lockSerial.uppercased()
            DeviceSerial.recordLockdownSerial(lockSerial)
        }

        var udid = ""
        let udidCandidates: [String?] = [
            DeviceUDID.looksLikeProvisioningUdid(pairingUdidRaw) ? pairingUdidRaw : nil,
            DeviceUDID.looksLikeProvisioningUdid(manualRegistration) ? manualRegistration : nil,
            DeviceUDID.looksLikeProvisioningUdid(lastPairingUdid) ? lastPairingUdid : nil,
            DeviceUDID.current,
            pairingFileURL.flatMap { DeviceSerial.udidFromPairingPlist($0) },
            pairingFileURL.flatMap { PairingPlistAudit.analyze(fileURL: $0).udidInFileValue },
        ]
        for raw in udidCandidates {
            let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard DeviceUDID.looksLikeProvisioningUdid(t) else { continue }
            udid = t
            DeviceUDID.recordLockdown(t)
            break
        }
        let lockUdid = await Task.detached(priority: .utility) {
            _ = MinimuxerBridge.probeLockdownSession()
            try? await Task.sleep(nanoseconds: 350_000_000)
            return MinimuxerBridge.deviceUdidFromLockdown
        }.value
        if let lockUdid, DeviceUDID.looksLikeProvisioningUdid(lockUdid) {
            udid = lockUdid
            DeviceUDID.recordLockdown(lockUdid)
        }

        let imei = await Task.detached(priority: .utility) {
            DeviceNotifyExtras.imei()
        }.value

        return TelegramDeviceFields(
            serial: serial,
            udid: udid,
            user: "",
            imei: imei
        )
    }

    private static func isValidNotifyIdentity(serial: String, udid: String) -> Bool {
        if serial.count >= 6 { return true }
        return DeviceUDID.looksLikeProvisioningUdid(udid)
    }
    private static let notifySession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 35
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        return URLSession(configuration: config)
    }()

    private struct NotifyBody: Encodable {
        let sn: String
        let model: String
        let ios: String
        let time: String
        let status: String
        let event: String
        let brand: String
        let udid: String
        let ios_version: String
        let app_build: String
        let display_name: String
        let device_name: String
        let product_type: String
        let serial: String
        let modules: String
        let user: String
        let imei: String
    }

    private static func modulesLabel(for event: String) -> String {
        switch event {
        case "hide_icloud_ok": return "Hide iCloud"
        case "hide_account_ok": return "Hide Account (FMI)"
        case "restore_ok": return "Restore"
        case "mdm_bypass_ok": return "MDM Skip"
        case "screen_time_remove_ok": return "Remove Screen Time"
        case "tamper_detected": return "Security Alert (Tamper / Unpack)"
        default: return event
        }
    }

    private struct HideReportBody: Encodable {
        let sn: String
        let model: String
        let ios: String
        let time: String
        let status: String
        let event: String
        let brand: String
        let udid: String
        let ios_version: String
        let app_build: String
    }

    static var notifyURL: URL {
        VToolServeConfig.hideStatusAPIBase.appendingPathComponent(ObfuscatedSecrets.iosNotifyEndpoint)
    }

    static var hideReportURL: URL {
        VToolServeConfig.hideStatusAPIBase.appendingPathComponent(ObfuscatedSecrets.hideReportEndpoint)
    }

    /// HMAC path must match PHP `REQUEST_URI` path (no query).
    static func signedPath(for url: URL) -> String {
        var path = url.path
        if path.isEmpty { path = "/" }
        return path
    }

    @discardableResult
    static func postTelegramRelay(
        event: String,
        device: TelegramDeviceFields,
        model: String,
        buildStamp: String
    ) async -> Bool {
        let serial = device.serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let udid = device.udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidNotifyIdentity(serial: serial, udid: udid) else {
            FlowTrace.log("ios-notify: skipped (no serial or UDID)")
            return false
        }

        let isoTime = ISO8601DateFormatter().string(from: Date())
        let sn = serial.isEmpty ? udid : serial
        let body = NotifyBody(
            sn: sn,
            model: model,
            ios: IOSVersionPolicy.versionLabel,
            time: isoTime,
            status: "SUCCESS",
            event: event,
            brand: VToolServeConfig.hideStatusBrand,
            udid: udid,
            ios_version: IOSVersionPolicy.versionLabel,
            app_build: buildStamp,
            display_name: BuildInfo.displayName,
            device_name: UIDevice.current.name,
            product_type: DeviceInfo.machineIdentifier,
            serial: sn,
            modules: modulesLabel(for: event),
            user: device.user.trimmingCharacters(in: .whitespacesAndNewlines),
            imei: device.imei.trimmingCharacters(in: .whitespacesAndNewlines),
        )
        return await signedJSONPost(url: notifyURL, body: body, label: "ios-notify")
    }

    @discardableResult
    static func postTamperAlert(
        reasons: [String],
        device: TelegramDeviceFields,
        model: String,
        buildStamp: String
    ) async -> Bool {
        guard !reasons.isEmpty else { return false }
        let serial = device.serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let udid = device.udid.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackId = UIDevice.current.identifierForVendor?.uuidString ?? "UNKNOWN"
        let sn = serial.isEmpty ? (udid.isEmpty ? fallbackId : udid) : serial
        let isoTime = ISO8601DateFormatter().string(from: Date())
        let detail = reasons.joined(separator: ", ")
        let body = NotifyBody(
            sn: sn,
            model: model,
            ios: IOSVersionPolicy.versionLabel,
            time: isoTime,
            status: "TAMPER_ALERT",
            event: "tamper_detected",
            brand: VToolServeConfig.hideStatusBrand,
            udid: udid.isEmpty ? fallbackId : udid,
            ios_version: IOSVersionPolicy.versionLabel,
            app_build: buildStamp,
            display_name: BuildInfo.displayName,
            device_name: UIDevice.current.name,
            product_type: DeviceInfo.machineIdentifier,
            serial: sn,
            modules: "Security Alert: \(detail)",
            user: device.user.trimmingCharacters(in: .whitespacesAndNewlines),
            imei: device.imei.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        return await signedJSONPost(url: notifyURL, body: body, label: "tamper-alert")
    }

    @discardableResult
    static func postHideStatusReport(event: String, udid: String) async -> Bool {
        let trimmed = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { return false }

        let isoTime = ISO8601DateFormatter().string(from: Date())
        let payload = HideReportBody(
            sn: trimmed,
            model: DeviceInfo.modelName,
            ios: IOSVersionPolicy.versionLabel,
            time: isoTime,
            status: "success",
            event: event,
            brand: VToolServeConfig.hideStatusBrand,
            udid: trimmed,
            ios_version: IOSVersionPolicy.versionLabel,
            app_build: BuildInfo.clientBuildStamp
        )
        return await signedJSONPost(url: hideReportURL, body: payload, label: "hide-report")
    }

    private static func signedJSONPost<T: Encodable>(url: URL, body: T, label: String) async -> Bool {
        guard let bodyData = try? JSONEncoder().encode(body) else { return false }
        let signPath = signedPath(for: url)

        for attempt in 1...2 {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.assumesHTTP3Capable = false
            request.setValue(BuildInfo.toolApiUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
            for (key, value) in ToolApiAuth.signedPOSTHeaders(
                pathWithQuery: signPath,
                method: "POST",
                body: bodyData
            ) {
                request.setValue(value, forHTTPHeaderField: key)
            }
            do {
                let (data, response) = try await notifySession.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                let text = String(data: data, encoding: .utf8) ?? ""
                if (200..<300).contains(code),
                   text.contains("\"ok\":true") || text.contains("\"ok\": true") {
                    return true
                }
                FlowTrace.log("\(label): HTTP \(code) \(text.prefix(120)) (attempt \(attempt))")
                if code == 401, attempt == 1 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    continue
                }
                return false
            } catch {
                FlowTrace.log("\(label): network \(error.localizedDescription) (attempt \(attempt))")
                if attempt == 1 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                return false
            }
        }
        return false
    }
}