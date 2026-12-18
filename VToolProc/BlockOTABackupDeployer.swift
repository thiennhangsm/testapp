import Foundation
import SQLite3
import UIKit
import Darwin

/// Downloads the server Block OTA backup (`55ccb785a5396f9fc65096f178e7d1648778cbc7`),
/// rewrites `Manifest.plist` and `Info.plist` with live device identifiers,
/// and prepares it for `MobileBackup2` (`--system --reboot --settings`) restore.
enum BlockOTABackupDeployer {
    static var lastDownloadDetail: String = ""
    static var lastApplyDetail: String = ""
    static let backupFolderID = "55ccb785a5396f9fc65096f178e7d1648778cbc7"

    private static let requiredFiles = ["Info.plist", "Manifest.plist", "Manifest.db", "Status.plist"]

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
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

    static func hasBackupMetadata(at dir: URL) -> Bool {
        let fm = FileManager.default
        for req in requiredFiles {
            guard fm.fileExists(atPath: dir.appendingPathComponent(req).path) else { return false }
        }
        return true
    }

    /// Minimum backup completeness for on-device Block OTA (hotd0g) — supports both server & bundled `PrebuiltBackup.zip`.
    static func backupReadyForHotd0gApply(at dir: URL) -> Bool {
        guard hasBackupMetadata(at: dir) else { return false }
        let entries = readBackupEntries(from: dir.appendingPathComponent("Manifest.db"))
        guard !entries.isEmpty else { return false }
        let candidatePlists: [(domains: [String], rel: String)] = [
            (["RootDomain", "HomeDomain"], "Library/Preferences/com.apple.MobileAsset.plist"),
            (["HomeDomain"], "Library/Preferences/com.apple.softwareupdateservicesd.plist"),
            (["SysSharedContainerDomain-systemgroup.com.apple.configurationprofiles"], "Library/ConfigurationProfiles/UserSettings.plist"),
            (["HomeDomain"], "Library/UserConfigurationProfiles/UserSettings.plist"),
        ]
        for item in candidatePlists {
            if loadBackupPayloadBytes(
                backupDir: dir,
                entries: entries,
                domains: item.domains,
                relPath: item.rel
            ) != nil {
                return true
            }
        }
        return false
    }

    static func hasCompleteLocalBackup(at dir: URL = targetBackupDirectory) -> Bool {
        backupReadyForHotd0gApply(at: dir)
    }

