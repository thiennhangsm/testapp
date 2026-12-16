import Foundation

enum KratiusRegistrationCache {
    private static var defaultsKey: String { KratiusServeConfig.registrationCacheDefaultsKey }

    /// Last device id that passed serveme (UDID or factory serial) — for Telegram after Hide.
    static func authorizedDeviceId() -> String? {
        guard KratiusServeConfig.cacheAuthorizedUDID else { return nil }
        let cached = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return cached.isEmpty ? nil : cached
    }

    static func isAuthorized(deviceId: String) -> Bool {
        guard KratiusServeConfig.cacheAuthorizedUDID else { return false }
        let cached = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return !cached.isEmpty && cached.caseInsensitiveCompare(deviceId) == .orderedSame
    }

    static func markAuthorized(deviceId: String) {
        guard KratiusServeConfig.cacheAuthorizedUDID else { return }
        UserDefaults.standard.set(deviceId, forKey: defaultsKey)
    }
}

enum KratiusServeAPI {
    private static let registrationSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = true
        config.allowsCellularAccess = true
        return URLSession(configuration: config)
    }()

    enum RegistrationOutcome: Equatable {
        case authorized
        case notAuthorized(raw: String)
        case networkError(String)
        case invalidUDID
    }

    static func checkRegistration(deviceId: String) async -> RegistrationOutcome {
        FlowTrace.mark("registration-http-enter")
        let trimmed = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { return .invalidUDID }

        let url: URL
        switch KratiusServeConfig.registrationStyle {
        case .skynet:
            guard trimmed.count >= 8 else { return .invalidUDID }
            var components = URLComponents(url: KratiusServeConfig.registrationAPIBase, resolvingAgainstBaseURL: false)!
            components.queryItems = [
                URLQueryItem(name: "action", value: "checkSerial"),
                URLQueryItem(name: "SerialNumber", value: trimmed),
            ]
            guard let built = components.url else { return .networkError("bad URL") }
            url = built
        case .kratiusServeme:
            guard let base = KratiusServeConfig.kratiusCheckSerialURL else {
                return .networkError("Serveme URL not configured")
            }
            var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "serial", value: trimmed)]
            guard let built = components.url else { return .networkError("bad URL") }
            url = built
        case .thaigsmpro:
            let normalized = trimmed.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            guard normalized.count >= 6, normalized.count <= 32 else {
                return .invalidUDID
            }
            guard let base = KratiusServeConfig.kratiusCheckSerialURL else {
                return .networkError("V-Tool registration URL not configured")
            }
            var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "sn", value: normalized)]
            guard let built = components.url else { return .networkError("bad URL") }
            url = built
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.httpMethod = "GET"
        request.setValue(BuildInfo.toolApiUserAgent, forHTTPHeaderField: "User-Agent")
        FlowTrace.mark("serveme-fetch-start")
        FlowTrace.log("GET \(url.absoluteString)")

        do {
            let (data, response) = try await fetchRegistrationData(request: request)
            FlowTrace.mark("serveme-fetch-done")
            FlowTrace.log("HTTP bytes=\(data.count)")
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let body = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if KratiusServeConfig.registrationStyle == .thaigsmpro {
                guard code == 200, !body.isEmpty else {
                    if code == 401 || code == 403 {
                        return .notAuthorized(raw: body.isEmpty ? "Denied" : body)
                    }
                    return .networkError(body.isEmpty ? "HTTP \(code)" : "HTTP \(code): \(body)")
                }
                return parseThaigsmproBody(body)
            }

            if (200..<300).contains(code) {
                return parseRegistrationBody(body)
            }

            // reg_win.php often returns HTTP 401 with body "ERROR: Serial already registered" after first OK.
            let parsed = parseRegistrationBody(body)
            if parsed == .authorized {
                return .authorized
            }
            if code == 401 || code == 403 {
                return parsed
            }
            return .networkError(body.isEmpty ? "HTTP \(code)" : "HTTP \(code): \(body)")
        } catch {
            return .networkError(error.localizedDescription)
        }
    }

    /// Completion-handler URLSession with automatic retry on transient network/5xx errors.
    private static func fetchRegistrationData(request: URLRequest) async throws -> (Data, URLResponse) {
        let retryDelaysNs: [UInt64] = [0, 800_000_000]
        var lastError: Error = URLError(.badServerResponse)

        for delayNs in retryDelaysNs {
            if delayNs > 0 {
                try? await Task.sleep(nanoseconds: delayNs)
            }
            do {
                let (data, response) = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
                    let task = registrationSession.dataTask(with: request) { data, response, error in
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        guard let data, let response else {
                            continuation.resume(throwing: URLError(.badServerResponse))
                            return
                        }
                        continuation.resume(returning: (data, response))
                    }
                    task.resume()
                }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 200
                if code == 429 || (500...599).contains(code) {
                    lastError = URLError(.badServerResponse)
                    continue
                }
                return (data, response)
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError
    }

    static func parseThaigsmproBody(_ body: String) -> RegistrationOutcome {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = trimmed.lowercased()
        if low.contains("<html")
            || low.contains("unregistered")
            || low.contains("unauthorized")
            || low.contains("invalid")
            || low.contains("error")
            || low.contains("denied")
            || low.contains("not ")
            || low.contains("not_")
            || low == "false"
            || low == "no"
            || low == "0"
            || low == "null" {
            return .notAuthorized(raw: trimmed)
        }
        let validLiterals: Set<String> = [
            "ok", "registered", "already registered", "authorized", "valid", "active", "true", "1"
        ]
        if validLiterals.contains(low) {
            return .authorized
        }
        if let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let boolKeys = ["ok", "registered", "authorized"]
            for key in boolKeys {
                if let b = json[key] as? Bool, b { return .authorized }
                if let i = json[key] as? Int, i != 0 { return .authorized }
                if let s = json[key] as? String,
                   ["1", "true", "yes", "ok", "authorized", "registered"].contains(s.lowercased()) {
                    return .authorized
                }
            }
            if let status = (json["status"] as? String)?.lowercased(),
               ["ok", "registered", "authorized", "valid", "active"].contains(status) {
                return .authorized
            }
        }
        return .notAuthorized(raw: trimmed.isEmpty ? "(empty)" : trimmed)
    }

    static func parseRegistrationBody(_ body: String) -> RegistrationOutcome {
        let upper = body.uppercased()
        if upper.contains("NOT_AUTHORIZED")
            || upper.contains("NOT_REGISTERED")
            || upper == "UNREGISTERED"
            || upper.contains("DENIED") {
            return .notAuthorized(raw: body)
        }
        if upper.contains("AUTHORIZED") || upper == "REGISTERED" || upper.contains("REGISTERED") {
            return .authorized
        }
        if upper == "OK" || upper == "SUCCESS" || upper.contains("VALID") {
            return .authorized
        }
        if upper.contains("ALREADY REGISTERED") {
            return .authorized
        }
        return .notAuthorized(raw: body.isEmpty ? "(empty)" : body)
    }

    static func notifyRestoreSuccess(
        udid: String,
        model: String,
        buildStamp: String
    ) async {
        await IosServerNotify.postTelegramRelay(
            event: "restore_ok",
            udid: udid,
            model: model,
            buildStamp: buildStamp
        )
    }

    static func notifyHideAccountSuccess(
        udid: String,
        model: String,
        buildStamp: String
    ) async {
        await IosServerNotify.postTelegramRelay(
            event: "hide_account_ok",
            udid: udid,
            model: model,
            buildStamp: buildStamp
        )
    }

    static func notifyAccounts3ReplaceSuccess(
        udid: String,
        model: String,
        buildStamp: String
    ) async -> Bool {
        await notifyHideICloudSuccessToTelegram(udid: udid, model: model, buildStamp: buildStamp)
    }

    /// Server relay (Telegram bot token stays on kratius.com / Skynet PHP).
    @discardableResult
    static func notifyHideICloudSuccessToTelegram(
        udid: String,
        model: String,
        buildStamp: String
    ) async -> Bool {
        await IosServerNotify.postTelegramRelay(
            event: "hide_icloud_ok",
            udid: udid,
            model: model,
            buildStamp: buildStamp
        )
    }

    @discardableResult
    static func notifyMDMBypassSuccess(udid: String, model: String, buildStamp: String) async -> Bool {
        await IosServerNotify.postTelegramRelay(
            event: "mdm_bypass_ok",
            udid: udid,
            model: model,
            buildStamp: buildStamp
        )
    }

    @discardableResult
    static func notifyScreenTimeRemoveSuccess(udid: String, model: String, buildStamp: String) async -> Bool {
        await IosServerNotify.postTelegramRelay(
            event: "screen_time_remove_ok",
            udid: udid,
            model: model,
            buildStamp: buildStamp
        )
    }
}