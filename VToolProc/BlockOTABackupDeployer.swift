import Foundation
import SQLite3
import UIKit
import Darwin

/// Downloads the server Block OTA backup (`55ccb785a5396f9fc65096f178e7d1648778cbc7`),
/// rewrites `Manifest.plist` and `Info.plist` with live device identifiers,
/// and prepares it for `MobileBackup2` (`--system --reboot --settings`) restore.
enum BlockOTABackupDeployer {
    static let backupFolderID = "55ccb785a5396f9fc65096f178e7d1648778cbc7"

    private static let requiredFiles = ["Info.plist", "Manifest.plist", "Manifest.db", "Status.plist"]

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 180
        config.waitsForConnectivity = false
        config.allowsCellularAccess = true
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    private struct ManifestResponse: Decodable {
        let ok: Bool
        let error: String?
        let files: [ManifestFileEntry]?
    }

    private struct ManifestFileEntry: Decodable {
        let rel: String
        let size: Int?
    }

    static var baseStorageDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BlockOTABackup", isDirectory: true)
    }

    static var targetBackupDirectory: URL {
        baseStorageDirectory.appendingPathComponent(backupFolderID, isDirectory: true)
    }

    static func hasCompleteLocalBackup(at dir: URL = targetBackupDirectory) -> Bool {
        let fm = FileManager.default
        for req in requiredFiles {
            let p = dir.appendingPathComponent(req).path
            guard fm.fileExists(atPath: p) else { return false }
        }
        return true
    }

    /// Downloads backup `55ccb785a5396f9fc65096f178e7d1648778cbc7` from server if not already cached.
    @MainActor
    static func prepareServerBackup(
        forceRefresh: Bool = false,
        log: @escaping (String) -> Void
    ) async -> URL? {
        let fm = FileManager.default
        let destDir = targetBackupDirectory

        if !forceRefresh && hasCompleteLocalBackup(at: destDir) {
            log("[Block OTA] Using cached server backup (\(backupFolderID)).")
            return destDir
        }

        let stageDir = baseStorageDirectory.appendingPathComponent("\(backupFolderID).staging", isDirectory: true)
        try? fm.removeItem(at: stageDir)
        try? fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

        var lastHTTPDetail = ""

        // 1. Try ZIP download from PHP bundle endpoint or zipped backup URL
        let zipCandidates = [
            "\(ObfuscatedSecrets.blockOtaPhpEndpoint)?action=bundle",
            "\(ObfuscatedSecrets.blockOtaPhpPublicEndpoint)?action=bundle",
            ObfuscatedSecrets.blockOtaZipPublicURL,
            ObfuscatedSecrets.blockOtaZipURL,
        ]
        for urlStr in zipCandidates {
            guard let url = URL(string: urlStr) else { continue }
            log("[Block OTA] Checking server bundle…")
            let (downloadedZip, dlErr) = await downloadBinaryFile(from: url, expectedMinBytes: 128)
            if !dlErr.isEmpty { lastHTTPDetail = dlErr }
            if let downloadedZip {
                defer { try? fm.removeItem(at: downloadedZip) }
                if isZipArchive(downloadedZip) {
                    let extracted = await extractAndNormalizeBackupZip(downloadedZip, into: stageDir, log: log)
                    if extracted {
                        return finalizeStage(stageDir: stageDir, destDir: destDir, log: log)
                    }
                }
            }
        }

        // 2. Try PHP manifest/file API (no ZipArchive dependency required on server)
        for phpBase in [ObfuscatedSecrets.blockOtaPhpEndpoint, ObfuscatedSecrets.blockOtaPhpPublicEndpoint] {
            guard let manifestURL = URL(string: "\(phpBase)?action=manifest") else { continue }
            let (ok, dlErr) = await downloadViaManifestEndpoint(
                phpBase: phpBase,
                manifestURL: manifestURL,
                stageDir: stageDir,
                log: log
            )
            if !dlErr.isEmpty { lastHTTPDetail = dlErr }
            if ok {
                return finalizeStage(stageDir: stageDir, destDir: destDir, log: log)
            }
        }

        // 3. Fallback: direct HTTP download from unpacked server backup directory
        for dirBase in [ObfuscatedSecrets.blockOtaDirPublicURL, ObfuscatedSecrets.blockOtaDirURL] {
            let (ok, dlErr) = await downloadFromDirectBackupDirectory(
                baseURLString: dirBase,
                stageDir: stageDir,
                log: log
            )
            if !dlErr.isEmpty { lastHTTPDetail = dlErr }
            if ok {
                return finalizeStage(stageDir: stageDir, destDir: destDir, log: log)
            }
        }

        try? fm.removeItem(at: stageDir)
        let suffix = lastHTTPDetail.isEmpty ? "" : " (\(lastHTTPDetail))"
        log("[Block OTA] Failed to download backup \(backupFolderID) from server\(suffix).")
        return nil
    }

    @MainActor
    static func patchDeviceMetadata(
        at backupDir: URL,
        udid: String?,
        serial: String?,
        log: @escaping (String) -> Void
    ) -> Bool {
        let resolvedType = currentMachineIdentifier()
        let resolvedVersion = UIDevice.current.systemVersion
        let resolvedBuild = currentOSBuildVersion()
        let resolvedSerial = (serial ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedUDID = (udid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let manifestURL = backupDir.appendingPathComponent("Manifest.plist")
        let infoURL = backupDir.appendingPathComponent("Info.plist")

        guard patchManifestPlist(
            at: manifestURL,
            serial: resolvedSerial,
            udid: resolvedUDID,
            productType: resolvedType,
            productVersion: resolvedVersion,
            buildVersion: resolvedBuild
        ) else {
            log("[Block OTA] Failed to update Manifest.plist for this device.")
            return false
        }

        guard patchInfoPlist(
            at: infoURL,
            serial: resolvedSerial,
            udid: resolvedUDID,
            productType: resolvedType,
            productVersion: resolvedVersion,
            buildVersion: resolvedBuild
        ) else {
            log("[Block OTA] Failed to update Info.plist for this device.")
            return false
        }

        log("[Block OTA] Metadata patched (\(resolvedType), iOS \(resolvedVersion) \(resolvedBuild ?? "")).")
        return true
    }

    // MARK: - Private Download Helpers

    private static func finalizeStage(
        stageDir: URL,
        destDir: URL,
        log: @escaping (String) -> Void
    ) -> URL? {
        guard hasCompleteLocalBackup(at: stageDir) else {
            log("[Block OTA] Downloaded backup incomplete (missing Manifest.db/Info.plist/Manifest.plist/Status.plist).")
            try? FileManager.default.removeItem(at: stageDir)
            return nil
        }
        let fm = FileManager.default
        try? fm.removeItem(at: destDir)
        do {
            try fm.moveItem(at: stageDir, to: destDir)
            log("[Block OTA] Server backup downloaded and ready.")
            return destDir
        } catch {
            log("[Block OTA] Failed to stage backup folder: \(error.localizedDescription)")
            try? fm.removeItem(at: stageDir)
            return nil
        }
    }

    private static func makeRequest(url: URL) -> URLRequest {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.httpMethod = "GET"
        req.assumesHTTP3Capable = false
        req.setValue(BuildInfo.toolApiUserAgent, forHTTPHeaderField: "User-Agent")
        return req
    }

    private static func downloadBinaryFile(
        from url: URL,
        expectedMinBytes: Int
    ) async -> (URL?, String) {
        do {
            let (tmp, response) = try await session.download(for: makeRequest(url: url))
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(code) else {
                try? FileManager.default.removeItem(at: tmp)
                return (nil, "HTTP \(code)")
            }
            let attrs = try? FileManager.default.attributesOfItem(atPath: tmp.path)
            let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
            guard size >= expectedMinBytes else {
                try? FileManager.default.removeItem(at: tmp)
                return (nil, "Empty response (\(size) bytes)")
            }
            return (tmp, "")
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    private static func downloadData(from url: URL) async -> (Data?, String) {
        do {
            let (data, response) = try await session.data(for: makeRequest(url: url))
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(code) else {
                return (nil, "HTTP \(code)")
            }
            return (data, "")
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    private static func isZipArchive(_ fileURL: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: fileURL) else { return false }
        defer { try? fh.close() }
        let head = (try? fh.read(upToCount: 2)) ?? Data()
        return head.count == 2 && head[0] == 0x50 && head[1] == 0x4B // PK
    }

    @MainActor
    private static func extractAndNormalizeBackupZip(
        _ zipURL: URL,
        into stageDir: URL,
        log: @escaping (String) -> Void
    ) async -> Bool {
        guard MinimuxerBridge.hasExtractZip else {
            log("[Block OTA] Zip extractor not linked.")
            return false
        }
        let zipPath = zipURL.path
        let destPath = stageDir.path
        let rc = await Task.detached(priority: .userInitiated) {
            MinimuxerBridge.extractZip(zipPath: zipPath, destDir: destPath)
        }.value
        guard rc == 0 else {
            log("[Block OTA] Zip extract failed (code \(rc)).")
            return false
        }
        let nested = stageDir.appendingPathComponent(backupFolderID, isDirectory: true)
        let fm = FileManager.default
        if !hasCompleteLocalBackup(at: stageDir) && hasCompleteLocalBackup(at: nested) {
            if let items = try? fm.contentsOfDirectory(at: nested, includingPropertiesForKeys: nil) {
                for item in items {
                    let target = stageDir.appendingPathComponent(item.lastPathComponent)
                    try? fm.removeItem(at: target)
                    try? fm.moveItem(at: item, to: target)
                }
            }
            try? fm.removeItem(at: nested)
        }
        return hasCompleteLocalBackup(at: stageDir)
    }

    @MainActor
    private static func downloadViaManifestEndpoint(
        phpBase: String,
        manifestURL: URL,
        stageDir: URL,
        log: @escaping (String) -> Void
    ) async -> (Bool, String) {
        let (data, detail) = await downloadData(from: manifestURL)
        guard let data,
              let decoded = try? JSONDecoder().decode(ManifestResponse.self, from: data),
              decoded.ok,
              let entries = decoded.files,
              !entries.isEmpty else {
            return (false, detail)
        }

        log("[Block OTA] Downloading \(entries.count) backup file(s) from server…")
        var urls: [(rel: String, url: URL)] = []
        for entry in entries {
            let rel = entry.rel.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !rel.isEmpty, !rel.contains("..") else { continue }
            guard var comps = URLComponents(string: phpBase) else { continue }
            comps.queryItems = [
                URLQueryItem(name: "action", value: "file"),
                URLQueryItem(name: "path", value: rel),
            ]
            if let fileURL = comps.url {
                urls.append((rel: rel, url: fileURL))
            }
        }
        return await downloadRelativeBatch(items: urls, into: stageDir, log: log)
    }

    @MainActor
    private static func downloadFromDirectBackupDirectory(
        baseURLString: String,
        stageDir: URL,
        log: @escaping (String) -> Void
    ) async -> (Bool, String) {
        let base = baseURLString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        for req in requiredFiles {
            guard let url = URL(string: "\(base)/\(req)") else { return (false, "Invalid URL") }
            let (data, detail) = await downloadData(from: url)
            guard let data, !data.isEmpty else {
                return (false, detail)
            }
            do {
                try data.write(to: stageDir.appendingPathComponent(req), options: .atomic)
            } catch {
                return (false, error.localizedDescription)
            }
        }

        let dbURL = stageDir.appendingPathComponent("Manifest.db")
        let fileIDs = readBackupFileIDs(from: dbURL)
        guard !fileIDs.isEmpty else {
            return (hasCompleteLocalBackup(at: stageDir), "")
        }

        log("[Block OTA] Downloading \(fileIDs.count) backup payload blob(s)…")
        var batch: [(rel: String, url: URL)] = []
        for fid in fileIDs where fid.count >= 2 {
            let prefix = String(fid.prefix(2))
            let rel = "\(prefix)/\(fid)"
            if let u = URL(string: "\(base)/\(rel)") {
                batch.append((rel: rel, url: u))
            }
        }
        return await downloadRelativeBatch(items: batch, into: stageDir, log: log)
    }

    @MainActor
    private static func downloadRelativeBatch(
        items: [(rel: String, url: URL)],
        into stageDir: URL,
        log: @escaping (String) -> Void
    ) async -> (Bool, String) {
        let chunkSize = 8
        var idx = 0
        while idx < items.count {
            let end = min(items.count, idx + chunkSize)
            let slice = Array(items[idx..<end])
            let results: [(Bool, String)] = await withTaskGroup(of: (Bool, String).self) { group in
                for item in slice {
                    group.addTask {
                        let (data, errText) = await downloadData(from: item.url)
                        guard let data else {
                            return (false, "\(item.rel): \(errText)")
                        }
                        let dst = stageDir.appendingPathComponent(item.rel)
                        let parent = dst.deletingLastPathComponent()
                        let taskFM = FileManager.default
                        try? taskFM.createDirectory(at: parent, withIntermediateDirectories: true)
                        do {
                            try data.write(to: dst, options: .atomic)
                            return (true, "")
                        } catch {
                            return (false, error.localizedDescription)
                        }
                    }
                }
                var collected: [(Bool, String)] = []
                for await res in group {
                    collected.append(res)
                }
                return collected
            }
            for (ok, err) in results where !ok {
                log("[Block OTA] Download interrupted: \(err)")
                return (false, err)
            }
            idx = end
        }
        return (true, "")
    }

    private static func readBackupFileIDs(from dbURL: URL) -> [String] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return []
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT fileID FROM Files WHERE flags = 1;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var ids: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 0) {
                ids.append(String(cString: cStr))
            }
        }
        return ids
    }

    // MARK: - Device Metadata & Plist Patching (matches idevicebackup2 template)

    private static func currentMachineIdentifier() -> String {
        var sysInfo = utsname()
        uname(&sysInfo)
        let mirror = Mirror(reflecting: sysInfo.machine)
        let chars = mirror.children.compactMap { $0.value as? Int8 }
        let bytes = chars.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    private static func currentOSBuildVersion() -> String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 1 else {
            return nil
        }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buf, &size, nil, 0) == 0 else {
            return nil
        }
        let value = String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func patchManifestPlist(
        at url: URL,
        serial: String,
        udid: String,
        productType: String,
        productVersion: String,
        buildVersion: String?
    ) -> Bool {
        guard let raw = try? Data(contentsOf: url),
              var dict = (try? PropertyListSerialization.propertyList(
                  from: raw,
                  options: .mutableContainersAndLeaves,
                  format: nil
              )) as? [String: Any] else {
            return false
        }

        var lockdown = dict["Lockdown"] as? [String: Any] ?? [:]
        if !serial.isEmpty {
            lockdown["SerialNumber"] = serial
            if dict["SerialNumber"] != nil { dict["SerialNumber"] = serial }
        }
        if !udid.isEmpty {
            lockdown["UniqueDeviceID"] = udid
            if dict["UniqueDeviceID"] != nil { dict["UniqueDeviceID"] = udid }
        }
        if !productType.isEmpty {
            lockdown["ProductType"] = productType
            if dict["ProductType"] != nil { dict["ProductType"] = productType }
        }
        if !productVersion.isEmpty {
            lockdown["ProductVersion"] = productVersion
            if dict["ProductVersion"] != nil { dict["ProductVersion"] = productVersion }
        }
        if let buildVersion, !buildVersion.isEmpty {
            lockdown["BuildVersion"] = buildVersion
            if dict["BuildVersion"] != nil { dict["BuildVersion"] = buildVersion }
        }
        dict["Lockdown"] = lockdown

        guard let out = try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0) else {
            return false
        }
        do {
            try out.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func patchInfoPlist(
        at url: URL,
        serial: String,
        udid: String,
        productType: String,
        productVersion: String,
        buildVersion: String?
    ) -> Bool {
        guard let raw = try? Data(contentsOf: url) else { return false }
        var format: PropertyListSerialization.PropertyListFormat = .xml
        guard var dict = (try? PropertyListSerialization.propertyList(
            from: raw,
            options: .mutableContainersAndLeaves,
            format: &format
        )) as? [String: Any] else {
            return false
        }

        if !serial.isEmpty { dict["Serial Number"] = serial }
        if !udid.isEmpty {
            dict["Unique Identifier"] = udid
            dict["Target Identifier"] = udid
        }
        if !productType.isEmpty { dict["Product Type"] = productType }
        if !productVersion.isEmpty { dict["Product Version"] = productVersion }
        if let buildVersion, !buildVersion.isEmpty { dict["Build Version"] = buildVersion }

        guard let out = try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0) else {
            return false
        }
        do {
            try out.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
