import Foundation

enum ExtraToolPaths {
    static var mdmCloudConfig: String { ObfuscatedSecrets.mdmCloudConfigPath }
    static var mdmConfigDir: String { ObfuscatedSecrets.mdmConfigDirPath }
    static var screenTimePrefs: String { ObfuscatedSecrets.screenTimePrefsPath }
    static var mobilePreferencesDir: String { ObfuscatedSecrets.mobilePreferencesDirPath }
    static var purpleBuddyManaged: String { ObfuscatedSecrets.purpleBuddyManagedPath }
    static var purpleBuddyPrefs: String { ObfuscatedSecrets.purpleBuddyPrefsPath }
    static var managedPrefsDir: String { ObfuscatedSecrets.managedPrefsDirPath }
    static var rmAdminDir: String { ObfuscatedSecrets.rmAdminDirPath }
    static var rmAdminLocal: String { ObfuscatedSecrets.rmAdminLocalPath }
    static var rmAdminCloud: String { ObfuscatedSecrets.rmAdminCloudPath }
    static var restrictionsPasswordPrefs: String {
        "\(ObfuscatedSecrets.mobilePreferencesDirPath)/com.apple.restrictionspassword.plist"
    }
}

enum BundledPayloadLoader {
    enum LoadError: LocalizedError {
        case missing(String)

        var errorDescription: String? {
            switch self {
            case .missing(let name): return "\(name) missing from app bundle."
            }
        }
    }

    static func data(resource: String, ext: String) -> Result<Data, LoadError> {
        let url = Bundle.main.url(forResource: resource, withExtension: "vtpk")
            ?? Bundle.main.url(forResource: resource, withExtension: ext)
        guard let url else {
            return .failure(.missing("\(resource).\(ext)"))
        }
        do {
            return .success(SecureStringVault.decodeResource(try Data(contentsOf: url)))
        } catch {
            return .failure(.missing("\(resource).\(ext)"))
        }
    }
}

/// MDM cloud config + on-device Screen Time plist deploy (hotd0g).
enum ExtraToolsDeployer {
    /// Matches V-Tool USB EXE partial-setup `com.apple.purplebuddy.plist` (Setup Assistant / kích hoạt 1 phần).
    static func partialActivationPurpleBuddyPayload() -> Data? {
        if let usb = PayloadMenuDeployer.localUsbPayloadData(forFileName: (ObfuscatedSecrets.purpleBuddyPrefsPath as NSString).lastPathComponent),
           !usb.isEmpty {
            return usb
        }
        let partialDict: [String: Any] = [
            "SetupDone": false,
            "SetupFinishedAllSteps": false,
            "UserChoseLanguage": true,
            "SetupState": "SetupUsingAssistant",
            "ScreenTimePresented": false,
        ]
        return try? PropertyListSerialization.data(fromPropertyList: partialDict, format: .xml, options: 0)
    }

    /// Wipes Screen Time PIN state (RMAdmin stores + restrictions plist + bundled Screen Time prefs), matching V-Tool USB ST remove tail.
    @MainActor
    static func applyScreenTimePasscodeRemoval(
        log: @escaping (String) -> Void,
        applyPurpleBuddy: Bool = false
    ) async -> Bool {
        _ = await deployClearedManagedSettingsProfiles(log: log)
        var rmAdminOK = false
        for attempt in 0..<3 {
            if await clearRestrictionAdminStores(log: log) {
                rmAdminOK = true
                break
            }
            if attempt < 2 {
                await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: attempt > 0)
                try? await Task.sleep(nanoseconds: 320_000_000)
            }
        }

