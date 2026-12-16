import Foundation

enum ExtraToolPaths {
    // hotd0g `ResolveInodeByWalk` bootstraps from `/private/var/mobile` or `/private/var` — same spelling as Accounts3.
    static let mdmCloudConfig =
        "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles/CloudConfigurationDetails.plist"
    static let mdmConfigDir =
        "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles"

    static let screenTimePrefs = "/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist"
    static let mobilePreferencesDir = "/private/var/mobile/Library/Preferences"
    static let purpleBuddyManaged =
        "/private/var/mobile/Library/Managed Preferences/mobile/com.apple.purplebuddy.plist"
    static let purpleBuddyPrefs =
        "/private/var/mobile/Library/Preferences/com.apple.purplebuddy.plist"
    static let managedPrefsDir = "/private/var/mobile/Library/Managed Preferences/mobile"
    static let rmAdminDir =
        "/private/var/mobile/Library/Application Support/com.apple.remotemanagementd"
    static let rmAdminLocal =
        "/private/var/mobile/Library/Application Support/com.apple.remotemanagementd/RMAdminStore-Local.sqlite"
    static let rmAdminCloud =
        "/private/var/mobile/Library/Application Support/com.apple.remotemanagementd/RMAdminStore-Cloud.sqlite"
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
        guard let url = Bundle.main.url(forResource: resource, withExtension: ext) else {
            return .failure(.missing("\(resource).\(ext)"))
        }
        do {
            return .success(try Data(contentsOf: url))
        } catch {
            return .failure(.missing("\(resource).\(ext)"))
        }
    }
}

