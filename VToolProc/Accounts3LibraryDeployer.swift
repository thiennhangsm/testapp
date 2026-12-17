import Foundation
import FileProvider

/// On-device replace of `Accounts3.sqlite` via hotd0g `hd_fid_grant` (GPL-3.0 shim).
enum Accounts3LibraryDeployer {
    private static let accountsDir = Accounts3PayloadClient.targetDirPath
    private static let mainPath = "\(accountsDir)/\(Accounts3PayloadClient.leafName)"

    enum DeployError: LocalizedError {
        case hotd0gConnect(String)
        case grantFailed(String)
        case notWritable(String)
        case writeFailed(String)
        case verifyFailed(String)

        var errorDescription: String? { userFacingMessage }

        private var explained: ConsumerToolErrorMessage.Explained {
            switch self {
            case .hotd0gConnect(let detail):
                return ConsumerToolErrorMessage.explain(feature: .hideICloud, technical: detail)
            case .grantFailed(let detail):
                return ConsumerToolErrorMessage.explain(feature: .hideICloud, technical: detail)
            case .notWritable(let path):
                return ConsumerToolErrorMessage.explain(feature: .hideICloud, technical: "not writable: \(path)")
            case .writeFailed(let detail):
                return ConsumerToolErrorMessage.explain(feature: .hideICloud, technical: detail)
            case .verifyFailed(let detail):
                return ConsumerToolErrorMessage.explain(feature: .hideICloud, technical: detail)
            }
        }

        var userFacingMessage: String { explained.detail }

        var shortBanner: String { explained.banner }

        init?(_ inner: Hotd0gPayloadDeployer.DeployError) {
            switch inner {
            case .hotd0gConnect(let s): self = .hotd0gConnect(s)
            case .grantFailed(let s): self = .grantFailed(s)
            case .notWritable(let p): self = .notWritable(p)
            case .writeFailed(let s): self = .writeFailed(s)
            case .verifyFailed(let s): self = .verifyFailed(s)
            }
        }
    }

    @MainActor
    static func replaceAccountsDatabase(payload: Data, log: @escaping (String) -> Void) async -> Result<Void, DeployError> {
        switch IOSVersionPolicy.hideICloudTrack {
        case .legacyCodechuan15To26:
            FlowTrace.mark("hide-track-codechuan-15-26")
            return await CodechuanLegacyHideDeployer.deploy(fallbackAccounts3: payload, log: log)
        case .modern27To27_3, .unsupported:
            FlowTrace.mark("hide-track-modern-27")
            return await replaceModern27AccountsDatabase(payload: payload, log: log)
        }
    }

    @MainActor
    private static func replaceModern27AccountsDatabase(payload: Data, log: @escaping (String) -> Void) async -> Result<Void, DeployError> {
        FlowTrace.mark("hotd0g-step1-connect")
        log(ConsumerHideLog.HideICloud.stepPrepare)
        log(ConsumerHideLog.HideICloud.stepAccess)
        let result = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: mainPath,
            parentDirectory: accountsDir,
            payload: payload,
            removeSidecars: ["-wal", "-shm", "-journal"],
            tryCleanInPlace: { writePath in
                PayloadMenuDeployer.cleanAccounts3DatabaseInPlace(at: writePath)
            },
            log: { _ in log(ConsumerHideLog.HideICloud.stepConfirm) }
        )
        switch result {
        case .success:
            log(ConsumerHideLog.HideICloud.stepFinalize)
            log(ConsumerHideLog.HideICloud.stepCleanup)
            return .success(())
        case .failure(let err):
            FlowTrace.log("deploy-fail \(err.localizedDescription)")
            FlowTrace.recordException(err.localizedDescription)
            if let mapped = DeployError(err) { return .failure(mapped) }
            return .failure(.verifyFailed(err.localizedDescription))
        }
    }
}

