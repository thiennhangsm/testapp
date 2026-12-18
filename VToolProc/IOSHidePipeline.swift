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
            Hotd0gBridge.primeCarrierForHide()
            try? await Task.sleep(nanoseconds: 120_000_000)
        case .ios18to25:
            Hotd0gBridge.primeCarrierForHide()
            try? await Task.sleep(nanoseconds: 280_000_000)
            _ = Hotd0gBridge.ensureFileProviderCarrier()
            try? await Task.sleep(nanoseconds: 220_000_000)
            _ = Hotd0gBridge.refreshFileProviderCarrier()
            try? await Task.sleep(nanoseconds: 200_000_000)
        case .ios26:
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: false)
            try? await Task.sleep(nanoseconds: 400_000_000)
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
            Hotd0gBridge.warmFileProviderCarrier()
        case .ios18to25:
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: forceRefresh)
            if forceRefresh {
                _ = Hotd0gBridge.refreshFileProviderCarrier()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        case .ios26, .ios27Plus:
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: forceRefresh || tier == .ios27Plus)
        }
    }

    @MainActor
    static func prepareHotd0gDeployRetry() async {
        await prepareExtraToolHotd0g(forceRefresh: true)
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