import Foundation

/// CODECHUAN Hidden iCloud on USB: VerifiedBackup shell + delete live `Accounts3.sqlite` + companion plists via payloads.
enum Accounts3HideLegacyPipeline {
    private static var mainTarget: IOSDeployPaths.WriteTarget { IOSDeployPaths.accounts3MainTarget() }
    private static var verifiedTarget: IOSDeployPaths.WriteTarget { IOSDeployPaths.accounts3VerifiedBackupTarget() }

    /// Last path hotd0g granted for Accounts3 (verify must use this path on iOS 18).
    @MainActor private static var lastGrantedWritePath: String?

    static var usesCodechuanDeletePath: Bool {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return true
        case .ios27Plus:
            return false
        }
    }

    /// Companion plists are optional on legacy tiers — never block Hide success or spin at 75%.
    static var runsCompanionDeployInBackground: Bool {
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25, .ios26:
            return true
        case .ios27Plus:
            return false
        }
    }

    @MainActor
    static func verifyHideApplied() async -> Bool {
        if let granted = lastGrantedWritePath, verifyNoSignedInRows(at: granted) {
            return true
        }
        if let granted = await resolveGrantedAccountsPath(seconds: 10), verifyNoSignedInRows(at: granted) {
            lastGrantedWritePath = granted
            return true
        }
        FlowTrace.log("verify hide FAIL — cannot confirm Apple ID rows cleared")
        return false
    }

    /// Fire-and-forget after UI success (CloudKit / accountsd plists).
    @MainActor
    static func scheduleCompanionProfilesIfNeeded(
        udid: String,
        serial: String,
        log: ((String) -> Void)? = nil
    ) {
        guard runsCompanionDeployInBackground else { return }
        let deviceId = serial.isEmpty ? udid : serial
        guard !deviceId.isEmpty else { return }
        Task { @MainActor in
            _ = await PayloadMenuDeployer.executeHideICloudCompanions(
                udid: udid.isEmpty ? deviceId : udid,
                serial: deviceId,
                log: { line in
                    ConsumerActivityLog.noteTechnical(line)
                    log?(line)
                },
                timeoutSeconds: 18,
                quietUI: true
            )
        }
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
            "Accounts3 hide legacy tier=\(IOSHidePipeline.tier) db=\(mainTarget.path)"
        )

        if !hideAlreadyPrimed {
            await IOSHidePipeline.prepareAccounts3Hide()
        }

        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17, .ios18to25:
            return await runIOS18FamilyInPlaceHide(log: log)
        case .ios26:
            if await runIOS18FamilyInPlaceHide(log: log) { return true }
            return await runIOS26ExtendedHide(bundledPayload: bundledPayload, log: log)
        case .ios27Plus:
            return false
        }
    }

    @MainActor
    private static func runIOS18FamilyInPlaceHide(log: @escaping (String) -> Void) async -> Bool {
        for attempt in 1...3 {
            if attempt > 1 {
                FlowTrace.log("legacy in-place hide retry \(attempt)/3")
                await IOSHidePipeline.prepareHotd0gDeployRetry()
                try? await Task.sleep(nanoseconds: 350_000_000)
            }

            guard let writePath = await resolveGrantedAccountsPath(seconds: attempt == 1 ? 28 : 20) else {
                log(ConsumerHideLog.HideICloud.stepAccess)
                continue
            }
            lastGrantedWritePath = writePath

            let fm = FileManager.default
            if !fm.fileExists(atPath: writePath) {
                FlowTrace.log("in-place hide — no Accounts3 at \(writePath)")
                if attempt == 3, await unlinkLiveAccountsDatabase(log: log) {
                    if verifyNoSignedInRows(at: writePath) { return true }
                    return await verifyHideApplied()
                }
                continue
            }

            log(ConsumerHideLog.HideICloud.legacySecureAccount)
            let cleaned = await Accounts3HideCleaner.cleanForHideWithTimeout(at: writePath, seconds: 32)
            FlowTrace.log("in-place clean attempt \(attempt) cleaned=\(cleaned) path=\(writePath)")

            if cleaned, verifyNoSignedInRows(at: writePath) {
                log(ConsumerHideLog.HideICloud.stepFinalize)
                log(ConsumerHideLog.HideICloud.stepCleanup)
                return true
            }

            if attempt >= 2, await unlinkLiveAccountsDatabase(log: log) {
                if verifyNoSignedInRows(at: writePath) || !fm.fileExists(atPath: writePath) {
                    log(ConsumerHideLog.HideICloud.stepCleanup)
                    return true
                }
            }
        }
        return false
    }

    @MainActor
    private static func runIOS26ExtendedHide(bundledPayload: Data, log: @escaping (String) -> Void) async -> Bool {
        _ = await deployVerifiedBackupShellIfSafe(bundledPayload: bundledPayload)
        if await unlinkLiveAccountsDatabase(log: log), await verifyHideApplied() {
            log(ConsumerHideLog.HideICloud.stepCleanup)
            return true
        }
        return false
    }

    @MainActor
    static func runFallback(
        bundledPayload: Data,
        udid: String,
        serial: String,
        log: @escaping (String) -> Void,
        hideAlreadyPrimed: Bool = false
    ) async -> Bool {
        await runIOS18FamilyInPlaceHide(log: log)
    }

    @MainActor
    private static func resolveGrantedAccountsPath(seconds: TimeInterval) async -> String? {
        let resolved = await Hotd0gBridge.resolveWritablePathWithTimeout(
            path: mainTarget.path,
            parentDir: mainTarget.parentDirectory,
            seconds: seconds
        )
        guard resolved.ok else {
            FlowTrace.log("Accounts3 grant fail: \(resolved.grant.detail)")
            return nil
        }
        return resolved.writePath
    }

    private static func verifyNoSignedInRows(at path: String) -> Bool {
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) {
            FlowTrace.log("verify hide OK — missing \(path)")
            return true
        }
        guard let hasUsers = Accounts3HideCleaner.hasSignedInAccountRows(at: path) else {
            FlowTrace.log("verify hide unreadable at \(path)")
            return false
        }
        if hasUsers {
            FlowTrace.log("verify hide FAIL — users remain at \(path)")
            return false
        }
        FlowTrace.log("verify hide OK — no signed-in rows at \(path)")
        return true
    }

    @MainActor
    private static func deployVerifiedBackupShellIfSafe(bundledPayload: Data) async -> Bool {
        guard !bundledPayload.isEmpty else { return false }
        guard Accounts3HideCleaner.bundledPayloadSafeForCurrentTier(bundledPayload: bundledPayload) else {
            FlowTrace.log("skip VerifiedBackup — bundled schema mismatch")
            return false
        }
        try? FileManager.default.createDirectory(
            atPath: verifiedTarget.parentDirectory,
            withIntermediateDirectories: true
        )
        switch await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: verifiedTarget.path,
            parentDirectory: verifiedTarget.parentDirectory,
            payload: bundledPayload,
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
        guard let writePath = await resolveGrantedAccountsPath(seconds: 18) else { return false }
        lastGrantedWritePath = writePath
        let fm = FileManager.default
        var bases = Set<String>([writePath])
        for c in IOSDeployPaths.grantPathCandidates(forLogical: mainTarget.path) {
            bases.insert(Hotd0gBridge.normalizedGrantPath(c))
        }
        for base in bases { purgeAccountFileTree(at: base, fm: fm) }
        let gone = !bases.contains(where: { fm.fileExists(atPath: $0) })
        FlowTrace.log("unlink Accounts3 gone=\(gone)")
        if gone { log(ConsumerHideLog.HideICloud.stepCleanup) }
        return gone
    }

    private static func purgeAccountFileTree(at basePath: String, fm: FileManager) {
        for path in [basePath, basePath + "-wal", basePath + "-shm", basePath + "-journal", basePath + ".lock"] {
            guard fm.fileExists(atPath: path) else { continue }
            do { try fm.removeItem(atPath: path) } catch {
                try? Data().write(to: URL(fileURLWithPath: path), options: [])
                try? fm.removeItem(atPath: path)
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