/// Isolated Hide iCloud pipeline for iOS 15–26 (based on CODECHUAN paths & reset payloads).
private enum CodechuanLegacyHideDeployer {
    private static let prefsDir = "/private/var/mobile/Library/Preferences"
    private static let cloudKitPlistPath = "\(prefsDir)/com.apple.CloudKit.plist"
    private static let accountsdPlistPath = "\(prefsDir)/com.apple.accountsd.plist"
    private static let accountsDir = "/private/var/mobile/Library/Accounts"
    private static let verifiedBackupDir = "\(accountsDir)/VerifiedBackup"
    private static let verifiedBackupDBPath = "\(verifiedBackupDir)/Accounts3.sqlite"
    private static let mainDBPath = "\(accountsDir)/Accounts3.sqlite"

    private static func cloudKitResetPayload() -> Data? {
        let dict: [String: Any] = [
            "CKAccountInfoCacheReset": true,
            "RestrictionsMigrationVersion": 2,
            "STAutomaticImageGenerationSetKey": true,
            "CloudKitAccountInfoCacheReset": true
        ]
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    private static func accountsdResetPayload() -> Data? {
        let authPlugins: [String: String] = [
            "Kerberos": "KerberosAuthenticationPlugin.bundle",
            "com.apple.account.AppleAccount": "AppleIDAuthentication.bundle",
            "com.apple.account.AppleID": "AppleIDAuthentication.bundle",
            "com.apple.account.AppleIDAuthentication": "AppleIDSSOAuthenticationPlugin.bundle",
            "com.apple.account.CalDAV": "DAAccountAuthenticator.bundle",
            "com.apple.account.CardDAV": "DAAccountAuthenticator.bundle",
            "com.apple.account.CloudKit": "CloudKitAuthenticationPlugin.bundle",
            "com.apple.account.DeviceLocator": "AppleIDAuthentication.bundle",
            "com.apple.account.Exchange": "ESAccountAuthenticator.bundle",
            "com.apple.account.FaceTime": "AAIDSAuthenticationPlugin.bundle",
            "com.apple.account.FindMyFriends": "AppleIDAuthentication.bundle",
            "com.apple.account.GameCenter": "AAGKAuthenticationPlugin.bundle",
            "com.apple.account.Google": "GoogleAuthenticationPlugin.bundle",
            "com.apple.account.Hotmail": "ESAccountAuthenticator.bundle",
            "com.apple.account.IMAP": "MessageAccountAuthenticationPlugin.bundle",
            "com.apple.account.IMAPNotes": "DAAccountAuthenticator.bundle",
            "com.apple.account.IdentityServices": "AAIDSAuthenticationPlugin.bundle",
            "com.apple.account.LDAP": "DAAccountAuthenticator.bundle",
            "com.apple.account.Madrid": "AAIDSAuthenticationPlugin.bundle",
            "com.apple.account.POP": "MessageAccountAuthenticationPlugin.bundle",
            "com.apple.account.RemoteManagement": "RemoteManagementAccountAuthentication.bundle",
            "com.apple.account.SMTP": "MessageAccountAuthenticationPlugin.bundle",
            "com.apple.account.SubscribedCalendar": "DAAccountAuthenticator.bundle",
            "com.apple.account.Yahoo": "YahooAuthenticationPlugin.bundle",
            "com.apple.account.aol": "YahooAuthenticationPlugin.bundle",
            "com.apple.account.iTunesStore": "AMSAccountAuthenticationPlugin.bundle",
            "com.apple.account.iTunesStore.sandbox": "AMSAccountAuthenticationPlugin.bundle"
        ]
        let dict: [String: Any] = [
            "AuthenticationPluginCache": authPlugins,
            "LastMigrationSystemVersion": "18A8395",
            "LastSystemVersion": "18A8395"
        ]
        return try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    @MainActor
    static func deploy(
        fallbackAccounts3: Data,
        log: @escaping (String) -> Void
    ) async -> Result<Void, Accounts3LibraryDeployer.DeployError> {
        log(ConsumerHideLog.HideICloud.stepPrepare)
        log(ConsumerHideLog.HideICloud.stepAccess)

        if let ckData = cloudKitResetPayload() {
            _ = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: cloudKitPlistPath,
                parentDirectory: prefsDir,
                payload: ckData,
                log: { _ in }
            )
        }
        if let asdData = accountsdResetPayload() {
            _ = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
                at: accountsdPlistPath,
                parentDirectory: prefsDir,
                payload: asdData,
                log: { _ in }
            )
        }

        // Clean VerifiedBackup/Accounts3.sqlite so accountsd cannot restore old Apple ID after reboot.
        _ = await Hotd0gPayloadDeployer.replacePayload(
            at: verifiedBackupDBPath,
            parentDirectory: verifiedBackupDir,
            payload: fallbackAccounts3,
            removeSidecars: ["-wal", "-shm", "-journal"],
            tryCleanInPlace: { writePath in
                PayloadMenuDeployer.cleanAccounts3DatabaseInPlace(at: writePath)
            },
            log: { _ in }
        )

        let mainResult = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: mainDBPath,
            parentDirectory: accountsDir,
            payload: fallbackAccounts3,
            removeSidecars: ["-wal", "-shm", "-journal"],
            tryCleanInPlace: { writePath in
                PayloadMenuDeployer.cleanAccounts3DatabaseInPlace(at: writePath)
            },
            log: { _ in log(ConsumerHideLog.HideICloud.stepConfirm) }
        )

