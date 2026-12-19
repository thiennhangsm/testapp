import Foundation

/// Write a payload to an absolute path using hotd0g (main-thread XPC).
enum Hotd0gPayloadDeployer {
    enum DeployError: LocalizedError {
        case hotd0gConnect(String)
        case grantFailed(String)
        case notWritable(String)
        case writeFailed(String)
        case verifyFailed(String)

        var errorDescription: String? { localizedDescription }

        var localizedDescription: String {
            switch self {
            case .hotd0gConnect(let d): return d
            case .grantFailed(let d): return d
            case .notWritable(let path): return "Not writable: \(path)"
            case .writeFailed(let d): return d
            case .verifyFailed(let d): return d
            }
        }
    }

    @MainActor
    static func replacePayload(
        at absolutePath: String,
        parentDirectory: String,
        payload: Data,
        removeSidecars suffixes: [String] = [],
        tryCleanInPlace: ((String) async -> Bool)? = nil,
        preferInPlaceOnly: Bool = false,
        log: ((String) -> Void)? = nil
    ) async -> Result<Void, DeployError> {
        let absolutePath = Hotd0gBridge.normalizedGrantPath(absolutePath)
        let parentDirectory = Hotd0gBridge.normalizedGrantPath(parentDirectory)

        let connect = await Hotd0gBridge.connectDictAsync(maxAttempts: IOSVersionPolicy.hotd0gConnectMaxAttempts)
        FlowTrace.log("hotd0g connect ok=\(connect.ok) detail=\(connect.detail)")
        guard connect.ok else {
            let hint = Hotd0gBridge.connectFailureHint(detail: connect.detail)
            return .failure(.hotd0gConnect(hint))
        }
        await Task.yield()
        try? await Task.sleep(nanoseconds: IOSVersionPolicy.hotd0gConnectSettleNanoseconds)

        var carrier = await Hotd0gBridge.ensureFileProviderCarrierAsync()
        if IOSVersionPolicy.requiresFileProviderCarrier, !carrier.ok {
            if IOSVersionPolicy.hideRequiresStrictFileProviderCarrier {
                return .failure(.hotd0gConnect(carrier.detail))
            }
            switch IOSVersionPolicy.hideOSTier {
            case .ios26:
                _ = await Hotd0gBridge.refreshFileProviderCarrierAsync()
                try? await Task.sleep(nanoseconds: 250_000_000)
                carrier = await Hotd0gBridge.ensureFileProviderCarrierAsync()
                guard carrier.ok else {
                    return .failure(.hotd0gConnect(carrier.detail))
                }
            case .ios18to25:
                _ = await Hotd0gBridge.refreshFileProviderCarrierAsync()
                try? await Task.sleep(nanoseconds: 320_000_000)
                carrier = await Hotd0gBridge.ensureFileProviderCarrierAsync()
                FlowTrace.log("hotd0g carrier app soft-gate ok=\(carrier.ok) tier=ios18to25")
            case .ios15to17, .ios27Plus:
                break
            }
        }

        let grantSeconds: TimeInterval = Accounts3HideLegacyPipeline.usesCodechuanDeletePath ? 24 : 0
        let resolved: Hotd0gBridge.WritablePathResolve
        if grantSeconds > 0 {
            resolved = await Hotd0gBridge.resolveWritablePathWithTimeout(
                path: absolutePath,
                parentDir: parentDirectory,
                seconds: grantSeconds
            )
        } else {
            resolved = await Hotd0gBridge.resolveWritablePathAsync(path: absolutePath, parentDir: parentDirectory)
        }
        let reach = resolved.grant
        FlowTrace.log("hotd0g reach ok=\(resolved.ok) method=\(reach.method) writable=\(reach.writable) \(reach.detail.prefix(120))")
        guard resolved.ok else {
            return .failure(.grantFailed(reach.detail.isEmpty ? "Library path not granted" : reach.detail))
        }
        let writePath = resolved.writePath
        if writePath == absolutePath {
            FlowTrace.log("Access OK (\(reach.method)) → \(writePath)")
        } else {
            FlowTrace.log("Access OK (\(reach.method)) → \(writePath) (requested \(absolutePath))")
        }
        log?("Access granted.")

        let status = Hotd0gBridge.statusDict(path: writePath)
        let legacyGrantRelaxed = IOSVersionPolicy.hideAppGrantOrder == .legacyBookmarkThenFid
        let canTouch = status.writable || reach.writable || (legacyGrantRelaxed && resolved.ok)
        guard canTouch else {
            return .failure(.notWritable(writePath))
        }

        let fm = FileManager.default
        let cleanSidecars = {
            guard !suffixes.isEmpty else { return }
            let bases = writePath == absolutePath ? [writePath] : [writePath, absolutePath]
            for base in bases {
                for suffix in suffixes {
                    let candidate = base + suffix
                    let g = Hotd0gBridge.fidGrant(path: candidate)
                    let target = g.resolved.isEmpty ? candidate : g.resolved
                    if fm.fileExists(atPath: target) {
                        try? fm.removeItem(atPath: target)
                        if fm.fileExists(atPath: target) {
                            try? Data().write(to: URL(fileURLWithPath: target), options: [])
                        }
                    }
                }
            }
        }
        if let tryCleanInPlace, fm.fileExists(atPath: writePath) {
            log?("")
            FlowTrace.mark("accounts3-clean-start")
            let cleaned = await tryCleanInPlace(writePath)
            FlowTrace.mark("accounts3-clean-end ok=\(cleaned)")
            if cleaned {
                cleanSidecars()
                FlowTrace.log("Cleaned in-place on disk: \(writePath)")
                log?("Cleaned on device.")
                return .success(())
            }
        }
        if preferInPlaceOnly, fm.fileExists(atPath: writePath) {
            return .failure(.verifyFailed(
                "Accounts3 could not be cleaned in-place on this iOS version — full replace skipped to keep sign-in working."
            ))
        }
        cleanSidecars()

        let tempPath = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("vtool-replace-\(UUID().uuidString)")
        do {
            if fm.fileExists(atPath: writePath) {
                do {
                    try payload.write(to: URL(fileURLWithPath: writePath), options: [])
                } catch {
                    if fm.fileExists(atPath: tempPath) { try fm.removeItem(atPath: tempPath) }
                    try payload.write(to: URL(fileURLWithPath: tempPath), options: .atomic)
                    try fm.removeItem(atPath: writePath)
                    try fm.moveItem(atPath: tempPath, toPath: writePath)
                }
            } else {
                if fm.fileExists(atPath: tempPath) { try fm.removeItem(atPath: tempPath) }
                try payload.write(to: URL(fileURLWithPath: tempPath), options: .atomic)
                try fm.moveItem(atPath: tempPath, toPath: writePath)
            }
        } catch {
            try? fm.removeItem(atPath: tempPath)
            return .failure(.writeFailed(error.localizedDescription))
        }
        cleanSidecars()

        guard fm.fileExists(atPath: writePath) else {
            return .failure(.verifyFailed("File missing after write at \(writePath)."))
        }
        guard let readBack = try? Data(contentsOf: URL(fileURLWithPath: writePath)),
              readBack.count == payload.count
        else {
            return .failure(.verifyFailed("Size mismatch after write at \(writePath)."))
        }
        FlowTrace.log("Verified on disk: \(writePath) (\(readBack.count) bytes)")
        log?("Verified changes.")
        return .success(())
    }

