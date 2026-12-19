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
        FlowTrace.mark("hide-accounts3-enter tier=\(IOSVersionPolicy.hideOSTier)")
        log(ConsumerHideLog.HideICloud.stepPrepare)

        if IOSVersionPolicy.usesDeviceAfcHide {
            switch await DeviceAfcHidePipeline.runHide(
                bundledAccounts3: payload,
                udid: udid,
                serial: serial,
                log: log
            ) {
            case .success:
                log(ConsumerHideLog.HideICloud.success)
                return .success(())
            case .failure(let err):
                FlowTrace.recordException(err.localizedDescription ?? "device AFC hide failed")
                return .failure(.verifyFailed(err.localizedDescription ?? ConsumerHideLog.HideICloud.deviceAfcEngineMissing))
            }
        }

        FlowTrace.mark("hotd0g-step1-connect")
        let legacyTier = Accounts3HideLegacyPipeline.usesLegacyHotd0gDeletePath
        let bundleSafe = Accounts3HideCleaner.bundledPayloadSafeForCurrentTier(bundledPayload: payload)
        let preferInPlaceOnly = legacyTier || IOSHidePipeline.accounts3PreferInPlaceOnly(
            devicePath: mainPath,
            bundledPayload: payload
        )

        if legacyTier {
            log(ConsumerHideLog.HideICloud.stepConfirm)
            if await Accounts3HideLegacyPipeline.runPrimary(
                bundledPayload: payload,
                udid: udid,
                serial: serial,
                log: log,
                hideAlreadyPrimed: true
            ) {
                Accounts3HideLegacyPipeline.scheduleCompanionProfilesIfNeeded(
                    udid: udid,
                    serial: serial
                )
                return .success(())
            }
            if !bundleSafe {
                return .failure(.verifyFailed(
                    "Could not clear iCloud account data on this iOS version. Keep the app open and retry once after reboot."
                ))
            }
            ConsumerActivityLog.noteTechnical("Hide — legacy in-place failed; one more hotd0g pass.")
        }

        log(ConsumerHideLog.HideICloud.stepAccess)
        var confirmedAccess = false
        let result = await Hotd0gPayloadDeployer.replacePayloadWithRetry(
            at: mainPath,
            parentDirectory: accountsDir,
            payload: payload,
            removeSidecars: ["-wal", "-shm", "-journal"],
            tryCleanInPlace: { writePath in
                await Accounts3HideCleaner.cleanForHideWithTimeout(at: writePath, seconds: 22)
            },
            preferInPlaceOnly: preferInPlaceOnly,
            log: { line in
                if line.isEmpty, !confirmedAccess {
                    confirmedAccess = true
                    log(ConsumerHideLog.HideICloud.stepConfirm)
                } else if line.contains("Retrying") {
                    log(ConsumerHideLog.HideICloud.stepAccess)
                } else if !line.isEmpty {
                    log(line)
                }
            }
        )
        switch result {
        case .success:
            if await Accounts3HideLegacyPipeline.verifyHideApplied() {
                Accounts3HideLegacyPipeline.scheduleCompanionProfilesIfNeeded(
                    udid: udid,
                    serial: serial
                )
                log(ConsumerHideLog.HideICloud.stepFinalize)
                log(ConsumerHideLog.HideICloud.stepCleanup)
                return .success(())
            }
            return .failure(.verifyFailed(
                "Account data still present after hide — reboot and retry once."
            ))
        case .failure(let err):
            FlowTrace.log("deploy-fail \(err.localizedDescription)")
            FlowTrace.recordException(err.localizedDescription)
            if legacyTier {
                if await Accounts3HideLegacyPipeline.runFallback(
                    bundledPayload: payload,
                    udid: udid,
                    serial: serial,
                    log: log,
                    hideAlreadyPrimed: true
                ) {
                    Accounts3HideLegacyPipeline.scheduleCompanionProfilesIfNeeded(
                        udid: udid,
                        serial: serial
                    )
                    return .success(())
                }
            }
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

    @MainActor
    static func ensureFileProviderCarrierAsync() async -> CarrierResult {
        await withCheckedContinuation { cont in
            xpcQueue.async {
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

    @MainActor
    static func refreshFileProviderCarrierAsync() async -> CarrierResult {
        await withCheckedContinuation { cont in
            xpcQueue.async {
                cont.resume(returning: refreshFileProviderCarrier())
            }
        }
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
    static func primeCarrierForHideAsync(forceRefresh: Bool = false) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            xpcQueue.async {
                primeCarrierForHide()
                cont.resume()
            }
        }
        guard IOSVersionPolicy.requiresFileProviderCarrier else { return }
        let settleNs: UInt64 = {
            switch IOSVersionPolicy.hideOSTier {
            case .ios15to17: return 120_000_000
            case .ios18to25: return 280_000_000
            case .ios26: return 220_000_000
            case .ios27Plus: return 180_000_000
            }
        }()
        try? await Task.sleep(nanoseconds: settleNs)
        if forceRefresh {
            _ = await refreshFileProviderCarrierAsync()
        } else {
            _ = await ensureFileProviderCarrierAsync()
        }
        if IOSVersionPolicy.hideOSTier == .ios18to25 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            _ = await ensureFileProviderCarrierAsync()
        }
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
        let norm = normalizedGrantPath(path)
        return norm.hasPrefix("/private/var/containers/")
            || norm.hasPrefix("/private/var/mobile/Media/")
            || norm.hasPrefix("/private/var/mobile/Library/")
    }

    private static func isWritableTarget(_ path: String, grant: GrantResult) -> Bool {
        grant.writable || Hotd0gBridge.statusDict(path: path).writable
    }

    /// Grant order follows `IOSVersionPolicy.hideAppGrantOrder` (tier split inside the on-device app).
    static func reachForWrite(path: String, parentDir: String) -> GrantResult {
        switch IOSVersionPolicy.hideAppGrantOrder {
        case .legacyBookmarkThenFid:
            return reachForWriteLegacyBookmarkThenFid(path: path, parentDir: parentDir)
        case .bookmarkThenPhotosThenInode:
            return reachForWriteBookmarkFirst(path: path, parentDir: parentDir)
        }
    }

    /// VToolIPAUSB / iOS 15–25: bookmark on file, parent bookmark, then fid inode walk (no Photos-first).
    private static func reachForWriteLegacyBookmarkThenFid(path: String, parentDir: String) -> GrantResult {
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

        let libraryDir = (parentDir as NSString).deletingLastPathComponent
        if libraryDir != parentDir {
            let libraryGrant = grantDict(path: libraryDir)
            FlowTrace.log("hotd0g bookmark library ok=\(libraryGrant.ok) w=\(libraryGrant.writable)")
            if libraryGrant.ok {
                let retryBookmark = grantDict(path: path)
                if retryBookmark.ok, isWritableTarget(path, grant: retryBookmark) { return retryBookmark }
            }
        }

        let fidTarget = fidGrant(path: path)
        FlowTrace.log("hotd0g fid target ok=\(fidTarget.ok) w=\(fidTarget.writable) \(fidTarget.detail.prefix(80))")
        if fidTarget.ok, isWritableTarget(path, grant: fidTarget) { return fidTarget }

        if usesPhotosTraversal(path) {
            let photos = photosGrant(path: path)
            FlowTrace.log("hotd0g photos legacy ok=\(photos.ok) \(photos.detail.prefix(80))")
            if photos.ok, isWritableTarget(path, grant: photos) { return photos }
        }

        let fidParent = fidGrant(path: parentDir)
        FlowTrace.log("hotd0g fid parent ok=\(fidParent.ok) \(fidParent.detail.prefix(80))")
        if fidParent.ok {
            let fileFid = fidGrant(path: path)
            if fileFid.ok, isWritableTarget(path, grant: fileFid) { return fileFid }
        }

        if bookmark.ok { return bookmark }
        if fidTarget.ok { return fidTarget }
        return fidParent.ok ? fidParent : (fidTarget.detail.count >= bookmark.detail.count ? fidTarget : bookmark)
    }

    struct WritablePathResolve {
        let ok: Bool
        let writePath: String
        let grant: GrantResult
    }

    @MainActor
    static func resolveWritablePathWithTimeout(
        path: String,
        parentDir: String,
        seconds: TimeInterval
    ) async -> WritablePathResolve {
        let cap = max(3, seconds)
        return await withTaskGroup(of: WritablePathResolve.self) { group in
            group.addTask { @MainActor in
                await resolveWritablePathAsync(path: path, parentDir: parentDir)
            }
            group.addTask { @MainActor in
                let ns = UInt64(cap * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
                let emptyGrant = GrantResult(
                    ok: false,
                    resolved: "",
                    writable: false,
                    tokenClass: "",
                    detail: "grant timed out after \(Int(cap))s",
                    method: ""
                )
                return WritablePathResolve(
                    ok: false,
                    writePath: normalizedGrantPath(path),
                    grant: emptyGrant
                )
            }
            let first = await group.next() ?? WritablePathResolve(
                ok: false,
                writePath: normalizedGrantPath(path),
                grant: GrantResult(ok: false, resolved: "", writable: false, tokenClass: "", detail: "grant cancelled", method: "")
            )
            group.cancelAll()
            return first
        }
    }

    @MainActor
    static func resolveWritablePathAsync(path: String, parentDir: String) async -> WritablePathResolve {
        let emptyGrant = GrantResult(
            ok: false,
            resolved: "",
            writable: false,
            tokenClass: "",
            detail: "no grant candidate",
            method: ""
        )
        var last = WritablePathResolve(ok: false, writePath: normalizedGrantPath(path), grant: emptyGrant)
        for candidate in IOSDeployPaths.grantPathCandidates(forLogical: path) {
            let candParent = IOSDeployPaths.parentDirectory(of: candidate)
            let attempt = await resolveWritablePathSingle(path: candidate, parentDir: candParent)
            if attempt.ok { return attempt }
            last = attempt
        }
        let normParent = normalizedGrantPath(parentDir)
        if !IOSDeployPaths.grantPathCandidates(forLogical: path).contains(where: { IOSDeployPaths.parentDirectory(of: $0) == normParent }) {
            let attempt = await resolveWritablePathSingle(path: normalizedGrantPath(path), parentDir: normParent)
            if attempt.ok { return attempt }
            last = attempt
        }
        return last
    }

    @MainActor
    private static func resolveWritablePathSingle(path: String, parentDir: String) async -> WritablePathResolve {
        let normPath = normalizedGrantPath(path)
        let normParent = normalizedGrantPath(parentDir)
        let fm = FileManager.default

        var reach = await reachForWriteAsync(path: normPath, parentDir: normParent)
        if !reach.ok {
            try? await Task.sleep(nanoseconds: 400_000_000)
            reach = await reachForWriteAsync(path: normPath, parentDir: normParent)
        }
        var writePath = reach.resolved.isEmpty ? normPath : reach.resolved
        if reach.ok, isWritableTarget(normPath, grant: reach) {
            return WritablePathResolve(ok: true, writePath: writePath, grant: reach)
        }

        let grandParent = (normParent as NSString).deletingLastPathComponent
        let dirReach = await reachForWriteAsync(path: normParent, parentDir: grandParent)
        let resolvedDir = dirReach.resolved.isEmpty ? normParent : dirReach.resolved
        if dirReach.ok, isWritableTarget(normParent, grant: dirReach) {
            writePath = (resolvedDir as NSString).appendingPathComponent((normPath as NSString).lastPathComponent)
            return WritablePathResolve(ok: true, writePath: writePath, grant: dirReach)
        }

        let greatGrandParent = (grandParent as NSString).deletingLastPathComponent
        let gpReach = await reachForWriteAsync(path: grandParent, parentDir: greatGrandParent)
        let resolvedGP = gpReach.resolved.isEmpty ? grandParent : gpReach.resolved
        if gpReach.ok, isWritableTarget(grandParent, grant: gpReach) {
            let targetDir = (resolvedGP as NSString).appendingPathComponent((normParent as NSString).lastPathComponent)
            try? fm.createDirectory(atPath: targetDir, withIntermediateDirectories: true)
            writePath = (targetDir as NSString).appendingPathComponent((normPath as NSString).lastPathComponent)
            return WritablePathResolve(ok: true, writePath: writePath, grant: gpReach)
        }

        return WritablePathResolve(ok: false, writePath: writePath, grant: reach)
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

    /// Prefer bookmark + Photos traversal, then walk /private/var/mobile -> Library -> parent -> target via fid= (matches KratiusProc).
    private static func reachForWriteBookmarkFirst(path: String, parentDir: String) -> GrantResult {
        let path = normalizedGrantPath(path)
        let parentDir = normalizedGrantPath(parentDir)

        warmFileProviderCarrier()

        let steps = grantSteps(path: path, parentDir: parentDir)
        var lastBookmark = GrantResult(ok: false, resolved: "", writable: false, tokenClass: "none", detail: "?", method: "bookmark")
        for step in steps {
            let bookmark = grantDict(path: step)
            lastBookmark = bookmark
            FlowTrace.log("hotd0g bookmark \(step.split(separator: "/").last ?? "?") ok=\(bookmark.ok) w=\(bookmark.writable)")
            if step == path, bookmark.ok, isWritableTarget(path, grant: bookmark) {
                return bookmark
            }
        }

        if usesPhotosTraversal(path) {
            let photos = photosGrant(path: path)
            FlowTrace.log("hotd0g photos ok=\(photos.ok) \(photos.detail.prefix(80))")
            if photos.ok, isWritableTarget(path, grant: photos) { return photos }
        }

        var lastFid = GrantResult(ok: false, resolved: "", writable: false, tokenClass: "none", detail: "?", method: "fid=")
        for step in steps {
            let fid = fidGrant(path: step)
            lastFid = fid
            FlowTrace.log("hotd0g fid \(step.split(separator: "/").last ?? "?") ok=\(fid.ok) w=\(fid.writable) \(fid.detail.prefix(80))")
            if step == path, fid.ok, isWritableTarget(path, grant: fid) {
                return fid
            }
            if step == parentDir, fid.ok, isWritableTarget(parentDir, grant: fid) {
                let fileFid = fidGrant(path: path)
                if fileFid.ok, isWritableTarget(path, grant: fileFid) { return fileFid }
            }
        }

        if lastFid.ok { return lastFid }
        if lastBookmark.ok { return lastBookmark }
        return lastFid.detail.count >= lastBookmark.detail.count ? lastFid : lastBookmark
    }

    @MainActor
    static func reachForWriteAsync(path: String, parentDir: String) async -> GrantResult {
        await withCheckedContinuation { cont in
            xpcQueue.async {
                cont.resume(returning: reachForWrite(path: path, parentDir: parentDir))
            }
        }
    }

    @MainActor
    static func grantDictAsync(path: String) async -> GrantResult {
        await withCheckedContinuation { cont in
            xpcQueue.async {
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