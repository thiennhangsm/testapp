import Foundation

/// MDM Skip branding + enrollment strip (V-Tool APP `PayloadMenuDeployer` / `server/mdm.php`).
enum MDMConfigurationProfilesPatch {
    static let organizationDisplayName = "VTool Services"

    /// Cloud configuration plist written to `CloudConfigurationDetails.plist` on skip MDM.
    static func cloudConfigurationDetailsPayload() -> Data? {
        let dict: [String: Any] = [
            "AllowPairing": true,
            "CloudConfigurationUIComplete": true,
            "ConfigurationWasApplied": true,
            "IsMandatory": false,
            "IsMDMUnremovable": false,
            "IsSupervised": false,
            "OrganizationName": organizationDisplayName,
            "PostSetupProfileWasInstalled": false,
        ]
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    /// Clean unsupervised plist without OrganizationName so Settings clears supervision banner.
    static func cleanCloudConfigurationDetailsPayload() -> Data? {
        let dict: [String: Any] = [
            "AllowPairing": true,
            "CloudConfigurationUIComplete": false,
            "ConfigurationWasApplied": false,
            "IsMandatory": false,
            "IsMDMUnremovable": false,
            "IsSupervised": false,
            "PostSetupProfileWasInstalled": false,
        ]
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    private static var cloudConfigLeaf: String {
        (ExtraToolPaths.mdmCloudConfig as NSString).lastPathComponent
    }

    private static var siblingPlistNames: [String] {
        [
            "UserSettings.plist",
            "ProfileRestrictions.plist",
            "PublicStagingPayload.plist",
            cloudConfigLeaf,
        ]
    }

    /// Rewrites `ThaiHiddenPro` → `VTool Services` and strips remote-enrollment keys in ConfigurationProfiles.
    @MainActor
    static func patchConfigurationProfilesDirectory(log: @escaping (String) -> Void) async -> Int {
        let dir = ExtraToolPaths.mdmConfigDir
        var patched = 0
        for leaf in siblingPlistNames {
            let path = (dir as NSString).appendingPathComponent(leaf)
            let reach = await Hotd0gBridge.reachForWriteAsync(path: path, parentDir: dir)
            let readPath = reach.resolved.isEmpty ? path : reach.resolved
            guard reach.ok else {
                FlowTrace.log("MDM Skip — no access: \(path)")
                continue
            }
            if readPath != path {
                FlowTrace.log("MDM Skip — read \(readPath) (target \(path))")
            }
            guard let raw = try? Data(contentsOf: URL(fileURLWithPath: readPath)), !raw.isEmpty else {
                continue
            }
            let sanitized = PayloadMenuDeployer.sanitizeConfigurationPlistPayload(
                data: raw,
                label: leaf,
                targetPath: path
            )
            guard sanitized != raw else { continue }
            let parent = (readPath as NSString).deletingLastPathComponent
            let res = await Hotd0gPayloadDeployer.replacePayload(
                at: readPath,
                parentDirectory: parent,
                payload: sanitized
            )
            if case .success = res {
                patched += 1
                FlowTrace.log("MDM Skip — updated \(leaf) at \(readPath)")
            } else if case .failure(let err) = res {
                FlowTrace.log("MDM Skip — write failed \(leaf): \(err.localizedDescription)")
            }
        }
        return patched
    }

    /// Ensures Hotd0g XPC connection and FileProvider carrier are ready before granting MDM paths.
    @MainActor
    private static func ensureHotd0gReady(log: @escaping (String) -> Void) async -> Bool {
        let connect = await Hotd0gBridge.connectDictAsync(maxAttempts: IOSVersionPolicy.hotd0gConnectMaxAttempts)
        FlowTrace.log("mdm hotd0g connect ok=\(connect.ok) detail=\(connect.detail)")
        guard connect.ok else {
            log("Remove MDM — \(Hotd0gBridge.connectFailureHint(detail: connect.detail))")
            return false
        }
        await Task.yield()
        try? await Task.sleep(nanoseconds: IOSVersionPolicy.hotd0gConnectSettleNanoseconds)
        let carrier = Hotd0gBridge.ensureFileProviderCarrier()
        if IOSVersionPolicy.requiresFileProviderCarrier && !carrier.ok {
            log("Remove MDM — \(carrier.detail)")
            return false
        }
        return true
    }

    /// Resolves a writable path for `path` with retry and parent/grandparent directory grant fallback.
    @MainActor
    private static func resolveWritablePath(path: String, parentDir: String) async -> (ok: Bool, resolved: String) {
        let normPath = Hotd0gBridge.normalizedGrantPath(path)
        let normParent = Hotd0gBridge.normalizedGrantPath(parentDir)
        var reach = await Hotd0gBridge.reachForWriteAsync(path: normPath, parentDir: normParent)
        if !reach.ok {
            try? await Task.sleep(nanoseconds: 400_000_000)
            reach = await Hotd0gBridge.reachForWriteAsync(path: normPath, parentDir: normParent)
        }
        if reach.ok {
            return (true, reach.resolved.isEmpty ? normPath : reach.resolved)
        }
        let grandParent = (normParent as NSString).deletingLastPathComponent
        let dirReach = await Hotd0gBridge.reachForWriteAsync(path: normParent, parentDir: grandParent)
        if dirReach.ok {
            let resolvedDir = dirReach.resolved.isEmpty ? normParent : dirReach.resolved
            let leaf = (normPath as NSString).lastPathComponent
            return (true, (resolvedDir as NSString).appendingPathComponent(leaf))
        }
        return (false, normPath)
    }

    /// Removes MDM supervision and cloud configuration (`CloudConfigurationDetails.plist` + enrollment keys).
    @MainActor
    static func removeMDMConfiguration(log: @escaping (String) -> Void) async -> Bool {
        guard await ensureHotd0gReady(log: log) else { return false }

        let dir = ExtraToolPaths.mdmConfigDir
        let cloudPath = ExtraToolPaths.mdmCloudConfig
        let fm = FileManager.default
        var anySuccess = false

        let cloudAccess = await resolveWritablePath(path: cloudPath, parentDir: dir)
        let resolvedCloud = cloudAccess.resolved
        if cloudAccess.ok {
            if fm.fileExists(atPath: resolvedCloud) {
                if (try? fm.removeItem(atPath: resolvedCloud)) != nil {
                    log("Remove MDM — deleted cloud config.")
                    anySuccess = true
                } else if let cleanData = cleanCloudConfigurationDetailsPayload() {
                    let res = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                        at: cloudPath,
                        parentDirectory: dir,
                        payload: cleanData
                    )
                    if case .success = res {
                        log("Remove MDM — reset cloud config (unsupervised).")
                        anySuccess = true
                    } else if case .failure(let err) = res {
                        log("Remove MDM — reset failed: \(err.localizedDescription)")
                    }
                }
            } else {
                log("Remove MDM — cloud config already absent.")
                anySuccess = true
            }
        } else if let cleanData = cleanCloudConfigurationDetailsPayload() {
            let res = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: cloudPath,
                parentDirectory: dir,
                payload: cleanData
            )
            if case .success = res {
                log("Remove MDM — reset cloud config (unsupervised).")
                anySuccess = true
            } else {
                log("Remove MDM — no access to cloud config.")
            }
        } else {
            log("Remove MDM — no access to cloud config.")
        }

        let stripKeys: Set<String> = [
            "MDMEnrollmentURL",
            "ConfigurationURL",
            "ManagedConfiguration",
            "RemoteManagement",
            "AnchorCertificates",
            "EnrollmentURL",
            "IsSupervised",
            "OrganizationName",
        ]
        for leaf in ["UserSettings.plist", "EffectiveUserSettings.plist", "ProfileRestrictions.plist", "PublicStagingPayload.plist"] {
            let path = (dir as NSString).appendingPathComponent(leaf)
            let reach = await Hotd0gBridge.reachForWriteAsync(path: path, parentDir: dir)
            let readPath = reach.resolved.isEmpty ? path : reach.resolved
            guard reach.ok, fm.fileExists(atPath: readPath) else { continue }
            guard let raw = try? Data(contentsOf: URL(fileURLWithPath: readPath)), !raw.isEmpty else { continue }

            var format: PropertyListSerialization.PropertyListFormat = .binary
            guard let plist = try? PropertyListSerialization.propertyList(from: raw, options: [], format: &format),
                  let dict = plist as? [String: Any] else { continue }

            var cleaned = dict
            var changed = false
            for key in stripKeys where cleaned[key] != nil {
                cleaned.removeValue(forKey: key)
                changed = true
            }
            if changed, let outData = try? PropertyListSerialization.data(fromPropertyList: cleaned, format: format, options: 0) {
                let res = await Hotd0gPayloadDeployer.replacePayload(
                    at: readPath,
                    parentDirectory: (readPath as NSString).deletingLastPathComponent,
                    payload: outData
                )
                if case .success = res {
                    FlowTrace.log("Remove MDM — stripped MDM keys from \(leaf).")
                    anySuccess = true
                }
            }
        }

        return anySuccess
    }

