import Foundation

/// On-device replace of `Accounts3.sqlite` via hotd0g `hd_fid_grant` (GPL-3.0 shim).
enum Accounts3LibraryDeployer {
    private static var accountsDir: String { IOSDeployPaths.accountsDatabaseDirectory }
    private static var mainPath: String { IOSDeployPaths.accountsDatabasePath }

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
    static func replaceAccountsDatabase(
        payload: Data,
        udid: String = "",
        serial: String = "",
        log: @escaping (String) -> Void
    ) async -> Result<Void, DeployError> {
        FlowTrace.mark("hotd0g-step1-connect")
        log(ConsumerHideLog.HideICloud.stepPrepare)
        log(ConsumerHideLog.HideICloud.stepAccess)
        let preferInPlaceOnly = !Accounts3HideCleaner.bundledPayloadSafeForCurrentTier(bundledPayload: payload)
        let result = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: mainPath,
            parentDirectory: accountsDir,
            payload: payload,
            removeSidecars: ["-wal", "-shm", "-journal"],
            tryCleanInPlace: { writePath in
                await Accounts3HideCleaner.cleanForHideWithTimeout(at: writePath, seconds: 22)
            },
            preferInPlaceOnly: preferInPlaceOnly,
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
    private static let hotd0gQueue = DispatchQueue(label: "com.vtool.hotd0g.serial", qos: .userInitiated)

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

    static func ensureFileProviderCarrierAsync() async -> CarrierResult {
        await withCheckedContinuation { cont in
            hotd0gQueue.async {
                cont.resume(returning: ensureFileProviderCarrier())
            }
        }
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

    static func refreshFileProviderCarrierAsync() async -> CarrierResult {
        await withCheckedContinuation { cont in
            hotd0gQueue.async {
                cont.resume(returning: refreshFileProviderCarrier())
            }
        }
    }

    /// WQFiles-style prime: touch Documents (On My iPhone) then warm carrier — helps iOS 18+ / 27.x.
    static func primeCarrierForHide() {
        let fm = FileManager.default
        if let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            let marker = docs.appendingPathComponent(".vtool_hotd0g_carrier_prime")
            try? Data("ok".utf8).write(to: marker, options: .atomic)
        }
        _ = ensureFileProviderCarrier()
    }

    static func primeCarrierForHideAsync(forceRefresh: Bool = false) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            hotd0gQueue.async {
                primeCarrierForHide()
                if forceRefresh {
                    _ = refreshFileProviderCarrier()
                }
                cont.resume()
            }
        }
    }

    static func connectDictAsync(maxAttempts: Int = 3) async -> ConnectResult {
        await withCheckedContinuation { cont in
            hotd0gQueue.async {
                cont.resume(returning: connectDict(maxAttempts: maxAttempts))
            }
        }
    }

    static func connectDict(maxAttempts: Int = 3) -> ConnectResult {
        var last = ConnectResult(ok: false, detail: "?")
        let attempts = max(1, max(maxAttempts, IOSVersionPolicy.hotd0gConnectMaxAttempts))
        for attempt in 1...attempts {
            let raw = hd_kr_safe_connect() as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let control = (raw["control"] as? String) ?? (raw["error"] as? String) ?? "?"
            last = ConnectResult(ok: ok, detail: control)
            if ok { return last }
            if attempt < attempts {
                Thread.sleep(forTimeInterval: 0.35 * Double(attempt))
            }
        }
        return last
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
        let norm = normalizedGrantPath(path)
        return norm.hasPrefix("/private/var/containers/")
            || norm.hasPrefix("/private/var/mobile/Media/")
            || norm.hasPrefix("/private/var/mobile/Library/")
    }

    private static func isWritableTarget(_ path: String, grant: GrantResult) -> Bool {
        grant.writable || Hotd0gBridge.statusDict(path: path).writable
    }

    /// Runs on `hotd0gQueue` (via `reachForWriteAsync`) so blocking XPC / inode walk never trips Watchdog `0x8BADF00D`.
    static func reachForWrite(path: String, parentDir: String) -> GrantResult {
        let path = normalizedGrantPath(path)
        let parentDir = normalizedGrantPath(parentDir)

        warmFileProviderCarrier()

        let steps = grantSteps(path: path, parentDir: parentDir)
        for step in steps {
            let bookmark = grantDict(path: step)
            FlowTrace.log("hotd0g bookmark \(step.split(separator: "/").last ?? "?") ok=\(bookmark.ok) w=\(bookmark.writable)")
            if step == path, bookmark.ok, isWritableTarget(path, grant: bookmark) {
                return bookmark
            }
        }

        for step in steps {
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
            FlowTrace.log("hotd0g photos ok=\(photos.ok) w=\(photos.writable) \(photos.detail.prefix(80))")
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

    struct WritablePathResolve {
        let ok: Bool
        let writePath: String
        let grant: GrantResult
    }

    static func resolveWritablePathWithTimeout(
        path: String,
        parentDir: String,
        seconds: TimeInterval
    ) async -> WritablePathResolve {
        await resolveWritablePathAsync(path: path, parentDir: parentDir)
    }

    static func resolveWritablePathAsync(path: String, parentDir: String) async -> WritablePathResolve {
        let normPath = normalizedGrantPath(path)
        let normParent = normalizedGrantPath(parentDir)
        let reach = await reachForWriteAsync(path: normPath, parentDir: normParent)
        let writePath = reach.resolved.isEmpty ? normPath : reach.resolved
        if reach.ok, isWritableTarget(normPath, grant: reach) {
            return WritablePathResolve(ok: true, writePath: writePath, grant: reach)
        }
        return WritablePathResolve(ok: reach.ok, writePath: writePath, grant: reach)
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

    static func reachForWriteAsync(path: String, parentDir: String) async -> GrantResult {
        await withCheckedContinuation { cont in
            hotd0gQueue.async {
                cont.resume(returning: reachForWrite(path: path, parentDir: parentDir))
            }
        }
    }

    static func grantDictAsync(path: String) async -> GrantResult {
        await withCheckedContinuation { cont in
            hotd0gQueue.async {
                cont.resume(returning: grantDict(path: path))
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
        let writable = ok && statusDict(path: resolved).writable
        return GrantResult(
            ok: ok,
            resolved: resolved,
            writable: writable,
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