        switch mainResult {
        case .success:
            log(ConsumerHideLog.HideICloud.stepFinalize)
            log(ConsumerHideLog.HideICloud.stepCleanup)
            return .success(())
        case .failure(let err):
            FlowTrace.log("codechuan-deploy-fail \(err.localizedDescription)")
            FlowTrace.recordException(err.localizedDescription)
            if let mapped = Accounts3LibraryDeployer.DeployError(err) { return .failure(mapped) }
            return .failure(.verifyFailed(err.localizedDescription))
        }
    }
}

extension Hotd0gBridge {
    /// Maps siriactionsd XPC drops (4097) to reinstall/signing guidance (WQFiles / hotd0g).
    static func connectFailureHint(detail: String) -> String {
        let lower = detail.lowercased()
        if lower.contains("4097") || lower.contains("interrupted") || lower.contains("no reply") {
            return """
            System shortcut service blocked Hide (any iPhone — common on iOS 27.3 or mismatched signing). Reinstall with TrollStore/ESign so \
            application-identifier matches bundle ID pro.vbtool.ios.selfhost, reboot once, retry. (\(detail))
            """
        }
        return detail
    }
}

enum Hotd0gBridge {
    private static let xpcQueue = DispatchQueue(label: "com.vtool.hotd0g.xpc", qos: .userInitiated)

    struct ConnectResult {
        let ok: Bool
        let detail: String
    }

    struct GrantResult {
        let ok: Bool
        let resolved: String
        let writable: Bool
        let tokenClass: String
        let detail: String
        let method: String
    }

    struct StatusResult {
        let writable: Bool
        let exists: Bool
    }

    struct CarrierResult {
        let ok: Bool
        let detail: String
    }

    static func ensureFileProviderCarrier() -> CarrierResult {
        let raw = hd_kr_ensure_fp_carrier() as? [String: Any] ?? [:]
        let ok = (raw["ok"] as? Bool) ?? false
        let err = (raw["error"] as? String) ?? ""
        let blob = (raw["blob"] as? String) ?? ""
        let source = (raw["source"] as? String) ?? ""
        FlowTrace.log("hotd0g carrier ok=\(ok) source=\(source) blob=\(blob.prefix(12)) \(err.prefix(160))")
        return CarrierResult(ok: ok, detail: err.isEmpty ? "carrier unavailable" : err)
    }

    static func warmFileProviderCarrier() {
        _ = ensureFileProviderCarrier()
    }

    static func refreshFileProviderCarrier() -> CarrierResult {
        let raw = hd_kr_refresh_fp_carrier() as? [String: Any] ?? [:]
        let ok = (raw["ok"] as? Bool) ?? false
        let err = (raw["error"] as? String) ?? ""
        let blob = (raw["blob"] as? String) ?? ""
        let source = (raw["source"] as? String) ?? ""
        FlowTrace.log("hotd0g carrier refresh ok=\(ok) source=\(source) blob=\(blob.prefix(12)) \(err.prefix(160))")
        return CarrierResult(ok: ok, detail: err.isEmpty ? "carrier unavailable" : err)
    }

