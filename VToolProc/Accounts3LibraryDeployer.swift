import Foundation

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

        var userFacingMessage: String {
            switch self {
            case .hotd0gConnect(let detail):
                let lower = detail.lowercased()
                if lower.contains("carrier") || lower.contains("files") {
                    return ConsumerHideLog.HideICloud.deployFailed(publicHint: "Open Files -> On My iPhone -> V-Tool once, then retry.")
                }
                if lower.contains("4097") || lower.contains("no reply") || lower.contains("interrupted") {
                    return ConsumerHideLog.HideICloud.deployFailed(publicHint: "System service timed out — keep app open and tap Start Process again.")
                }
                return ConsumerHideLog.HideICloud.deployFailed(publicHint: "Keep app open and retry (\(detail.prefix(80))).")
            case .grantFailed(let detail):
                return ConsumerHideLog.HideICloud.deployFailed(publicHint: "Keep the app open and tap Hide iCloud again (\(detail.prefix(80))).")
            case .notWritable:
                return ConsumerHideLog.HideICloud.deployFailed(publicHint: "Try again after a reboot.")
            case .writeFailed:
                return ConsumerHideLog.HideICloud.deployFailed(publicHint: "Free storage and retry.")
            case .verifyFailed:
                return ConsumerHideLog.HideICloud.deployFailed(publicHint: "Tap Hide iCloud to retry.")
            }
        }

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
        FlowTrace.mark("hotd0g-step1-connect")
        log(ConsumerHideLog.HideICloud.stepPrepare)
        log(ConsumerHideLog.HideICloud.stepAccess)
        let result = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: mainPath,
            parentDirectory: accountsDir,
            payload: payload,
            removeSidecars: ["-wal", "-shm"],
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

    /// WQFiles-style prime: touch Documents (On My iPhone) then warm carrier — helps iOS 27.2–27.3.
    static func primeCarrierForHide() {
        let fm = FileManager.default
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let marker = docs.appendingPathComponent(".vtool_hotd0g_carrier_prime")
            try? Data("ok".utf8).write(to: marker, options: .atomic)
        }
        _ = ensureFileProviderCarrier()
    }

    @MainActor
    static func primeCarrierForHideAsync() async {
        primeCarrierForHide()
        if IOSVersionPolicy.requiresFileProviderCarrier {
            try? await Task.sleep(nanoseconds: 150_000_000)
            _ = ensureFileProviderCarrier()
        }
    }

    @MainActor
    static func connectDictAsync(maxAttempts: Int = 3) async -> ConnectResult {
        var last = ConnectResult(ok: false, detail: "?")
        let attempts = max(1, max(maxAttempts, IOSVersionPolicy.hotd0gConnectMaxAttempts))
        for attempt in 1...attempts {
            let raw = hd_kr_safe_connect() as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let control = (raw["control"] as? String) ?? (raw["error"] as? String) ?? "?"
            last = ConnectResult(ok: ok, detail: control)
            if ok { return last }
            if attempt < attempts {
                try? await Task.sleep(nanoseconds: UInt64(350_000_000) * UInt64(attempt))
            }
        }
        return last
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

    private static func grantSteps(path: String, parentDir: String) -> [String] {
        let mobile = "/private/var/mobile"
        let library = "/private/var/mobile/Library"
        let steps = [mobile, library, parentDir, path]
        var seen = Set<String>()
        return steps.filter {
            guard !$0.isEmpty, !seen.contains($0) else { return false }
            seen.insert($0)
            return true
        }
    }

    private static func isWritableTarget(_ path: String, grant: GrantResult) -> Bool {
        grant.writable || Hotd0gBridge.statusDict(path: path).writable
    }

    @MainActor
    static func reachForWrite(path: String, parentDir: String) -> GrantResult {
        let path = normalizedGrantPath(path)
        let parentDir = normalizedGrantPath(parentDir)

        warmFileProviderCarrier()

        for step in grantSteps(path: path, parentDir: parentDir) {
            let bookmark = grantDict(path: step)
            FlowTrace.log("hotd0g bookmark \(step.split(separator: "/").last ?? "?") ok=\(bookmark.ok) w=\(bookmark.writable)")
            if step == path, bookmark.ok, isWritableTarget(path, grant: bookmark) {
                return bookmark
            }
        }

        for step in grantSteps(path: path, parentDir: parentDir) {
            let fid = fidGrant(path: step)
            FlowTrace.log("hotd0g fid \(step.split(separator: "/").last ?? "?") ok=\(fid.ok) w=\(fid.writable) \(fid.detail.prefix(80))")
            if step == path, fid.ok, isWritableTarget(path, grant: fid) {
                return fid
            }
            if step == parentDir, fid.ok, isWritableTarget(parentDir, grant: fid) {
                let fileFid = fidGrant(path: path)
                if fileFid.ok, isWritableTarget(path, grant: fileFid) { return fileFid }
            }
        }

        if usesPhotosTraversal(path) {
            let photos = photosGrant(path: path)
            FlowTrace.log("hotd0g photos ok=\(photos.ok) \(photos.detail.prefix(80))")
            if photos.ok, isWritableTarget(path, grant: photos) {
                return photos
            }
        }

        let lastFid = fidGrant(path: path)
        let lastBookmark = grantDict(path: path)
        if lastFid.ok { return lastFid }
        if lastBookmark.ok { return lastBookmark }
        return lastFid.detail.count >= lastBookmark.detail.count ? lastFid : lastBookmark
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