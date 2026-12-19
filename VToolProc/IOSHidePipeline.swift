import Foundation

/// On-iPhone Hide iCloud + extra tools: hotd0g prime, settle, and Accounts3 policy per `IOSVersionPolicy.hideOSTier`.
enum IOSHidePipeline {
    static var tier: IOSVersionPolicy.HideOSTier { IOSVersionPolicy.hideOSTier }

    /// Prepare hotd0g before consumer Accounts3 Hide.
    @MainActor
    static func prepareAccounts3Hide() async {
        FlowTrace.log("App hide tier=\(String(describing: tier)) iOS=\(IOSVersionPolicy.versionLabel)")
        switch tier {
        case .ios15to17:
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: false)
            try? await Task.sleep(nanoseconds: 120_000_000)
        case .ios18to25, .ios26:
            if IOSVersionPolicy.usesDeviceAfcHide {
                FlowTrace.log("prepare hide: device AFC tier — minimuxer + RSD/AFC")
                await prepareMinimuxerForDeviceAfcHide()
                return
            }
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: false)
            _ = await Hotd0gBridge.refreshFileProviderCarrierAsync()
            try? await Task.sleep(nanoseconds: tier == .ios26 ? 400_000_000 : 200_000_000)
            await primeAccountsLibraryGrantsForLegacyHide()
        case .ios27Plus:
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: true)
            try? await Task.sleep(nanoseconds: IOSVersionPolicy.hotd0gConnectSettleNanoseconds)
        }
    }

    /// Screen Time, MDM, Block OTA, and deploy retries — same tier rules, lighter than full Accounts3 prime.
    @MainActor
    static func prepareExtraToolHotd0g(forceRefresh: Bool = false) async {
        switch tier {
        case .ios15to17:
            _ = await Hotd0gBridge.ensureFileProviderCarrierAsync()
        case .ios18to25:
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: forceRefresh)
            if forceRefresh {
                _ = await Hotd0gBridge.refreshFileProviderCarrierAsync()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        case .ios26, .ios27Plus:
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: forceRefresh || tier == .ios27Plus)
        }
    }

    @MainActor
    static func prepareHotd0gDeployRetry() async {
        await prepareExtraToolHotd0g(forceRefresh: true)
        switch tier {
        case .ios15to17, .ios18to25, .ios26:
            await primeAccountsLibraryGrantsForLegacyHide()
        case .ios27Plus:
            break
        }
    }

    /// Warm bookmark grants on `Library` / `Accounts` before Accounts3 replace (iOS 18–26 path).
    @MainActor
    private static func prepareMinimuxerForDeviceAfcHide() async {
        MinimuxerBridge.runtimeWarmup()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let pairingPath = docs.appendingPathComponent("pairingfile.mobiledevicepairing").path
        let logDir = docs.path
        let lockdownHost = LockdownHost.resolve(preferredVpnAddress: nil) { _ in false }
        _ = MinimuxerBridge.setLockdownHost(lockdownHost)
        let (code, err) = await RestoreSessionPipeline.startMinimuxerCore(
            pairingPath: pairingPath,
            logDir: logDir,
            timeoutSeconds: 120
        )
        FlowTrace.log("hide AFC minimuxer_start code=\(code) err=\(err ?? "")")
    }

    @MainActor
    private static func primeAccountsLibraryGrantsForLegacyHide() async {
        let connect = await Hotd0gBridge.connectDictAsync(maxAttempts: IOSVersionPolicy.hotd0gConnectMaxAttempts)
        guard connect.ok else {
            FlowTrace.log("legacy hide prime skipped — connect failed \(connect.detail)")
            return
        }
        for warmPath in IOSDeployPaths.accountsGrantWarmPaths {
            let g = await Hotd0gBridge.grantDictAsync(path: warmPath)
            FlowTrace.log("legacy hide warm tier=\(tier) \(warmPath) ok=\(g.ok) w=\(g.writable)")
        }
        try? await Task.sleep(nanoseconds: 180_000_000)
    }

    static func accounts3PreferInPlaceOnly(devicePath: String, bundledPayload: Data) -> Bool {
        let exists = FileManager.default.fileExists(atPath: devicePath)
        guard exists else { return false }
        switch tier {
        case .ios15to17, .ios18to25:
            return true
        case .ios26, .ios27Plus:
            return !Accounts3HideCleaner.bundledMatchesOnDeviceSchema(
                devicePath: devicePath,
                bundledPayload: bundledPayload
            )
        }
    }
}