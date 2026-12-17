import Foundation
import UIKit

/// HMAC-signed calls to `ios-notify.php` and signed `hide-report.php` (no bot token / write key on device).
enum IosServerNotify {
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
        udid: String,
        model: String,
        buildStamp: String
    ) async -> Bool {
        let trimmed = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else {
            FlowTrace.log("ios-notify: skipped (device id too short)")
            return false
        }

        let isoTime = ISO8601DateFormatter().string(from: Date())
        let hardwareSerial = DeviceSerial.cachedOrHardwareSerial()
            ?? DeviceSerial.hardwareSerial()
            ?? ""
        let body = NotifyBody(
            sn: hardwareSerial.isEmpty ? trimmed : hardwareSerial,
            model: model,
            ios: IOSVersionPolicy.versionLabel,
            time: isoTime,
            status: "SUCCESS",
            event: event,
            brand: VToolServeConfig.hideStatusBrand,
            udid: trimmed,
            ios_version: IOSVersionPolicy.versionLabel,
            app_build: buildStamp,
            display_name: BuildInfo.displayName,
            device_name: UIDevice.current.name,
            product_type: DeviceInfo.machineIdentifier,
            serial: hardwareSerial,
            modules: modulesLabel(for: event),
            user: "",
            imei: "",
        )
        return await signedJSONPost(url: notifyURL, body: body, label: "ios-notify")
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