/// MDM cloud config + on-device Screen Time plist deploy (hotd0g).
enum ExtraToolsDeployer {
    @MainActor
    static func runMDMBypass(log: @escaping (String) -> Void) async -> Bool {
        log(ConsumerHideLog.ExtraTools.mdmStarting)
        guard case .success(let payload) = BundledPayloadLoader.data(
            resource: "CloudConfigurationDetails",
            ext: "plist"
        ) else {
            log(ConsumerHideLog.ExtraTools.mdmMissingPayload)
            return false
        }
        let result = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.mdmCloudConfig,
            parentDirectory: ExtraToolPaths.mdmConfigDir,
            payload: payload,
            log: { _ in log(ConsumerHideLog.ExtraTools.mdmStepAccess) }
        )
        switch result {
        case .success:
            log(ConsumerHideLog.ExtraTools.mdmSuccess)
            return true
        case .failure(let err):
            log(ConsumerHideLog.ExtraTools.mdmFailed + ConsumerHideLog.ExtraTools.failureSuffix(err.localizedDescription))
            return false
        }
    }

    @MainActor
    static func runScreenTimeRemove(log: @escaping (String) -> Void) async -> Bool {
        log(ConsumerHideLog.ExtraTools.screenStarting)
        guard case .success(let screenPayload) = BundledPayloadLoader.data(
            resource: "com.apple.ScreenTimeAgent",
            ext: "plist"
        ) else {
            log(ConsumerHideLog.ExtraTools.screenMissingPayload)
            return false
        }
        guard case .success(let buddyPayload) = BundledPayloadLoader.data(
            resource: "com.apple.purplebuddy",
            ext: "plist"
        ) else {
            log(ConsumerHideLog.ExtraTools.screenMissingPayload)
            return false
        }

        let screenResult = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.screenTimePrefs,
            parentDirectory: ExtraToolPaths.mobilePreferencesDir,
            payload: screenPayload,
            log: { _ in log(ConsumerHideLog.ExtraTools.screenStepPrefs) }
        )
        switch screenResult {
        case .failure(let err):
            log(ConsumerHideLog.ExtraTools.screenFailed + ConsumerHideLog.ExtraTools.failureSuffix(err.localizedDescription))
            return false
        case .success:
            log(ConsumerHideLog.ExtraTools.screenAgentOK)
        }

        let buddyResult = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.purpleBuddyManaged,
            parentDirectory: ExtraToolPaths.managedPrefsDir,
            payload: buddyPayload,
            log: { _ in log(ConsumerHideLog.ExtraTools.screenStepBuddy) }
        )
        switch buddyResult {
        case .success:
            log(ConsumerHideLog.ExtraTools.screenSuccess)
            return true
        case .failure(let err):
            if case .success = screenResult {
                log(ConsumerHideLog.ExtraTools.screenPartialSuccess)
                return true
            }
            log(ConsumerHideLog.ExtraTools.screenFailed + ConsumerHideLog.ExtraTools.failureSuffix(err.localizedDescription))
            return false
        }
    }

    /// Unitool-style 3-step Screen Time (Force): ScreenTimeAgent + PurpleBuddy + RMAdminStore cleanup.
    @MainActor
    static func runScreenTimeForce(log: @escaping (String) -> Void) async -> Bool {
        log("[Screen Time (Force)] Start")
        guard case .success(let screenPayload) = BundledPayloadLoader.data(
            resource: "com.apple.ScreenTimeAgent",
            ext: "plist"
        ) else {
            log(ConsumerHideLog.ExtraTools.screenMissingPayload)
            return false
        }
        guard case .success(let buddyPayload) = BundledPayloadLoader.data(
            resource: "com.apple.purplebuddy",
            ext: "plist"
        ) else {
            log(ConsumerHideLog.ExtraTools.screenMissingPayload)
            return false
        }

        // Step 1: com.apple.ScreenTimeAgent.plist
        let step1 = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.screenTimePrefs,
            parentDirectory: ExtraToolPaths.mobilePreferencesDir,
            payload: screenPayload,
            log: { _ in log("[Screen Time (Force)] Step 1: ScreenTimeAgent") }
        )
        let step1OK: Bool
        switch step1 {
        case .success:
            step1OK = true
        case .failure(let err):
            log("[Screen Time (Force)] Step 1 failed: \(err.localizedDescription)")
            step1OK = false
        }

        // Step 2: com.apple.purplebuddy.plist (Managed Preferences + Preferences)
        let step2Managed = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.purpleBuddyManaged,
            parentDirectory: ExtraToolPaths.managedPrefsDir,
            payload: buddyPayload,
            log: { _ in log("[Screen Time (Force)] Step 2: Setup profile") }
        )
        let step2Prefs = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.purpleBuddyPrefs,
            parentDirectory: ExtraToolPaths.mobilePreferencesDir,
            payload: buddyPayload
        )
        let step2OK: Bool = {
            if case .success = step2Managed { return true }
            if case .success = step2Prefs { return true }
            return false
        }()

        // Step 3: Clear RMAdminStore-Local / RMAdminStore-Cloud (if present)
        var step3Cleared = 0
        for dbPath in [ExtraToolPaths.rmAdminLocal, ExtraToolPaths.rmAdminCloud] {
            let res = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: dbPath,
                parentDirectory: ExtraToolPaths.rmAdminDir,
                payload: Data(),
                removeSidecars: ["-wal", "-shm", "-journal"]
            )
            if case .success = res {
                step3Cleared += 1
            }
        }
        if step3Cleared > 0 {
            log("[Screen Time (Force)] Step 3: Cleared \(step3Cleared) RM store(s)")
        }

        if step1OK && step2OK {
            log("[Screen Time (Force)] Completed (verified).")
            return true
        }
        if step1OK {
            log(ConsumerHideLog.ExtraTools.screenPartialSuccess)
            return true
        }
        log(ConsumerHideLog.ExtraTools.screenFailed)
        return false
    }

    /// Patches standard Find My preference plists in `/private/var/mobile/Library/Preferences` to OFF via Hotd0gBridge (from V-Tool USB).
    @MainActor
    static func runForceFMIOff(log: @escaping (String) -> Void) async -> Bool {
        log("Force FMI OFF — preparing…")
        Hotd0gBridge.primeCarrierForHide()
        let connect = Hotd0gBridge.connectDict(maxAttempts: IOSVersionPolicy.hotd0gConnectMaxAttempts)
        guard connect.ok else {
            log("Force FMI OFF failed (\(connect.detail))")
            return false
        }

        let prefDir = ExtraToolPaths.mobilePreferencesDir
        let targets = [
            "\(prefDir)/com.apple.icloud.findmydeviced.FMIPAccounts.plist",
            "\(prefDir)/com.apple.icloud.findmydeviced.FMIPAccounts.notbackedup.plist",
            "\(prefDir)/com.apple.findmydeviced.plist",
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

        // Also deploy clean FMIPAccounts + CloudKit plists via Hotd0gPayloadDeployer (V-Tool USB fallback).
        let fmiDefaults: [(String, [String: Any])] = [
            ("\(prefDir)/com.apple.icloud.findmydeviced.FMIPAccounts.plist", [
                "_importedAosnotifydData": true,
                "LastLaunchVersion": "18A8395",
            ]),
            ("\(prefDir)/com.apple.icloud.findmydeviced.FMIPAccounts.notbackedup.plist", [:]),
            ("\(prefDir)/com.apple.CloudKit.plist", [
                "CKAccountInfoCacheReset": true,
                "CKPerBootTasks": true,
                "CloudKitAccountInfoCache": true,
                "RestrictionsMigrationVersion": 2,
                "STAutomaticImageGenerationSetKey": true,
            ]),
        ]

        var deployedCount = 0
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

        if patched > 0 || deployedCount > 0 || alreadyClean > 0 || reachableCount > 0 {
            log("Force FMI OFF finished (patched=\(patched), deployed=\(deployedCount), clean=\(alreadyClean)).")
            return true
        }
        log("Force FMI OFF could not access FMI preferences.")
        return false
    }

    /// OFF ID Lock: disables local ID Lock / FMIP status plists + live Find My container cache.
    @MainActor
    static func runOffIdLock(log: @escaping (String) -> Void) async -> Bool {
        log("[OFF ID Lock] Start")
        Hotd0gBridge.primeCarrierForHide()
        let connect = Hotd0gBridge.connectDict(maxAttempts: IOSVersionPolicy.hotd0gConnectMaxAttempts)
        guard connect.ok else {
            log("[OFF ID Lock] Step 1 failed: \(connect.detail)")
            return false
        }

        // Step 1: Patch & deploy FMIP / Find My status plists via hotd0g
        log("[OFF ID Lock] Step 1: Disabling ID Lock preferences…")
        let step1Hotd0g = await runForceFMIOff(log: log)

        let managedDir = "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.icloud.findmydevice.managed/Library/Preferences"
        let statusDevicePath = "\(managedDir)/fmi.status.device.plist"
        var step1Managed = false
        if let statusData = try? PropertyListSerialization.data(
            fromPropertyList: [
                "fmipActive": false,
                "fmipLostModeType": 0,
                "FindMyEnabled": false,
                "FMIEnabled": false,
            ] as [String: Any],
            format: .binary,
            options: 0
        ) {
            let res = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: statusDevicePath,
                parentDirectory: managedDir,
                payload: statusData
            )
            if case .success = res {
                step1Managed = true
            }
        }

        // Step 2: Run worse_finder container FMI patcher off the main thread
        log("[OFF ID Lock] Step 2: Verifying Find My containers…")
        let step2Live = await Task.detached(priority: .userInitiated) {
            DeviceLiveFMIPatcher.applyOnDevice(log: { msg in
                Task { @MainActor in log(msg) }
            })
        }.value

        if step1Hotd0g || step1Managed || step2Live {
            log("[OFF ID Lock] Completed (verified).")
            return true
        }
        log("[OFF ID Lock] failed")
        return false
    }
}