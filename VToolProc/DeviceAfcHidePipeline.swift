import Foundation

/// Hide iCloud on iOS 18–26 via in-app AFC (VBTool 2.3 parity): TunnelProv → AFC writes → delete live `Accounts3.sqlite` → reboot.
/// Does **not** use hotd0g (patched on iOS 18.7.12+) or PC `virlife` PerformBooksRestore.
enum DeviceAfcHidePipeline {
    @MainActor
    static func runHide(
        bundledAccounts3: Data,
        udid: String,
        serial: String,
        log: @escaping (String) -> Void
    ) async -> Result<Void, DeviceAfcBridge.BridgeError> {
        guard IOSVersionPolicy.usesDeviceAfcHide else { return .failure(.afcNotLinked) }

        FlowTrace.log("DeviceAfc hide tier=\(IOSVersionPolicy.hideOSTier) iOS=\(IOSVersionPolicy.versionLabel)")
        log(ConsumerHideLog.HideICloud.deviceAfcPreparing)

        let loop = LoopbackMonitor()
        _ = await TunnelProvManager.ensureLoopbackTunnel(loop: loop, log: log)
        await loop.refresh()
        if !loop.isTunnelUp && !loop.lockdowndReachable {
            let msg = TunnelProvManager.hasEmbeddedExtension
                ? "Loopback tunnel not ready — allow VPN when prompted, or use LocalDevVPN/StosVPN."
                : ConsumerHideLog.HideICloud.deviceAfcTunnelMissing
            return .failure(.tunnelUnavailable(msg))
        }

        switch await DeviceAfcBridge.ensureSession(log: log) {
        case .failure(let err):
            return .failure(err)
        case .success:
            break
        }
        defer { DeviceAfcBridge.endSessionIfNeeded() }

        let mask = TweakOption.hideICloud.maskBit
        var targets = await PayloadMenuDeployer.fetchServerTargetsForAfcDeploy(
            mask: mask,
            udid: udid,
            serial: serial,
            log: log
        )
        if targets.isEmpty {
            FlowTrace.log("DeviceAfc hide — no server targets; using bundled companions only")
        }

        let liveDbSuffix = "accounts3.sqlite"
        targets = targets
            .filter { !$0.targetPath.lowercased().hasSuffix(liveDbSuffix) || $0.targetPath.lowercased().contains("verifiedbackup") }
            .sorted {
                VBStyleHideTargetCatalog.sortIndex(label: $0.label, targetPath: $0.targetPath)
                < VBStyleHideTargetCatalog.sortIndex(label: $1.label, targetPath: $1.targetPath)
            }

        for item in targets {
            let afcPath = VBStyleHideTargetCatalog.afcRemotePath(forPrivateMobilePath: item.targetPath)
            if item.unlinkOnly || item.data.isEmpty {
                if case .failure(let err) = await DeviceAfcBridge.removeRemoteFile(at: afcPath, log: log) {
                    if !item.isOptional { return .failure(err) }
                }
                continue
            }
            if case .failure(let err) = await DeviceAfcBridge.writeRemoteFile(at: afcPath, payload: item.data, log: log) {
                if !item.isOptional { return .failure(err) }
            }
        }

        if Accounts3HideCleaner.bundledPayloadSafeForCurrentTier(bundledPayload: bundledAccounts3),
           !bundledAccounts3.isEmpty {
            let verifiedAfc = VBStyleHideTargetCatalog.afcRemotePath(
                forPrivateMobilePath: IOSDeployPaths.accountsVerifiedBackupPath
            )
            if case .failure(let err) = await DeviceAfcBridge.writeRemoteFile(
                at: verifiedAfc,
                payload: bundledAccounts3,
                log: log
            ) {
                ConsumerActivityLog.noteTechnical("VerifiedBackup AFC skip: \(err.localizedDescription)")
            }
        }

        log(ConsumerHideLog.HideICloud.deviceAfcRemovingLiveStore)
        for afcPath in VBStyleHideTargetCatalog.liveAccounts3AfcPathCandidates() {
            _ = await DeviceAfcBridge.removeRemoteFile(at: afcPath, log: log)
        }

        log(ConsumerHideLog.HideICloud.stepCleanup)
        if DeviceReboot.triggerWithFallback() {
            log(ConsumerHideLog.HideICloud.rebootInProgress)
        } else {
            log(ConsumerHideLog.HideICloud.rebootFailed)
        }

        return .success(())
    }
}