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

    private static let siblingPlistNames = [
        "UserSettings.plist",
        "ProfileRestrictions.plist",
        "PublicStagingPayload.plist",
        "CloudConfigurationDetails.plist",
    ]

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
                log("MDM Skip — no access: \(path)")
                continue
            }
            if readPath != path {
                log("MDM Skip — read \(readPath) (target \(path))")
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
                log("MDM Skip — updated \(leaf) at \(readPath) (VTool Services).")
            } else if case .failure(let err) = res {
                log("MDM Skip — write failed \(leaf): \(err.localizedDescription)")
            }
        }
        return patched
    }
}