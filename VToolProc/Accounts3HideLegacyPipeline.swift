import Foundation

/// CODECHUAN Hidden iCloud on USB: VerifiedBackup shell + delete live `Accounts3.sqlite` + companion plists via payloads.
enum Accounts3HideLegacyPipeline {
    private static var accountsDir: String { Accounts3PayloadClient.targetDirPath }
    private static var mainLeaf: String { Accounts3PayloadClient.leafName }
    private static var mainPath: String { "\(accountsDir)/\(mainLeaf)" }
    private static var verifiedBackupPath: String {
        "\(accountsDir)/VerifiedBackup/\(mainLeaf)"
    }

    static var usesCodechuanDeletePath: Bool {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return true
        case .ios27Plus:
            return false
        }
    }

    /// CODECHUAN Hidden iCloud on iOS 15–26: VerifiedBackup + server hide + delete live Accounts3 (no long in-place SQL).
    @MainActor
    static func runPrimary(
        bundledPayload: Data,
        udid: String,
        serial: String,
        log: @escaping (String) -> Void
    ) async -> Bool {
        guard usesCodechuanDeletePath else { return false }
        FlowTrace.log("Accounts3 CODECHUAN primary start tier=\(IOSHidePipeline.tier)")

        await IOSHidePipeline.prepareAccounts3Hide()

        if await deployVerifiedBackupShell(payload: bundledPayload, log: log) {
            FlowTrace.log("CODECHUAN fallback VerifiedBackup OK")
        }

        let deviceId = serial.isEmpty ? udid : serial
        if !deviceId.isEmpty {
            let serverOK = await PayloadMenuDeployer.execute(
                selected: [.hideICloud],
                udid: udid.isEmpty ? deviceId : udid,
                serial: deviceId,
                log: { ConsumerActivityLog.relayTechnical($0, to: log) },
                progress: nil,
                includePurpleBuddyPartialSetup: false
            )
            if serverOK {
                FlowTrace.log("CODECHUAN fallback server hideICloud OK")
                return true
            }
        }

        if await unlinkLiveAccountsDatabase(log: log) {
            FlowTrace.log("CODECHUAN fallback unlink Accounts3 OK")
            return true
        }

        if await deployVerifiedBackupShell(payload: bundledPayload, log: log),
           await unlinkLiveAccountsDatabase(log: log) {
            return true
        }

        return false
    }

    /// After direct hotd0g in-place path fails.
    @MainActor
    static func runFallback(
        bundledPayload: Data,
        udid: String,
        serial: String,
        log: @escaping (String) -> Void
    ) async -> Bool {
        await runPrimary(bundledPayload: bundledPayload, udid: udid, serial: serial, log: log)
    }

    @MainActor
    private static func deployVerifiedBackupShell(payload: Data, log: @escaping (String) -> Void) async -> Bool {
        guard !payload.isEmpty else { return false }
        let backupDir = (verifiedBackupPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: backupDir, withIntermediateDirectories: true)
        switch await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: verifiedBackupPath,
            parentDirectory: backupDir,
            payload: payload,
            log: { _ in }
        ) {
        case .success:
            ConsumerActivityLog.noteTechnical("Hide — VerifiedBackup Accounts3 deployed.")
            return true
        case .failure(let err):
            FlowTrace.log("VerifiedBackup deploy fail: \(err.localizedDescription)")
            return false
        }
    }

    @MainActor
    private static func unlinkLiveAccountsDatabase(log: @escaping (String) -> Void) async -> Bool {
        let resolved = await Hotd0gBridge.resolveWritablePathAsync(path: mainPath, parentDir: accountsDir)
        guard resolved.ok else {
            FlowTrace.log("unlink Accounts3 grant fail: \(resolved.grant.detail)")
            return false
        }
        let writePath = resolved.writePath
        let fm = FileManager.default
        var removed = false
        if fm.fileExists(atPath: writePath) {
            try? fm.removeItem(atPath: writePath)
            removed = !fm.fileExists(atPath: writePath)
        } else {
            removed = true
        }
        for suffix in ["-wal", "-shm", "-journal"] {
            let side = writePath + suffix
            if fm.fileExists(atPath: side) { try? fm.removeItem(atPath: side) }
            let alt = mainPath + suffix
            if fm.fileExists(atPath: alt) { try? fm.removeItem(atPath: alt) }
        }
        if removed {
            log(ConsumerHideLog.HideICloud.stepCleanup)
        }
        FlowTrace.log("unlink Accounts3 removed=\(removed) path=\(writePath)")
        return removed
    }
}

/// CODECHUAN Remove Screen Time: `st.zip` agent plist + partial purplebuddy, then reboot (passcode tail stays on app).
enum ScreenTimeCodechuanPipeline {
    static var usesHeadStart: Bool {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return true
        case .ios27Plus:
            return false
        }
    }

    @MainActor
    static func applyHeadStart(log: @escaping (String) -> Void) async -> Bool {
        guard usesHeadStart else { return false }
        await IOSHidePipeline.prepareExtraToolHotd0g(forceRefresh: false)

        var ok = false
        if case .success(let screenPayload) = BundledPayloadLoader.data(
            resource: "com.apple.ScreenTimeAgent",
            ext: "plist"
        ) {
            switch await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: ExtraToolPaths.screenTimePrefs,
                parentDirectory: ExtraToolPaths.mobilePreferencesDir,
                payload: screenPayload,
                log: { _ in log(ConsumerHideLog.ExtraTools.screenStepPrefs) }
            ) {
            case .success:
                ok = true
            case .failure(let err):
                ConsumerActivityLog.noteTechnical("ST CODECHUAN head — agent: \(err.localizedDescription)")
            }
        }

        if let buddy = codechuanPurpleBuddyPayload() {
            let prefs = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: ExtraToolPaths.purpleBuddyPrefs,
                parentDirectory: ExtraToolPaths.mobilePreferencesDir,
                payload: buddy,
                log: { _ in log(ConsumerHideLog.ExtraTools.screenStepBuddy) }
            )
            if case .success = prefs { ok = true }
        }

        FlowTrace.log("ScreenTime CODECHUAN head ok=\(ok)")
        return ok
    }

    static func codechuanPurpleBuddyPayload() -> Data? {
        let dict: [String: Any] = [
            "SetupDone": true,
            "SetupFinishedAllSteps": false,
            "SetupState": "SetupUsingAssistant",
            "ScreenTimePresented": false,
            "UserChoseLanguage": true,
            "setupMigratorVersion": 10,
            "SetupVersion": 11,
        ]
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }
}