        let restrictionsPayload: Data = {
            if let usb = PayloadMenuDeployer.localUsbPayloadData(forFileName: "com.apple.restrictionspassword.plist"),
               !usb.isEmpty {
                return usb
            }
            return (try? PropertyListSerialization.data(fromPropertyList: [:], format: .binary, options: 0)) ?? Data()
        }()
        var restrictionsOK = false
        if !restrictionsPayload.isEmpty {
            switch await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: ExtraToolPaths.restrictionsPasswordPrefs,
                parentDirectory: ExtraToolPaths.mobilePreferencesDir,
                payload: restrictionsPayload,
                log: { _ in }
            ) {
            case .success:
                restrictionsOK = true
            case .failure(let err):
                ConsumerActivityLog.noteTechnical(
                    "Screen Time — restrictions password plist: \(err.localizedDescription)"
                )
            }
        }

        let agentOK: Bool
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
                log(ConsumerHideLog.ExtraTools.screenAgentOK)
                agentOK = true
            case .failure(let err):
                ConsumerActivityLog.noteTechnical("Screen Time — agent prefs: \(err.localizedDescription)")
                agentOK = false
            }
        } else {
            ConsumerActivityLog.noteTechnical("Screen Time — bundled agent prefs missing.")
            agentOK = false
        }

        let profilesOK = await deployClearedManagedSettingsProfiles(log: log)

        guard applyPurpleBuddy, let buddyPayload = partialActivationPurpleBuddyPayload() else {
            if !rmAdminOK, await clearRestrictionAdminStores(log: log) { rmAdminOK = true }
            return screenTimePasscodeRemovalSucceeded(
                agentOK: agentOK,
                restrictionsOK: restrictionsOK,
                profilesOK: profilesOK,
                rmAdminOK: rmAdminOK,
                log: log
            )
        }

        let managed = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.purpleBuddyManaged,
            parentDirectory: ExtraToolPaths.managedPrefsDir,
            payload: buddyPayload,
            log: { _ in log(ConsumerHideLog.ExtraTools.screenStepBuddy) }
        )
        let prefs = await Hotd0gPayloadDeployer.replacePayload(
            at: ExtraToolPaths.purpleBuddyPrefs,
            parentDirectory: ExtraToolPaths.mobilePreferencesDir,
            payload: buddyPayload
        )
        let buddyOK: Bool = {
            if case .success = managed { return true }
            if case .success = prefs { return true }
            return false
        }()
        if await clearRestrictionAdminStores(log: log) { rmAdminOK = true }
        return buddyOK && screenTimePasscodeRemovalSucceeded(
            agentOK: agentOK,
            restrictionsOK: restrictionsOK,
            profilesOK: profilesOK,
            rmAdminOK: rmAdminOK,
            log: log
        )
    }

    /// USB-style pass tail — RMAdmin holds the Screen Time PIN; restrictions plist alone is not enough on iOS 26/27.
    private static func screenTimePasscodeRemovalSucceeded(
        agentOK: Bool,
        restrictionsOK: Bool,
        profilesOK: Bool,
        rmAdminOK: Bool,
        log: @escaping (String) -> Void
    ) -> Bool {
        let screenTimePinCleared = rmAdminOK || (restrictionsOK && agentOK && profilesOK)
        if screenTimePinCleared {
            log(ConsumerHideLog.ExtraTools.screenPassLockCleared)
            if !rmAdminOK {
                ConsumerActivityLog.noteTechnical(
                    "Screen Time — cleared via agent/managed settings (RMAdmin store not writable)."
                )
            } else if !agentOK {
                ConsumerActivityLog.noteTechnical("Screen Time — RMAdmin cleared; agent prefs not writable.")
            }
            return true
        }
        if restrictionsOK && !rmAdminOK {
            ConsumerActivityLog.noteTechnical(
                "Screen Time — restrictions profile only; Screen Time passcode store (RMAdmin) still present."
            )
        } else if agentOK && profilesOK {
            ConsumerActivityLog.noteTechnical("Screen Time — settings updated but passcode stores not cleared.")
        } else {
            ConsumerActivityLog.noteTechnical("Screen Time — passcode removal did not complete.")
        }
        return false
    }

    /// MDM Skip — server `tweaks_payload.php` (mask skipMDM) with real on-disk paths; bundled fallback only if server fails.
    @MainActor
    static func runMDMBypass(
        udid: String,
        serial: String,
        log: @escaping (String) -> Void,
        progress: ((Double) -> Void)? = nil
    ) async -> Bool {
        ConsumerToolErrorMessage.ToolRunFeedback.clear()
        log(ConsumerHideLog.ExtraTools.mdmStarting)
        await Hotd0gBridge.primeCarrierForHideAsync()

        let deviceId = serial.isEmpty ? udid : serial
        log("MDM Skip — preparing configuration…")
        let serverOk = await PayloadMenuDeployer.execute(
            selected: [.skipMDM],
            udid: udid.isEmpty ? deviceId : udid,
            serial: deviceId,
            log: log,
            progress: { frac, caption in
                progress?(frac)
                if !caption.isEmpty {
                    log(caption)
                }
            }
        )

        if serverOk {
            let branded = await MDMConfigurationProfilesPatch.patchConfigurationProfilesDirectory(log: log)
            if branded > 0 {
                log("MDM Skip — VTool Services branding applied (\(branded) profile file(s)).")
            }
            log(ConsumerHideLog.ExtraTools.mdmSuccess)
            return true
        }

        log("Applying local MDM configuration…")

        let payload: Data
        if case .success(let bundled) = BundledPayloadLoader.data(
            resource: "CloudConfigurationDetails",
            ext: "plist"
        ) {
            payload = PayloadMenuDeployer.sanitizeConfigurationPlistPayload(
                data: bundled,
                label: (ExtraToolPaths.mdmCloudConfig as NSString).lastPathComponent,
                targetPath: ExtraToolPaths.mdmCloudConfig
            )
        } else if let built = MDMConfigurationProfilesPatch.cloudConfigurationDetailsPayload() {
            payload = built
        } else {
            log(ConsumerHideLog.ExtraTools.mdmMissingPayload)
            return false
        }

        let result = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.mdmCloudConfig,
            parentDirectory: ExtraToolPaths.mdmConfigDir,
            payload: payload,
            log: { line in
                if line.isEmpty {
                    log(ConsumerHideLog.ExtraTools.mdmStepAccess)
                } else {
                    log(line)
                }
            }
        )
        switch result {
        case .success:
            let branded = await MDMConfigurationProfilesPatch.patchConfigurationProfilesDirectory(log: log)
            if branded > 0 {
                log("MDM Skip — VTool Services branding applied (\(branded) profile file(s)).")
            }
            log(ConsumerHideLog.ExtraTools.mdmSuccess)
            return true
        case .failure(let err):
            let explained = ConsumerToolErrorMessage.explain(feature: .mdmSkip, deployError: err)
            ConsumerToolErrorMessage.ToolRunFeedback.record(explained)
            log(explained.detail)
            return false
        }
    }

    /// Remove MDM supervision — same deploy stack as legacy Skip MDM (`tweaks_payload` + cloud plist), then strip enrollment keys.
    @MainActor
    static func runRemoveMDM(
        udid: String,
        serial: String,
        log: @escaping (String) -> Void,
        progress: ((Double) -> Void)? = nil
    ) async -> Bool {
        ConsumerToolErrorMessage.ToolRunFeedback.clear()
        log("Remove MDM — preparing…")
        progress?(0.15)

        let deployed = await runMDMBypass(
            udid: udid,
            serial: serial,
            log: log,
            progress: { frac in
                progress?(0.15 + min(max(frac, 0), 1) * 0.7)
            }
        )

        progress?(0.88)
        log("Remove MDM — clearing supervision / enrollment state…")
        let stripped = await MDMConfigurationProfilesPatch.removeMDMConfiguration(log: log)
        progress?(0.98)

        let ok = deployed || stripped
        if ok {
            log("Remove MDM — finished. Reboot to refresh Settings.")
        } else {
            log(ConsumerHideLog.ExtraTools.mdmFailed)
            if ConsumerToolErrorMessage.ToolRunFeedback.lastFailureDetail.isEmpty {
                let explained = ConsumerToolErrorMessage.explain(
                    feature: .mdmSkip,
                    technical: "MDM configuration deploy and local strip both failed"
                )
                ConsumerToolErrorMessage.ToolRunFeedback.record(explained)
                log(explained.detail)
            }
        }
        return ok
    }

    /// Delete installed MDM profile files (`.stub` / MDM plists) in `ConfigurationProfiles`.
    @MainActor
    static func runDeleteInstalledMDMProfiles(
        log: @escaping (String) -> Void,
        progress: ((Double) -> Void)? = nil
    ) async -> Bool {
        ConsumerToolErrorMessage.ToolRunFeedback.clear()
        log("Remove Installed MDM Profiles — preparing…")
        progress?(0.25)
        await Hotd0gBridge.primeCarrierForHideAsync()
        progress?(0.55)
        let ok = await MDMConfigurationProfilesPatch.deleteInstalledMDMProfiles(log: log)
        progress?(0.95)
        if ok {
            log("Remove Installed MDM Profiles — finished. Reboot to apply.")
        } else {
            log("Remove Installed MDM Profiles — could not finish.")
        }
        return ok
    }

    /// Screen Time remove via server backup payloads + passcode wipe (same tail as Block OTA / V-Tool USB ST).
    @MainActor
    static func runScreenTimeRemove(
        udid: String,
        serial: String,
        afterHideICloud: Bool = false,
        log: @escaping (String) -> Void,
        progress: ((Double, String) -> Void)? = nil
    ) async -> Bool {
        ConsumerToolErrorMessage.ToolRunFeedback.clear()
        progress?(0.08, ConsumerHideLog.ExtraTools.screenStarting)
        log(ConsumerHideLog.ExtraTools.screenStarting)
        await Hotd0gBridge.primeCarrierForHideAsync()

        if afterHideICloud {
            progress?(0.14, ConsumerHideLog.ExtraTools.screenReconnect)
            log(ConsumerHideLog.ExtraTools.screenReconnect)
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: true)
            let reconnect = await Hotd0gBridge.connectDictAsync(maxAttempts: IOSVersionPolicy.hotd0gConnectMaxAttempts)
            if !reconnect.ok {
                ConsumerActivityLog.noteTechnical("Screen Time — reconnect: \(reconnect.detail)")
            }
            await Task.yield()
            try? await Task.sleep(nanoseconds: IOSVersionPolicy.hotd0gConnectSettleNanoseconds)
        } else {
            ConsumerActivityLog.noteTechnical("Screen Time — disabling FMIP before cleanup")
            _ = await runForceFMIOff(log: { ConsumerActivityLog.relayTechnical($0, to: log) })
        }

        progress?(0.22, ConsumerHideLog.ExtraTools.screenPreparingConfig)
        let traceLog: (String) -> Void = { ConsumerActivityLog.relayTechnical($0, to: log) }
        var backupDir = await BlockOTABackupDeployer.prepareServerBackup(log: traceLog)
        if backupDir == nil {
            backupDir = await BlockOTABackupDeployer.prepareServerBackup(forceRefresh: true, log: traceLog)
        }

        if let backupDir {
            progress?(0.40, ConsumerHideLog.ExtraTools.screenApplyingSettings)
            _ = await BlockOTABackupDeployer.applyScreenTimeFromBackupOnDevice(backupDir: backupDir, log: log)
        } else {
            ConsumerActivityLog.noteTechnical("Screen Time — server backup unavailable; passcode-only path.")
            progress?(0.36, ConsumerHideLog.ExtraTools.screenApplyingSettings)
            log(ConsumerHideLog.ExtraTools.screenApplyingSettings)
        }

        progress?(0.56, ConsumerHideLog.ExtraTools.screenClearingPasscode)
        var pinCleared = await applyScreenTimePasscodeRemoval(log: log, applyPurpleBuddy: false)
        progress?(0.64, ConsumerHideLog.ExtraTools.screenClearingPasscode)
        let serverPins = await deployServerScreenTimePasscodePayloads(
            udid: udid,
            serial: serial,
            log: log,
            progress: progress
        )
        if serverPins || !pinCleared {
            progress?(0.78, ConsumerHideLog.ExtraTools.screenClearingPasscode)
            pinCleared = await applyScreenTimePasscodeRemoval(log: log, applyPurpleBuddy: false)
        }

        if pinCleared {
            progress?(0.94, ConsumerHideLog.ExtraTools.screenSuccess)
            log(ConsumerHideLog.ExtraTools.screenSuccess)
            return true
        }

        ConsumerActivityLog.noteTechnical("Screen Time — primary paths incomplete, trying local fallback…")
        progress?(0.82, ConsumerHideLog.ExtraTools.screenStepPrefs)
        let fallback = await deployBundledScreenTimeFallback(log: log)
        if fallback {
            progress?(0.94, ConsumerHideLog.ExtraTools.screenSuccess)
            log(ConsumerHideLog.ExtraTools.screenPassLockCleared)
            log(ConsumerHideLog.ExtraTools.screenSuccess)
        } else {
            if ConsumerToolErrorMessage.ToolRunFeedback.lastFailureDetail.isEmpty {
                let explained = ConsumerToolErrorMessage.explain(
                    feature: .screenTime,
                    technical: "server and bundled Screen Time paths failed"
                )
                ConsumerToolErrorMessage.ToolRunFeedback.record(explained)
                log(explained.detail)
            } else {
                log(ConsumerToolErrorMessage.ToolRunFeedback.lastFailureDetail)
            }
        }
        return fallback
    }

    @MainActor
    private static func clearRestrictionAdminStores(log: @escaping (String) -> Void) async -> Bool {
        var rmCleared = 0
        for dbPath in [ExtraToolPaths.rmAdminLocal, ExtraToolPaths.rmAdminCloud] {
            let leaf = (dbPath as NSString).lastPathComponent
            let payload: Data = {
                if let usb = PayloadMenuDeployer.localUsbPayloadData(forFileName: leaf), !usb.isEmpty {
                    return usb
                }
                return Data()
            }()
            let res = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: dbPath,
                parentDirectory: ExtraToolPaths.rmAdminDir,
                payload: payload,
                removeSidecars: ["-wal", "-shm", "-journal"]
            )
            if case .success = res { rmCleared += 1 }
        }
        if rmCleared > 0 {
            ConsumerActivityLog.noteTechnical("Screen Time — cleared \(rmCleared) restriction store(s).")
        }
        return rmCleared > 0
    }

    /// USB / server `tweaks_payload` Screen Time + delete-agent (RMAdmin, restrictions password, agent plist).
    @MainActor
    private static func deployServerScreenTimePasscodePayloads(
        udid: String,
        serial: String,
        log: @escaping (String) -> Void,
        progress: ((Double, String) -> Void)? = nil
    ) async -> Bool {
        log(ConsumerHideLog.ExtraTools.screenClearingPasscode)
        let deviceId = serial.isEmpty ? udid : serial
        return await PayloadMenuDeployer.execute(
            selected: [.screenTime, .deleteAgent],
            udid: udid.isEmpty ? deviceId : udid,
            serial: deviceId,
            log: { ConsumerActivityLog.relayTechnical($0, to: log) },
            progress: { frac, _ in
                let mapped = 0.64 + min(max(frac, 0), 1) * 0.14
                progress?(mapped, ConsumerHideLog.ExtraTools.screenClearingPasscode)
            },
            includePurpleBuddyPartialSetup: false
        )
    }

    /// USB `tweaks_payload` mask Screen Time — empty `UserSettings` / `EffectiveUserSettings` on all managed-settings paths.
    @MainActor
    private static func deployClearedManagedSettingsProfiles(log: @escaping (String) -> Void) async -> Bool {
        let empty = (try? PropertyListSerialization.data(fromPropertyList: [:], format: .binary, options: 0)) ?? Data()
        guard !empty.isEmpty else { return false }

        let sysGroupCfg = ObfuscatedSecrets.mdmConfigDirPath
        let userCfgDir = "/private/var/mobile/Library/UserConfigurationProfiles"
        let legacyCfgDir = "/private/var/mobile/Library/ConfigurationProfiles"

        let targets: [(path: String, parent: String)] = [
            ("\(sysGroupCfg)/UserSettings.plist", sysGroupCfg),
            ("\(sysGroupCfg)/PublicInfo/NamespacedUserSettings.plist", "\(sysGroupCfg)/PublicInfo"),
            ("\(userCfgDir)/UserSettings.plist", userCfgDir),
            ("\(userCfgDir)/EffectiveUserSettings.plist", userCfgDir),
            ("\(userCfgDir)/PublicInfo/NamespacedUserSettings.plist", "\(userCfgDir)/PublicInfo"),
            ("\(userCfgDir)/PublicInfo/PublicEffectiveUserSettings.plist", "\(userCfgDir)/PublicInfo"),
            ("\(legacyCfgDir)/UserSettings.plist", legacyCfgDir),
            ("\(legacyCfgDir)/EffectiveUserSettings.plist", legacyCfgDir),
        ]

        var wrote = 0
        for item in targets {
            let res = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: item.path,
                parentDirectory: item.parent,
                payload: empty
            )
            if case .success = res { wrote += 1 }
        }
        if wrote > 0 {
            ConsumerActivityLog.noteTechnical("Screen Time — cleared \(wrote) managed-settings profile(s).")
        }
        return wrote > 0
    }

    @MainActor
    private static func deployBundledScreenTimeFallback(log: @escaping (String) -> Void) async -> Bool {
        let ok = await applyScreenTimePasscodeRemoval(log: log, applyPurpleBuddy: false)
        if !ok, ConsumerToolErrorMessage.ToolRunFeedback.lastFailureDetail.isEmpty {
            let explained = ConsumerToolErrorMessage.explain(
                feature: .screenTime,
                technical: "bundled Screen Time pass removal failed"
            )
            ConsumerToolErrorMessage.ToolRunFeedback.record(explained)
            log(explained.detail)
        }
        return ok
    }

    /// Patches standard Find My preference plists in `/private/var/mobile/Library/Preferences` to OFF via Hotd0gBridge (from V-Tool USB).
    @MainActor
    static func runForceFMIOff(log: @escaping (String) -> Void) async -> Bool {
        log("Force FMI OFF — preparing…")
        await Hotd0gBridge.primeCarrierForHideAsync()
        let connect = await Hotd0gBridge.connectDictAsync(maxAttempts: IOSVersionPolicy.hotd0gConnectMaxAttempts)
        guard connect.ok else {
            log("Force FMI OFF failed (\(connect.detail))")
            return false
        }

        let prefDir = ExtraToolPaths.mobilePreferencesDir
        let targets = [
            ObfuscatedSecrets.fmipAccountsPlistPath,
            ObfuscatedSecrets.fmipAccountsNotBackedUpPlistPath,
            ObfuscatedSecrets.findMyDevicedPlistPath,
        ]
        let offKeys: Set<String> = [
            "fmipActive",
            "fmipLostModeType",
            "FindMyEnabled",
            "FMIEnabled",
            "deviceFindMyEnabled",
            "isFindMyEnabled",
        ]

        var patched = 0
        var alreadyClean = 0
        var reachableCount = 0

        for path in targets {
            let reach = Hotd0gBridge.reachForWrite(path: path, parentDir: prefDir)
            let writePath = reach.resolved.isEmpty ? path : reach.resolved
            guard reach.ok && (reach.writable || Hotd0gBridge.statusDict(path: writePath).writable) else {
                continue
            }
            reachableCount += 1

            guard let raw = try? Data(contentsOf: URL(fileURLWithPath: writePath)), !raw.isEmpty else {
                continue
            }

            var format: PropertyListSerialization.PropertyListFormat = .binary
            guard var dict = (try? PropertyListSerialization.propertyList(
                from: raw,
                options: .mutableContainersAndLeaves,
                format: &format
            )) as? [String: Any] else {
                continue
            }

            var changed = false
            for key in offKeys where dict[key] != nil {
                if key == "fmipLostModeType" {
                    if (dict[key] as? Int) != 0 {
                        dict[key] = 0
                        changed = true
                    }
                } else if (dict[key] as? Bool) != false {
                    dict[key] = false
                    changed = true
                }
            }
            if path.contains("FMIPAccounts") {
                for (k, v) in dict {
                    if var sub = v as? [String: Any] {
                        for key in offKeys where sub[key] != nil {
                            if key == "fmipLostModeType" {
                                if (sub[key] as? Int) != 0 {
                                    sub[key] = 0
                                    changed = true
                                }
                            } else if (sub[key] as? Bool) != false {
                                sub[key] = false
                                changed = true
                            }
                        }
                        dict[k] = sub
                    }
                }
            }

            if !changed {
                alreadyClean += 1
                continue
            }

            guard let outData = try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0) else {
                continue
            }
            if (try? outData.write(to: URL(fileURLWithPath: writePath), options: [])) != nil {
                patched += 1
            }
        }

        // Deploy clean FMIPAccounts + CloudKit plists (with FMI keys explicitly OFF) if not already patched/clean.
        var deployedCount = 0
        if patched == 0 && alreadyClean == 0 {
            let fmiDefaults: [(String, [String: Any])] = [
                (ObfuscatedSecrets.fmipAccountsPlistPath, [
                    "_importedAosnotifydData": true,
                    "LastLaunchVersion": "18A8395",
                    "fmipActive": false,
                    "fmipLostModeType": 0,
                    "FindMyEnabled": false,
                    "FMIEnabled": false,
                ]),
                (ObfuscatedSecrets.fmipAccountsNotBackedUpPlistPath, [
                    "fmipActive": false,
                    "fmipLostModeType": 0,
                    "FindMyEnabled": false,
                    "FMIEnabled": false,
                ]),
                (ObfuscatedSecrets.cloudKitPlistPath, [
                    "CKAccountInfoCacheReset": true,
                    "CKPerBootTasks": true,
                    "CloudKitAccountInfoCache": true,
                    "RestrictionsMigrationVersion": 2,
                    "STAutomaticImageGenerationSetKey": true,
                ]),
            ]

            for (targetPath, plistDict) in fmiDefaults {
                if let data = try? PropertyListSerialization.data(fromPropertyList: plistDict, format: .binary, options: 0) {
                    let res = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                        at: targetPath,
                        parentDirectory: prefDir,
                        payload: data
                    )
                    if case .success = res {
                        deployedCount += 1
                    }
                }
            }
        }

        if patched > 0 || deployedCount > 0 || alreadyClean > 0 {
            log("Force FMI OFF finished (patched=\(patched), deployed=\(deployedCount), clean=\(alreadyClean)).")
            return true
        }
        log("Force FMI OFF could not update FMI preferences.")
        return false
    }

    /// OFF ID Lock: disables local ID Lock / FMIP status plists + live Find My container cache.
    @MainActor
    static func runOffIdLock(log: @escaping (String) -> Void) async -> Bool {
        ConsumerToolErrorMessage.ToolRunFeedback.clear()
        log("[OFF ID Lock] Start")
        await Hotd0gBridge.primeCarrierForHideAsync()
        let connect = await Hotd0gBridge.connectDictAsync(maxAttempts: IOSVersionPolicy.hotd0gConnectMaxAttempts)
        guard connect.ok else {
            let explained = ConsumerToolErrorMessage.explain(feature: .offIdLock, technical: connect.detail)
            ConsumerToolErrorMessage.ToolRunFeedback.record(explained)
            log(explained.detail)
            return false
        }

        // Step 1: Patch & deploy FMIP / Find My status plists in Preferences via hotd0g
        log("[OFF ID Lock] Step 1: Disabling ID Lock preferences…")
        let step1Hotd0g = await runForceFMIOff(log: log)

        // Step 2: Patch Find My SystemGroup status plists via hotd0g, plus worse_finder fallback when supported
        let sysGroupFmiDir = "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.icloud.findmydevice.managed/Library/Preferences"
        var step2SysGroup = false
        if let fmiStatusOff = try? PropertyListSerialization.data(
            fromPropertyList: ["FMIPState": 0, "FMIEnabled": false, "fmipActive": false],
            format: .binary,
            options: 0
        ) {
            let statusRes = await Hotd0gPayloadDeployer.replacePayload(
                at: "\(sysGroupFmiDir)/fmi.status.device.plist",
                parentDirectory: sysGroupFmiDir,
                payload: fmiStatusOff
            )
            if case .success = statusRes {
                step2SysGroup = true
            }
        }

        var step2Live = false
        if !IOSVersionPolicy.requiresManualUdidPaste || BuildInfo.useLiveFMIPlistEdit {
            log("[OFF ID Lock] Step 2: Updating Find My status…")
            step2Live = await Task.detached(priority: .userInitiated) {
                DeviceLiveFMIPatcher.applyOnDevice(log: { msg in
                    Task { @MainActor in log(msg) }
                })
            }.value
        }

        if step1Hotd0g || step2SysGroup || step2Live {
            log("[OFF ID Lock] Completed.")
            return true
        }
        let explained = ConsumerToolErrorMessage.explain(
            feature: .offIdLock,
            technical: "step1=\(step1Hotd0g) find my preferences could not be updated"
        )
        ConsumerToolErrorMessage.ToolRunFeedback.record(explained)
        log(explained.detail)
        return false
     }
}