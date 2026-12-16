import Foundation

/// Checks `https://thaigsmpro.com/ThaiGSMHidden/app_version.php` for newer IPA releases.
enum AppUpdateChecker {
    struct UpdateInfo: Equatable {
        let currentVersion: String
        let latestVersion: String
        let downloadURL: URL
        let notes: String
        let isForced: Bool
    }

    private struct ServerVersionResponse: Decodable {
        let ok: Bool?
        let version: String?
        let build: String?
        let force: Bool?
        let download_url: String?
        let notes: String?
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.waitsForConnectivity = false
        config.allowsCellularAccess = true
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    static var currentVersionString: String {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return short.isEmpty ? BuildInfo.releaseVersion : short
    }

    static var currentBuildString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "1"
    }

    static func checkForUpdate() async -> UpdateInfo? {
        guard let url = URL(string: ObfuscatedSecrets.appVersionURL) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.httpMethod = "GET"
        req.assumesHTTP3Capable = false
        req.setValue(BuildInfo.toolApiUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(code) else { return nil }

            let decoded = try JSONDecoder().decode(ServerVersionResponse.self, from: data)
            guard decoded.ok != false,
                  let rawVer = decoded.version?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawVer.isEmpty,
                  let dlStr = decoded.download_url?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let dlURL = URL(string: dlStr) else {
                return nil
            }

            let curVer = currentVersionString
            let curBuild = currentBuildString
            let srvBuild = (decoded.build ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            let newerVersion = isNewer(server: rawVer, current: curVer)
            let sameVersionNewerBuild = (compareNumeric(rawVer, curVer) == .orderedSame)
                && !srvBuild.isEmpty
                && isNewer(server: srvBuild, current: curBuild)

            guard newerVersion || sameVersionNewerBuild else {
                return nil
            }

            let displayLatest = sameVersionNewerBuild ? "\(rawVer) (\(srvBuild))" : rawVer
            let displayCurrent = sameVersionNewerBuild ? "\(curVer) (\(curBuild))" : curVer
            return UpdateInfo(
                currentVersion: displayCurrent,
                latestVersion: displayLatest,
                downloadURL: dlURL,
                notes: (decoded.notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                isForced: decoded.force ?? false
            )
        } catch {
            return nil
        }
    }

    private static func isNewer(server: String, current: String) -> Bool {
        compareNumeric(server, current) == .orderedDescending
    }

    private static func compareNumeric(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let lClean = lhs.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let rClean = rhs.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let lParts = lClean.split(separator: ".").map { Int($0) ?? 0 }
        let rParts = rClean.split(separator: ".").map { Int($0) ?? 0 }
        let maxCount = max(lParts.count, rParts.count)
        for i in 0..<maxCount {
            let l = i < lParts.count ? lParts[i] : 0
            let r = i < rParts.count ? rParts[i] : 0
            if l > r { return .orderedDescending }
            if l < r { return .orderedAscending }
        }
        return .orderedSame
    }
}
