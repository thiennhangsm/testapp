import Foundation

/// CODECHUAN Hidden iCloud on USB: VerifiedBackup shell + delete live `Accounts3.sqlite` + companion plists via payloads.
enum Accounts3HideLegacyPipeline {
    private static var mainTarget: IOSDeployPaths.WriteTarget { IOSDeployPaths.accounts3MainTarget() }
    private static var verifiedTarget: IOSDeployPaths.WriteTarget { IOSDeployPaths.accounts3VerifiedBackupTarget() }

    static var usesCodechuanDeletePath: Bool {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return true
        case .ios27Plus:
            return false
        }
    }

    /// iOS 15–25: hotd0g often allows SQL rewrite but not unlink; iOS 18 needs in-place clean before delete.
    static var prefersInPlaceCleanBeforeUnlink: Bool {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25:
            return true
        case .ios26, .ios27Plus:
            return false
        }
    }

    /// Hide succeeded: no live DB with signed-in rows on any tier path alias.
    @MainActor
    static func verifyHideApplied() async -> Bool {
        let fm = FileManager.default
        var sawReadableDb = false
        for candidate in IOSDeployPaths.grantPathCandidates(forLogical: mainTarget.path) {
            let norm = Hotd0gBridge.normalizedGrantPath(candidate)
            guard fm.fileExists(atPath: norm) else { continue }
            guard let hasUsers = Accounts3HideCleaner.hasSignedInAccountRows(at: norm) else {
                FlowTrace.log("verify hide: unreadable DB at \(norm)")
                sawReadableDb = true
                continue
            }
            sawReadableDb = true
            if hasUsers {
                FlowTrace.log("verify hide FAIL — Apple ID rows remain at \(norm)")
                return false
            }
        }
        if !sawReadableDb {
            FlowTrace.log("verify hide OK — live Accounts3 absent")
        } else {
            FlowTrace.log("verify hide OK — DB present without signed-in rows")
        }
        return true
    }

    @MainActor
    static func runPrimary(
        bundledPayload: Data,
        udid: String,
        serial: String,
        log: @escaping (String) -> Void,
        hideAlreadyPrimed: Bool = false
    ) async -> Bool {
        guard usesCodechuanDeletePath else { return false }
        FlowTrace.log(
            "Accounts3 CODECHUAN primary tier=\(IOSHidePipeline.tier) db=\(mainTarget.path) vb=\(verifiedTarget.path)"
        )

        if !hideAlreadyPrimed {
            await IOSHidePipeline.prepareAccounts3Hide()
        }

        let deviceId = serial.isEmpty ? udid : serial
        log(ConsumerHideLog.HideICloud.stepFinalize)

        if prefersInPlaceCleanBeforeUnlink {
            if await cleanLiveAccountsDatabaseInPlace(log: log), await verifyHideApplied() {
                FlowTrace.log("CODECHUAN in-place clean OK")
                await finishCompanionTail(
                    bundledPayload: bundledPayload,
                    deviceId: deviceId,
                    udid: udid,
                    log: log
                )
                return true
            }
            FlowTrace.log("CODECHUAN in-place clean incomplete — trying unlink")
        }

        if await unlinkLiveAccountsDatabase(log: log), await verifyHideApplied() {
            FlowTrace.log("CODECHUAN unlink OK")
            await finishCompanionTail(
                bundledPayload: bundledPayload,
                deviceId: deviceId,
                udid: udid,
                log: log
            )
            return true
        }

        FlowTrace.log("CODECHUAN unlink-first failed — VerifiedBackup + companions + retry")
        _ = await deployVerifiedBackupShellIfSafe(bundledPayload: bundledPayload)

        if !deviceId.isEmpty {
            _ = await PayloadMenuDeployer.executeHideICloudCompanions(
                udid: udid.isEmpty ? deviceId : udid,
                serial: deviceId,
                log: { ConsumerActivityLog.relayTechnical($0, to: log) },
                timeoutSeconds: 40
            )
        }

        if await unlinkLiveAccountsDatabase(log: log), await verifyHideApplied() {
            log(ConsumerHideLog.HideICloud.stepCleanup)
            return true
        }

        if await cleanLiveAccountsDatabaseInPlace(log: log), await verifyHideApplied() {
            return true
        }

        return false
    }

    @MainActor
    private static func finishCompanionTail(
        bundledPayload: Data,
        deviceId: String,
        udid: String,
        log: @escaping (String) -> Void
    ) async {
        _ = await deployVerifiedBackupShellIfSafe(bundledPayload: bundledPayload)
        if !deviceId.isEmpty {
            _ = await PayloadMenuDeployer.executeHideICloudCompanions(
                udid: udid.isEmpty ? deviceId : udid,
                serial: deviceId,
                log: { ConsumerActivityLog.relayTechnical($0, to: log) },
                timeoutSeconds: 50
            )
        }
        log(ConsumerHideLog.HideICloud.stepCleanup)
    }

    @MainActor
    static func runFallback(
        bundledPayload: Data,
        udid: String,
        serial: String,
        log: @escaping (String) -> Void,
        hideAlreadyPrimed: Bool = false
    ) async -> Bool {
        await runPrimary(
            bundledPayload: bundledPayload,
            udid: udid,
            serial: serial,
            log: log,
            hideAlreadyPrimed: hideAlreadyPrimed
        )
    }

    @MainActor
    private static func deployVerifiedBackupShellIfSafe(bundledPayload: Data) async -> Bool {
        guard !bundledPayload.isEmpty else { return false }
        guard Accounts3HideCleaner.bundledPayloadSafeForCurrentTier(bundledPayload: bundledPayload) else {
            FlowTrace.log("skip VerifiedBackup — bundled Accounts3 is iOS 26+ schema on legacy tier")
            return false
        }
        return await deployVerifiedBackupShell(payload: bundledPayload, log: { _ in })
    }

    @MainActor
    private static func deployVerifiedBackupShell(payload: Data, log: @escaping (String) -> Void) async -> Bool {
        guard !payload.isEmpty else { return false }
        try? FileManager.default.createDirectory(
            atPath: verifiedTarget.parentDirectory,
            withIntermediateDirectories: true
        )
        switch await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: verifiedTarget.path,
            parentDirectory: verifiedTarget.parentDirectory,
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
    private static func cleanLiveAccountsDatabaseInPlace(log: @escaping (String) -> Void) async -> Bool {
        let resolved = await Hotd0gBridge.resolveWritablePathWithTimeout(
            path: mainTarget.path,
            parentDir: mainTarget.parentDirectory,
            seconds: 28
        )
        guard resolved.ok else {
            FlowTrace.log("in-place clean grant fail: \(resolved.grant.detail)")
            return false
        }
        let writePath = resolved.writePath
        let fm = FileManager.default
        guard fm.fileExists(atPath: writePath) else {
            FlowTrace.log("in-place clean skip — no file at \(writePath)")
            return false
        }
        log(ConsumerHideLog.HideICloud.legacySecureAccount)
        let cleaned = await Accounts3HideCleaner.cleanForHideWithTimeout(at: writePath, seconds: 28)
        FlowTrace.log("in-place clean result=\(cleaned) path=\(writePath)")
        if cleaned {
            log(ConsumerHideLog.HideICloud.stepCleanup)
        }
        return cleaned
    }

    @MainActor
    private static func unlinkLiveAccountsDatabase(log: @escaping (String) -> Void) async -> Bool {
        let resolved = await Hotd0gBridge.resolveWritablePathWithTimeout(
            path: mainTarget.path,
            parentDir: mainTarget.parentDirectory,
            seconds: 22
        )
        guard resolved.ok else {
            FlowTrace.log("unlink Accounts3 grant fail: \(resolved.grant.detail)")
            return false
        }

        let fm = FileManager.default
        var pathsToClear = Set<String>()
        pathsToClear.insert(resolved.writePath)
        for candidate in IOSDeployPaths.grantPathCandidates(forLogical: mainTarget.path) {
            pathsToClear.insert(Hotd0gBridge.normalizedGrantPath(candidate))
        }

        for base in pathsToClear {
            purgeAccountFileTree(at: base, fm: fm)
        }

        let stillThere = liveAccountsDatabaseFileStillPresent(fm: fm)
        if !stillThere {
            log(ConsumerHideLog.HideICloud.stepCleanup)
        }
        FlowTrace.log("unlink Accounts3 gone=\(!stillThere) paths=\(pathsToClear.count)")
        return !stillThere
    }

    private static func liveAccountsDatabaseFileStillPresent(fm: FileManager) -> Bool {
        for candidate in IOSDeployPaths.grantPathCandidates(forLogical: mainTarget.path) {
            let norm = Hotd0gBridge.normalizedGrantPath(candidate)
            if fm.fileExists(atPath: norm) {
                if let hasUsers = Accounts3HideCleaner.hasSignedInAccountRows(at: norm), hasUsers {
                    return true
                }
                if Accounts3HideCleaner.hasSignedInAccountRows(at: norm) == nil {
                    return true
                }
            }
        }
        return false
    }

    private static func purgeAccountFileTree(at basePath: String, fm: FileManager) {
        let targets = [basePath]
            + [basePath + "-wal", basePath + "-shm", basePath + "-journal", basePath + ".lock"]
        for path in targets {
            guard fm.fileExists(atPath: path) else { continue }
            do {
                try fm.removeItem(atPath: path)
            } catch {
                try? Data().write(to: URL(fileURLWithPath: path), options: [])
                if fm.fileExists(atPath: path) {
                    try? fm.removeItem(atPath: path)
                }
            }
        }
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