    /// Deletes installed MDM profile files (`.stub` and MDM profile plists) in `ConfigurationProfiles`.
    @MainActor
    static func deleteInstalledMDMProfiles(log: @escaping (String) -> Void) async -> Bool {
        guard await ensureHotd0gReady(log: log) else { return false }

        let dir = ExtraToolPaths.mdmConfigDir
        let grandParent = (dir as NSString).deletingLastPathComponent
        let fm = FileManager.default
        var deletedCount = 0
        var hadAccess = false

        let knownProfileFiles = [
            cloudConfigLeaf,
            "PublicStagingPayload.plist",
            "ProfileRestrictions.plist",
            "Truth.plist",
            "MCSettings.plist",
        ]

        let dirReach = await Hotd0gBridge.reachForWriteAsync(path: dir, parentDir: grandParent)
        let resolvedDir = dirReach.resolved.isEmpty ? dir : dirReach.resolved
        if dirReach.ok {
            hadAccess = true
            if let entries = try? fm.contentsOfDirectory(atPath: resolvedDir) {
                for name in entries {
                    let lower = name.lowercased()
                    let isStub = lower.hasSuffix(".stub")
                    let isKnownMDM = knownProfileFiles.contains { $0.lowercased() == lower }
                    let isMDMPlist = lower.hasSuffix(".plist") && (lower.contains("mdm") || lower.contains("profile"))
                    guard isStub || isKnownMDM || isMDMPlist else { continue }

                    let fullPath = (resolvedDir as NSString).appendingPathComponent(name)
                    if (try? fm.removeItem(atPath: fullPath)) != nil {
                        deletedCount += 1
                        FlowTrace.log("Remove MDM Profiles — deleted \(name).")
                    } else if (try? Data().write(to: URL(fileURLWithPath: fullPath), options: [])) != nil {
                        deletedCount += 1
                        FlowTrace.log("Remove MDM Profiles — cleaned \(name).")
                    } else {
                        FlowTrace.log("Remove MDM Profiles — failed to delete \(name).")
                    }
                }
            }
        }

        for leaf in knownProfileFiles {
            let path = (dir as NSString).appendingPathComponent(leaf)
            let reach = await Hotd0gBridge.reachForWriteAsync(path: path, parentDir: dir)
            let target = reach.resolved.isEmpty ? path : reach.resolved
            guard reach.ok else { continue }
            hadAccess = true
            guard fm.fileExists(atPath: target) else { continue }
            if (try? fm.removeItem(atPath: target)) != nil {
                deletedCount += 1
                FlowTrace.log("Remove MDM Profiles — deleted \(leaf).")
            } else if (try? Data().write(to: URL(fileURLWithPath: target), options: [])) != nil {
                deletedCount += 1
                FlowTrace.log("Remove MDM Profiles — cleaned \(leaf).")
            }
        }

        if deletedCount > 0 {
            log("Remove MDM Profiles — removed \(deletedCount) profile(s).")
            return true
        }
        if hadAccess {
            log("Remove MDM Profiles — no installed MDM profiles found.")
            return true
        }
        log("Remove MDM Profiles — unable to access profile storage.")
        return false
    }
}