    /// Auto-primes `com.apple.FileProvider.LocalStorage` from inside the app (NSFileCoordinator + FileProvider wake)
    /// so users do not need to manually open Files → Browse → On My iPhone → V-Tool after reboot.
    static func primeCarrierForHide() {
        let fm = FileManager.default
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let marker = docs.appendingPathComponent(".vtool_hotd0g_carrier_prime")
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordErr: NSError?
            coordinator.coordinate(writingItemAt: marker, options: .forReplacing, error: &coordErr) { url in
                try? Data("ok".utf8).write(to: url, options: .atomic)
            }
            coordinator.coordinate(readingItemAt: docs, options: .withoutChanges, error: &coordErr) { url in
                _ = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [])
            }
            if !fm.fileExists(atPath: marker.path) {
                try? Data("ok".utf8).write(to: marker, options: .atomic)
            }
        }
        NSFileProviderManager.getDomainsWithCompletionHandler { _, _ in }
        _ = ensureFileProviderCarrier()
    }

    static func primeCarrierForHideAsync(forceRefresh: Bool = false) async {
        await Task.detached(priority: .utility) {
            primeCarrierForHide()
            if IOSVersionPolicy.requiresFileProviderCarrier {
                let maxAttempts = forceRefresh ? 3 : 2
                for attempt in 1...maxAttempts {
                    try? await Task.sleep(nanoseconds: attempt == 1 ? 150_000_000 : 350_000_000)
                    let res = (forceRefresh && attempt == 1)
                        ? refreshFileProviderCarrier()
                        : ensureFileProviderCarrier()
                    if res.ok {
                        return
                    }
                    primeCarrierForHide()
                }
            }
        }.value
    }

    @MainActor
    static func connectDictAsync(maxAttempts: Int = 3) async -> ConnectResult {
        await withCheckedContinuation { cont in
            xpcQueue.async {
                var last = ConnectResult(ok: false, detail: "?")
                let attempts = max(1, max(maxAttempts, IOSVersionPolicy.hotd0gConnectMaxAttempts))
                for attempt in 1...attempts {
                    let raw = hd_kr_safe_connect() as? [String: Any] ?? [:]
                    let ok = (raw["ok"] as? Bool) ?? false
                    let control = (raw["control"] as? String) ?? (raw["error"] as? String) ?? "?"
                    last = ConnectResult(ok: ok, detail: control)
                    if ok {
                        cont.resume(returning: last)
                        return
                    }
                    if attempt < attempts {
                        Thread.sleep(forTimeInterval: 0.35 * Double(attempt))
                    }
                }
                cont.resume(returning: last)
            }
        }
    }

    static func connectDict(maxAttempts: Int = 3) -> ConnectResult {
        let raw = hd_kr_safe_connect() as? [String: Any] ?? [:]
        let ok = (raw["ok"] as? Bool) ?? false
        let control = (raw["control"] as? String) ?? (raw["error"] as? String) ?? "?"
        return ConnectResult(ok: ok, detail: control)
    }

    /// Match hotd0g inode-walk bootstrap (`/private/var/...`).
    static func normalizedGrantPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if trimmed.hasPrefix("/private/") { return trimmed }
        if trimmed.hasPrefix("/var/") { return "/private" + trimmed }
        return trimmed
    }

    private static func usesPhotosTraversal(_ path: String) -> Bool {
        path.hasPrefix("/private/var/containers/")
            || path.hasPrefix("/private/var/mobile/Media/")
            || path.hasPrefix("/private/var/mobile/Library/")
    }

    private static func isWritableTarget(_ path: String, grant: GrantResult) -> Bool {
        grant.writable || Hotd0gBridge.statusDict(path: path).writable
    }

    /// Prefer bookmark + Photos traversal before fid= inode scans (avoids siriactionsd extension exhaustion on iOS 27.3).
    static func reachForWrite(path: String, parentDir: String) -> GrantResult {
        let path = normalizedGrantPath(path)
        let parentDir = normalizedGrantPath(parentDir)

        warmFileProviderCarrier()

        let bookmark = grantDict(path: path)
        FlowTrace.log("hotd0g bookmark target ok=\(bookmark.ok) w=\(bookmark.writable)")
        if bookmark.ok, isWritableTarget(path, grant: bookmark) { return bookmark }

        let parentGrant = grantDict(path: parentDir)
        FlowTrace.log("hotd0g bookmark parent ok=\(parentGrant.ok) w=\(parentGrant.writable)")
        if parentGrant.ok {
            let retryBookmark = grantDict(path: path)
            if retryBookmark.ok, isWritableTarget(path, grant: retryBookmark) { return retryBookmark }
        }

        if usesPhotosTraversal(path) {
            let photos = photosGrant(path: path)
            FlowTrace.log("hotd0g photos ok=\(photos.ok) \(photos.detail.prefix(80))")
            if photos.ok, isWritableTarget(path, grant: photos) { return photos }
        }

        let fidTarget = fidGrant(path: path)
        FlowTrace.log("hotd0g fid target ok=\(fidTarget.ok) w=\(fidTarget.writable) \(fidTarget.detail.prefix(80))")
        if fidTarget.ok, isWritableTarget(path, grant: fidTarget) { return fidTarget }

        let fidParent = fidGrant(path: parentDir)
        FlowTrace.log("hotd0g fid parent ok=\(fidParent.ok) \(fidParent.detail.prefix(80))")
        if fidParent.ok {
            let fileFid = fidGrant(path: path)
            if fileFid.ok, isWritableTarget(path, grant: fileFid) { return fileFid }
        }

        if fidTarget.ok { return fidTarget }
        if bookmark.ok { return bookmark }
        return fidParent.ok ? fidParent : (fidTarget.detail.count >= bookmark.detail.count ? fidTarget : bookmark)
    }

    @MainActor
    static func reachForWriteAsync(path: String, parentDir: String) async -> GrantResult {
        await withCheckedContinuation { cont in
            xpcQueue.async {
                cont.resume(returning: reachForWrite(path: path, parentDir: parentDir))
            }
        }
    }

    static func grantDict(path: String) -> GrantResult {
        let raw = hd_kr_safe_grant(path) as? [String: Any] ?? [:]
        let after = raw["after"] as? [String: Any]
        let writable = (after?["writable"] as? Bool) ?? false
        return GrantResult(
            ok: (raw["ok"] as? Bool) ?? false,
            resolved: (raw["resolvedPath"] as? String) ?? path,
            writable: writable,
            tokenClass: (raw["tokenClass"] as? String) ?? "none",
            detail: (raw["error"] as? String) ?? (raw["stage"] as? String) ?? "?",
            method: "bookmark"
        )
    }

    static func fidGrant(path: String) -> GrantResult {
        let raw = hd_kr_safe_fid_grant(path) as? [String: Any] ?? [:]
        return GrantResult(
            ok: (raw["ok"] as? Bool) ?? false,
            resolved: (raw["resolved"] as? String) ?? "",
            writable: (raw["writable"] as? Bool) ?? false,
            tokenClass: (raw["tokenClass"] as? String) ?? "none",
            detail: (raw["detail"] as? String) ?? (raw["stage"] as? String) ?? "?",
            method: "fid="
        )
    }

    static func photosGrant(path: String) -> GrantResult {
        let raw = hd_kr_safe_photos_grant(path) as? [String: Any] ?? [:]
        let ok = (raw["ok"] as? Bool) ?? false
        let resolved = (raw["standardizedResolvedPath"] as? String)
            ?? (raw["expectedPath"] as? String)
            ?? path
        return GrantResult(
            ok: ok,
            resolved: resolved,
            writable: ok,
            tokenClass: (raw["tokenClass"] as? String) ?? "none",
            detail: (raw["error"] as? String) ?? (raw["stage"] as? String) ?? "?",
            method: "photos"
        )
    }

    static func statusDict(path: String) -> StatusResult {
        let raw = hd_status(path) as? [String: Any] ?? [:]
        return StatusResult(
            writable: (raw["writable"] as? Bool) ?? false,
            exists: (raw["exists"] as? Bool) ?? false
        )
    }
}