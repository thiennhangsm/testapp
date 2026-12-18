import Foundation

/// Skip MDM payloads aligned with VTOOL MdmX Eliminator (`CloudConfigurationDetails` + empty `LockdownParameters`).
enum MDMSkipPayloadCatalog {
    private static let lockdownLeaf = "LockdownParameters.plist"

    static var lockdownParametersPath: String {
        (ExtraToolPaths.mdmConfigDir as NSString).appendingPathComponent(lockdownLeaf)
    }

    /// Same boolean/string fields as MdmX Form1 before `idevicebackup2 restore --settings`.
    static func eliminatorBypassCloudPayload() -> Data? {
        if case .success(let raw) = BundledPayloadLoader.data(resource: "CloudConfigurationDetails", ext: "plist") {
            return PayloadMenuDeployer.sanitizeConfigurationPlistPayload(
                data: raw,
                label: "CloudConfigurationDetails.plist",
                targetPath: ExtraToolPaths.mdmCloudConfig
            )
        }
        return MDMConfigurationProfilesPatch.cloudConfigurationDetailsPayload()
    }

    static func emptyLockdownParametersPayload() -> Data? {
        if case .success(let raw) = BundledPayloadLoader.data(resource: "LockdownParameters", ext: "plist") {
            return raw
        }
        return try? PropertyListSerialization.data(
            fromPropertyList: [String: Any](),
            format: .binary,
            options: 0
        )
    }

    @MainActor
    static func deployLocalEliminatorParity(log: @escaping (String) -> Void) async -> Bool {
        guard let cloud = eliminatorBypassCloudPayload() else {
            log(ConsumerHideLog.ExtraTools.mdmMissingPayload)
            return false
        }
        guard let lockdown = emptyLockdownParametersPayload() else {
            log(ConsumerHideLog.ExtraTools.mdmMissingPayload)
            return false
        }

        var okCloud = false
        let cloudResult = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: ExtraToolPaths.mdmCloudConfig,
            parentDirectory: ExtraToolPaths.mdmConfigDir,
            payload: cloud,
            log: { line in
                if line.isEmpty {
                    log(ConsumerHideLog.ExtraTools.mdmStepAccess)
                } else {
                    log(line)
                }
            }
        )
        if case .success = cloudResult { okCloud = true }

        var okLock = false
        let lockResult = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: lockdownParametersPath,
            parentDirectory: ExtraToolPaths.mdmConfigDir,
            payload: lockdown,
            log: { _ in }
        )
        if case .success = lockResult { okLock = true }

        FlowTrace.log("MDM local parity cloud=\(okCloud) lockdown=\(okLock)")
        return okCloud || okLock
    }

    @MainActor
    static func ensureLockdownParametersDeployed(log: @escaping (String) -> Void) async {
        guard let lockdown = emptyLockdownParametersPayload() else { return }
        let result = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: lockdownParametersPath,
            parentDirectory: ExtraToolPaths.mdmConfigDir,
            payload: lockdown,
            log: { _ in }
        )
        if case .success = result {
            FlowTrace.log("MDM Skip — LockdownParameters.plist applied (MdmX parity)")
        } else if case .failure(let err) = result {
            FlowTrace.log("MDM Skip — LockdownParameters failed: \(err.localizedDescription)")
        }
    }
}