    private static func shouldRetryGrant(_ error: DeployError) -> Bool {
        switch error {
        case .hotd0gConnect, .grantFailed:
            return true
        case .notWritable, .writeFailed, .verifyFailed:
            return false
        }
    }

    @MainActor
    static func replacePayloadWithRetry(
        at absolutePath: String,
        parentDirectory: String,
        payload: Data,
        removeSidecars suffixes: [String] = [],
        tryCleanInPlace: ((String) async -> Bool)? = nil,
        preferInPlaceOnly: Bool = false,
        log: ((String) -> Void)? = nil
    ) async -> Result<Void, DeployError> {
        var result = await replacePayload(
            at: absolutePath,
            parentDirectory: parentDirectory,
            payload: payload,
            removeSidecars: suffixes,
            tryCleanInPlace: tryCleanInPlace,
            preferInPlaceOnly: preferInPlaceOnly,
            log: log
        )
        var retriesLeft = IOSVersionPolicy.hotd0gDeployRetryCount
        while case .failure(let err) = result, shouldRetryGrant(err), retriesLeft > 0 {
            retriesLeft -= 1
            log?("Retrying access (keep app open)…")
            await IOSHidePipeline.prepareHotd0gDeployRetry()
            let retrySettle: UInt64 = {
                switch IOSVersionPolicy.hideOSTier {
                case .ios27Plus: return 600_000_000
                case .ios26: return 480_000_000
                case .ios18to25: return 420_000_000
                case .ios15to17: return 350_000_000
                }
            }()
            try? await Task.sleep(nanoseconds: retrySettle)
            result = await replacePayload(
                at: absolutePath,
                parentDirectory: parentDirectory,
                payload: payload,
                removeSidecars: suffixes,
                tryCleanInPlace: tryCleanInPlace,
                preferInPlaceOnly: preferInPlaceOnly,
                log: log
            )
        }
        return result
    }
}