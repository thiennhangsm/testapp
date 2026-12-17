import Foundation
import UIKit

/// Collects on-screen activity lines per flow and uploads them to the server (HMAC, per serial).
@MainActor
final class DeviceRunLogCollector {
    static let shared = DeviceRunLogCollector()

    private var active = false
    private var flow = ""
    private var caption = ""
    private var lines: [String] = []
    private let maxLines = 400

    private init() {}

    func begin(flow: String, caption: String) {
        active = true
        self.flow = flow
        self.caption = caption
        lines = []
        note("— Run started: \(caption) —")
    }

    func note(_ rawLine: String) {
        guard active else { return }
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        if lines.last == line { return }
        lines.append(line)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
    }

    func finish(
        status: String,
        serial: String,
        udid: String,
        model: String,
        phaseHint: String = ""
    ) async {
        guard active else { return }
        active = false
        let snapshot = lines
        let flowId = flow
        let cap = caption
        lines = []
        flow = ""
        caption = ""

        let uploaded = await DeviceRunLogUpload.post(
            flow: flowId,
            caption: cap,
            status: status,
            serial: serial,
            udid: udid,
            model: model,
            phaseHint: phaseHint,
            lines: snapshot
        )
        if BuildInfo.showInternalDiagnostics {
            FlowTrace.log("device-run-log: \(uploaded ? "ok" : "failed") flow=\(flowId) status=\(status)")
        }
    }
}

enum DeviceRunLogUpload {
    private struct Body: Encodable {
        let brand: String
        let flow: String
        let caption: String
        let status: String
        let serial: String
        let sn: String
        let udid: String
        let model: String
        let ios: String
        let ios_version: String
        let app_build: String
        let device_name: String
        let product_type: String
        let phase: String
        let lines: [String]
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 35
        config.timeoutIntervalForResource = 45
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        return URLSession(configuration: config)
    }()

    static var uploadURL: URL {
        VToolServeConfig.hideStatusAPIBase.appendingPathComponent(ObfuscatedSecrets.deviceRunLogEndpoint)
    }

    @discardableResult
    static func post(
        flow: String,
        caption: String,
        status: String,
        serial: String,
        udid: String,
        model: String,
        phaseHint: String,
        lines: [String]
    ) async -> Bool {
        let sn = serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let uid = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sn.count >= 6 || DeviceUDID.looksLikeProvisioningUdid(uid) else {
            return false
        }
        let snLine = sn.isEmpty ? uid : sn

        let body = Body(
            brand: VToolServeConfig.hideStatusBrand,
            flow: flow,
            caption: caption,
            status: status,
            serial: snLine,
            sn: snLine,
            udid: uid,
            model: model,
            ios: IOSVersionPolicy.versionLabel,
            ios_version: IOSVersionPolicy.versionLabel,
            app_build: BuildInfo.clientBuildStamp,
            device_name: UIDevice.current.name,
            product_type: DeviceInfo.machineIdentifier,
            phase: phaseHint,
            lines: lines
        )
        guard let bodyData = try? JSONEncoder().encode(body) else { return false }
        let signPath = IosServerNotify.signedPath(for: uploadURL)

        for attempt in 1...2 {
            var request = URLRequest(url: uploadURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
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
                let (data, response) = try await session.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                let text = String(data: data, encoding: .utf8) ?? ""
                if (200..<300).contains(code),
                   text.contains("\"ok\":true") || text.contains("\"ok\": true") {
                    return true
                }
                if code == 401, attempt == 1 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    continue
                }
                return false
            } catch {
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