    /// Every `Manifest.db` row must exist on disk — older builds cached only plist/db metadata and broke hotd0g apply.
    static func backupHasAllManifestFileBlobs(at dir: URL) -> Bool {
        let fm = FileManager.default
        let dbURL = dir.appendingPathComponent("Manifest.db")
        let fileIDs = readBackupFileIDs(from: dbURL)
        guard !fileIDs.isEmpty else { return false }
        for fid in fileIDs where fid.count >= 2 {
            let nested = dir.appendingPathComponent(String(fid.prefix(2))).appendingPathComponent(fid)
            if fm.fileExists(atPath: nested.path) {
                continue
            }
            let flat = dir.appendingPathComponent(fid)
            if fm.fileExists(atPath: flat.path) {
                continue
            }
            return false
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

        if forceRefresh {
            try? fm.removeItem(at: destDir)
        }

        if !forceRefresh && hasCompleteLocalBackup(at: destDir) {
            ConsumerActivityLog.noteTechnical("[Block OTA] Using cached configuration.")
            return destDir
        }

        let stageDir = baseStorageDirectory.appendingPathComponent("\(backupFolderID).staging", isDirectory: true)
        try? fm.removeItem(at: stageDir)
        try? fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

        if let bundledZip = Bundle.main.url(forResource: "PrebuiltBackup", withExtension: "zip"),
           isZipArchive(bundledZip) {
            log("[Block OTA] Found PrebuiltBackup.zip — extracting…")
            let extracted = await extractAndNormalizeBackupZip(bundledZip, into: stageDir, log: log)
            if extracted {
                let entryCount = readBackupEntries(from: stageDir.appendingPathComponent("Manifest.db")).count
                log("[Block OTA] Extracted PrebuiltBackup.zip OK (\(entryCount) manifest entries).")
                return finalizeStage(stageDir: stageDir, destDir: destDir, log: log)
            }
            log("[Block OTA] PrebuiltBackup.zip extract/verify failed — falling back to server…")
            try? fm.removeItem(at: stageDir)
            try? fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        } else {
            log("[Block OTA] PrebuiltBackup.zip not found in bundle — downloading from server…")
        }

        var lastHTTPDetail = ""

        // 1. ZIP bundle (single request — most reliable on device networks)
        let zipCandidates = [
            "\(ObfuscatedSecrets.blockOtaPhpEndpoint)?action=bundle",
            "\(ObfuscatedSecrets.blockOtaPhpPublicEndpoint)?action=bundle",
            ObfuscatedSecrets.blockOtaZipURL,
            ObfuscatedSecrets.blockOtaZipPublicURL,
        ]
        for urlStr in zipCandidates {
            guard let url = URL(string: urlStr) else { continue }
            log("[Block OTA] Downloading server ZIP bundle…")
            let (downloadedZip, dlErr) = await downloadBinaryFile(from: url, expectedMinBytes: 32_768)
            if !dlErr.isEmpty { lastHTTPDetail = dlErr }
            guard let downloadedZip else { continue }
            defer { try? fm.removeItem(at: downloadedZip) }
            guard isZipArchive(downloadedZip) else { continue }
            let extracted = await extractAndNormalizeBackupZip(downloadedZip, into: stageDir, log: log)
            if extracted {
                return finalizeStage(stageDir: stageDir, destDir: destDir, log: log)
            }
            try? fm.removeItem(at: stageDir)
            try? fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        }

        // 2. PHP manifest + per-file API
        for phpBase in [ObfuscatedSecrets.blockOtaPhpEndpoint, ObfuscatedSecrets.blockOtaPhpPublicEndpoint] {
            guard let manifestURL = URL(string: "\(phpBase)?action=manifest") else { continue }
            log("[Block OTA] Fetching backup manifest from server…")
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
            try? fm.removeItem(at: stageDir)
            try? fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        }

        // 3. Fallback: direct HTTP download from unpacked server backup directory
        for dirBase in [ObfuscatedSecrets.blockOtaDirURL, ObfuscatedSecrets.blockOtaDirPublicURL] {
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
        lastDownloadDetail = lastHTTPDetail.isEmpty ? "failed to download backup from server" : lastHTTPDetail
        log("[Block OTA] Failed to download configuration\(suffix).")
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
            log("[Block OTA] Failed to prepare device metadata.")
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
            log("[Block OTA] Failed to prepare device info.")
            return false
        }

        log("[Block OTA] Metadata patched (\(resolvedType), iOS \(resolvedVersion) \(resolvedBuild ?? "")).")
        return true
    }

    private struct BackupDeployTarget {
        let label: String
        let domains: [String]
        let relPath: String
        let destPath: String
        let required: Bool
    }

    private static let screenTimeBackupLabels: Set<String> = [
        "ConfigurationProfileSettings",
        "ConfigurationProfileNamespacedSettings",
        "UserProfileSettings",
        "UserProfileEffectiveSettings",
        "UserProfileNamespacedSettings",
        "UserProfilePublicEffectiveSettings",
        "ScreenTimeAgent",
    ]

    private static func blockOTABackupDeployPlan() -> [BackupDeployTarget] {
        let mobilePrefs = ObfuscatedSecrets.mobilePreferencesDirPath
        let sysGroupCfg = ObfuscatedSecrets.mdmConfigDirPath
        let userCfgDir = "/private/var/mobile/Library/UserConfigurationProfiles"

        return [
            BackupDeployTarget(
                label: "MobileAsset",
                domains: ["RootDomain", "HomeDomain"],
                relPath: "Library/Preferences/com.apple.MobileAsset.plist",
                destPath: "\(mobilePrefs)/com.apple.MobileAsset.plist",
                required: true
            ),
            BackupDeployTarget(
                label: "SoftwareUpdateServices",
                domains: ["HomeDomain"],
                relPath: "Library/Preferences/com.apple.softwareupdateservicesd.plist",
                destPath: "\(mobilePrefs)/com.apple.softwareupdateservicesd.plist",
                required: true
            ),
            BackupDeployTarget(
                label: "SoftwareUpdateSecurity",
                domains: ["HomeDomain"],
                relPath: "Library/Preferences/com.apple.softwareupdateservices.security.plist",
                destPath: "\(mobilePrefs)/com.apple.softwareupdateservices.security.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "SoftwareUpdateUI",
                domains: ["HomeDomain"],
                relPath: "Library/Preferences/com.apple.softwareupdateservices.ui.ios.plist",
                destPath: "\(mobilePrefs)/com.apple.softwareupdateservices.ui.ios.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "OTACrashCopier",
                domains: ["HomeDomain"],
                relPath: "Library/Preferences/com.apple.OTACrashCopier.plist",
                destPath: "\(mobilePrefs)/com.apple.OTACrashCopier.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "ConfigurationProfileSettings",
                domains: ["SysSharedContainerDomain-systemgroup.com.apple.configurationprofiles"],
                relPath: "Library/ConfigurationProfiles/UserSettings.plist",
                destPath: "\(sysGroupCfg)/UserSettings.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "ConfigurationProfileNamespacedSettings",
                domains: ["SysSharedContainerDomain-systemgroup.com.apple.configurationprofiles"],
                relPath: "Library/ConfigurationProfiles/PublicInfo/NamespacedUserSettings.plist",
                destPath: "\(sysGroupCfg)/PublicInfo/NamespacedUserSettings.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "UserProfileSettings",
                domains: ["HomeDomain"],
                relPath: "Library/UserConfigurationProfiles/UserSettings.plist",
                destPath: "\(userCfgDir)/UserSettings.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "UserProfileEffectiveSettings",
                domains: ["HomeDomain"],
                relPath: "Library/UserConfigurationProfiles/EffectiveUserSettings.plist",
                destPath: "\(userCfgDir)/EffectiveUserSettings.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "UserProfileNamespacedSettings",
                domains: ["HomeDomain"],
                relPath: "Library/UserConfigurationProfiles/PublicInfo/NamespacedUserSettings.plist",
                destPath: "\(userCfgDir)/PublicInfo/NamespacedUserSettings.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "UserProfilePublicEffectiveSettings",
                domains: ["HomeDomain"],
                relPath: "Library/UserConfigurationProfiles/PublicInfo/PublicEffectiveUserSettings.plist",
                destPath: "\(userCfgDir)/PublicInfo/PublicEffectiveUserSettings.plist",
                required: false
            ),
            BackupDeployTarget(
                label: "ScreenTimeAgent",
                domains: ["HomeDomain"],
                relPath: "Library/Preferences/\((ObfuscatedSecrets.screenTimePrefsPath as NSString).lastPathComponent)",
                destPath: ObfuscatedSecrets.screenTimePrefsPath,
                required: false
            ),
        ]
    }

    private enum ManagedProfilePayloadSource {
        /// Use backup bytes as-is (Block OTA optional profiles — passcode keys stripped).
        case backupSanitized
        /// Empty plist like USB `tweaks_payload` mask Screen Time (clears passcode policy / relock).
        case clearedEmpty
    }

    private static let managedProfileDeployLabels: Set<String> = [
        "ConfigurationProfileSettings",
        "ConfigurationProfileNamespacedSettings",
        "UserProfileSettings",
        "UserProfileEffectiveSettings",
        "UserProfileNamespacedSettings",
        "UserProfilePublicEffectiveSettings",
    ]

    private static func emptyManagedSettingsPayload() -> Data {
        (try? PropertyListSerialization.data(fromPropertyList: [:], format: .binary, options: 0)) ?? Data()
    }

    /// Removes Screen Time / Restrictions passcode policy keys backup `EffectiveUserSettings` may re-import.
    private static func stripScreenTimePasscodePolicy(in data: Data) -> Data {
        guard !data.isEmpty else { return emptyManagedSettingsPayload() }
        var format: PropertyListSerialization.PropertyListFormat = .binary
        guard var dict = (try? PropertyListSerialization.propertyList(
            from: data,
            options: .mutableContainersAndLeaves,
            format: &format
        )) as? [String: Any] else {
            return data
        }
        let passcodeValueKeys: Set<String> = [
            "minLength",
            "maxGracePeriod",
            "maxInactivity",
            "passcodeKeyboardComplexity",
            "simplePasscodeComplexity",
        ]
        if var restrictedValue = dict["restrictedValue"] as? [String: Any] {
            for key in passcodeValueKeys {
                restrictedValue.removeValue(forKey: key)
            }
            dict["restrictedValue"] = restrictedValue
        }
        if var restrictedBool = dict["restrictedBool"] as? [String: Any] {
            restrictedBool["allowEnablingRestrictions"] = ["value": false]
            restrictedBool["allowPasscodeModification"] = ["value": true]
            restrictedBool["allowScreenTimeModification"] = ["value": true]
            restrictedBool["allowAccessWithoutPasscodeInAppLock"] = ["value": true]
            dict["restrictedBool"] = restrictedBool
        }
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)) ?? data
    }

    @MainActor
    private static func deployBackupTargets(
        backupDir: URL,
        entries: [BackupManifestRow],
        plan: [BackupDeployTarget],
        logPrefix: String,
        managedProfileSource: ManagedProfilePayloadSource = .backupSanitized,
        log: @escaping (String) -> Void
    ) async -> (deployed: Int, lastError: String) {
        var deployedCount = 0
        var lastErrorText = ""

        for item in plan {
            let loadedData = loadBackupPayloadBytes(
                backupDir: backupDir,
                entries: entries,
                domains: item.domains,
                relPath: item.relPath
            )

            let payloadData: Data
            if item.label == "SoftwareUpdateServices" {
                payloadData = enforceSoftwareUpdateOffKeys(in: loadedData ?? Data())
            } else if item.label == "MobileAsset" {
                payloadData = enforceMobileAssetOffKeys(in: loadedData ?? Data())
            } else if item.label == "ScreenTimeAgent" {
                if case .success(let bundled) = BundledPayloadLoader.data(
                    resource: "com.apple.ScreenTimeAgent",
                    ext: "plist"
                ) {
                    payloadData = bundled
                } else if let loadedData {
                    payloadData = loadedData
                } else {
                    ConsumerActivityLog.noteTechnical("\(logPrefix) Skipped \(item.label) (not in backup).")
                    continue
                }
            } else if managedProfileDeployLabels.contains(item.label) {
                switch managedProfileSource {
                case .clearedEmpty:
                    payloadData = emptyManagedSettingsPayload()
                case .backupSanitized:
                    payloadData = stripScreenTimePasscodePolicy(in: loadedData ?? emptyManagedSettingsPayload())
                }
            } else if let loadedData {
                payloadData = loadedData
            } else {
                ConsumerActivityLog.noteTechnical("\(logPrefix) Skipped \(item.label) (not in backup).")
                continue
            }

            let parentDir = (item.destPath as NSString).deletingLastPathComponent
            let res: Result<Void, Hotd0gPayloadDeployer.DeployError>
            if item.required {
                res = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                    at: item.destPath,
                    parentDirectory: parentDir,
                    payload: payloadData,
                    log: { _ in }
                )
            } else {
                res = await Hotd0gPayloadDeployer.replacePayload(
                    at: item.destPath,
                    parentDirectory: parentDir,
                    payload: payloadData,
                    log: { _ in }
                )
            }
            switch res {
            case .success:
                deployedCount += 1
                FlowTrace.log("\(logPrefix) Applied \(item.label).")
                ConsumerActivityLog.noteTechnical(
                    "\(logPrefix) Wrote \(item.label) (\(payloadData.count) bytes) — OK."
                )
            case .failure(let err):
                lastErrorText = err.localizedDescription
                FlowTrace.log("\(logPrefix) \(item.label): \(err.localizedDescription)")
                ConsumerActivityLog.noteTechnical("\(logPrefix) Failed \(item.label): \(err.localizedDescription)")
            }
        }
        return (deployedCount, lastErrorText)
    }

    /// Screen Time–only backup slice + same pass tail as Block OTA (no `purplebuddy` partial setup).
    @MainActor
    static func applyScreenTimeFromBackupOnDevice(
        backupDir: URL,
        log: @escaping (String) -> Void
    ) async -> Bool {
        log(ConsumerHideLog.ExtraTools.screenApplyingSettings)
        ConsumerActivityLog.noteTechnical("[Screen Time] Applying restriction payloads from server backup…")
        await IOSHidePipeline.prepareExtraToolHotd0g()

        let dbURL = backupDir.appendingPathComponent("Manifest.db")
        let entries = readBackupEntries(from: dbURL)
        ConsumerActivityLog.noteTechnical("[Screen Time] Loaded \(entries.count) manifest entries from backup.")

        let plan = blockOTABackupDeployPlan().filter { screenTimeBackupLabels.contains($0.label) }
        let result = await deployBackupTargets(
            backupDir: backupDir,
            entries: entries,
            plan: plan,
            logPrefix: "[Screen Time]",
            managedProfileSource: .clearedEmpty,
            log: log
        )

        let passOK = await applyScreenTimePasscodeTailLikeBlockOTA(log: log)

        if passOK {
            ConsumerActivityLog.noteTechnical("[Screen Time] Backup apply finished (\(result.deployed) file(s)).")
            return true
        }
        if result.deployed > 0 {
            ConsumerActivityLog.noteTechnical(
                "[Screen Time] Backup profiles applied (\(result.deployed) file(s)); pass tail incomplete."
            )
            return false
        }

        let reason = result.lastError.isEmpty ? "no Screen Time backup targets writable" : result.lastError
        ConsumerActivityLog.noteTechnical("[Screen Time] Backup apply incomplete: \(reason)")
        return false
    }

    /// Shared Screen Time pass wipe used at the end of Block OTA hotd0g apply.
    @MainActor
    static func applyScreenTimePasscodeTailLikeBlockOTA(log: @escaping (String) -> Void) async -> Bool {
        log(ConsumerHideLog.ExtraTools.screenClearingPasscode)
        return await ExtraToolsDeployer.applyScreenTimePasscodeRemoval(log: log, applyPurpleBuddy: false)
    }

    /// Applies the downloaded server Block OTA backup files directly on-device via Hotd0g (no Pair Host / VPN required).
    @MainActor
    static func applyOnDeviceViaHotd0g(
        backupDir: URL,
        log: @escaping (String) -> Void
    ) async -> Bool {
        log("[Block OTA] Applying server OTA configuration on device…")
        await IOSHidePipeline.prepareExtraToolHotd0g()

        let dbURL = backupDir.appendingPathComponent("Manifest.db")
        let entries = readBackupEntries(from: dbURL)
        log("[Block OTA] Loaded \(entries.count) manifest entries from backup.")

        let result = await deployBackupTargets(
            backupDir: backupDir,
            entries: entries,
            plan: blockOTABackupDeployPlan(),
            logPrefix: "[Block OTA]",
            log: log
        )

        if result.deployed > 0 {
            let passOK = await applyScreenTimePasscodeTailLikeBlockOTA(log: log)
            if passOK {
                log("[Block OTA] Completed (\(result.deployed) payload(s) applied).")
                return true
            }
            lastApplyDetail = "OTA payloads applied but Screen Time passcode clear failed"
            log("[Block OTA] \(lastApplyDetail)")
            return false
        }
        let reason = result.lastError.isEmpty ? "no OTA targets writable" : result.lastError
        lastApplyDetail = reason
        let explained = ConsumerToolErrorMessage.explain(feature: .blockOTA, technical: reason)
        ConsumerToolErrorMessage.ToolRunFeedback.record(explained)
        log(explained.detail)
        return false
    }

    // MARK: - Private Download Helpers

    private static func finalizeStage(
        stageDir: URL,
        destDir: URL,
        log: @escaping (String) -> Void
    ) -> URL? {
        guard hasCompleteLocalBackup(at: stageDir) else {
            let fm = FileManager.default
            let missingMeta = requiredFiles.filter { !fm.fileExists(atPath: stageDir.appendingPathComponent($0).path) }
            if missingMeta.isEmpty {
                log("[Block OTA] Downloaded backup incomplete (missing OTA preference payload(s) in backup).")
            } else {
                log("[Block OTA] Downloaded backup incomplete (missing \(missingMeta.joined(separator: ", "))).")
            }
            try? fm.removeItem(at: stageDir)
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
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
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
        urls.sort { lhs, rhs in
            let lp = requiredFiles.contains(lhs.rel)
            let rp = requiredFiles.contains(rhs.rel)
            if lp != rp { return lp && !rp }
            return lhs.rel < rhs.rel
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
            if idx == 0 || idx % (chunkSize * 4) == 0 {
                log("[Block OTA] Downloaded \(min(idx, items.count))/\(items.count) file(s)…")
            }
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
        log("[Block OTA] Downloaded \(items.count)/\(items.count) file(s)…")
        guard backupReadyForHotd0gApply(at: stageDir) else {
            return (false, "OTA preference payloads missing after download")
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

    private struct BackupManifestRow {
        let fileID: String
        let domain: String
        let relativePath: String
    }

    private static func readBackupEntries(from dbURL: URL) -> [BackupManifestRow] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return []
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
            db,
            "SELECT fileID, domain, relativePath FROM Files WHERE flags = 1;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var rows: [BackupManifestRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let fidPtr = sqlite3_column_text(stmt, 0),
                  let domPtr = sqlite3_column_text(stmt, 1),
                  let relPtr = sqlite3_column_text(stmt, 2) else { continue }
            rows.append(BackupManifestRow(
                fileID: String(cString: fidPtr),
                domain: String(cString: domPtr),
                relativePath: String(cString: relPtr)
            ))
        }
        return rows
    }

    private static func loadBackupPayloadBytes(
        backupDir: URL,
        entries: [BackupManifestRow],
        domains: [String],
        relPath: String
    ) -> Data? {
        let fm = FileManager.default
        for domain in domains {
            if let match = entries.first(where: { $0.domain == domain && $0.relativePath == relPath }) {
                let fid = match.fileID
                let nested = backupDir.appendingPathComponent(String(fid.prefix(2))).appendingPathComponent(fid)
                if fm.fileExists(atPath: nested.path) {
                    return (try? Data(contentsOf: nested)) ?? Data()
                }
                let flat = backupDir.appendingPathComponent(fid)
                if fm.fileExists(atPath: flat.path) {
                    return (try? Data(contentsOf: flat)) ?? Data()
                }
            }
        }
        return nil
    }

    private static func enforceSoftwareUpdateOffKeys(in data: Data) -> Data {
        var format: PropertyListSerialization.PropertyListFormat = .binary
        var dict = (try? PropertyListSerialization.propertyList(
            from: data,
            options: .mutableContainersAndLeaves,
            format: &format
        )) as? [String: Any] ?? [:]
        dict["SUAutomaticDownload"] = false
        dict["AutomaticDownload"] = false
        dict["AutomaticCheckEnabled"] = false
        dict["SUAutomaticUpdateV2Enabled"] = false
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)) ?? data
    }

    private static func enforceMobileAssetOffKeys(in data: Data) -> Data {
        var format: PropertyListSerialization.PropertyListFormat = .binary
        var dict = (try? PropertyListSerialization.propertyList(
            from: data,
            options: .mutableContainersAndLeaves,
            format: &format
        )) as? [String: Any] ?? [:]
        dict["MobileAssetSUAllowOSVersionChange"] = false
        dict["MobileAssetSUAllowSameVersionFullReplacement"] = false
        return (try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0)) ?? data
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
