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
        tryCleanInPlace: ((String) -> Bool)? = nil,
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

        let carrier = Hotd0gBridge.ensureFileProviderCarrier()
        if IOSVersionPolicy.requiresFileProviderCarrier {
            guard carrier.ok else {
                return .failure(.hotd0gConnect(carrier.detail))
            }
        }

        let reach = await Hotd0gBridge.reachForWriteAsync(path: absolutePath, parentDir: parentDirectory)
        FlowTrace.log("hotd0g reach ok=\(reach.ok) method=\(reach.method) writable=\(reach.writable) \(reach.detail.prefix(120))")
        var writePath = reach.resolved.isEmpty ? absolutePath : reach.resolved
        var isWritable = reach.ok && (reach.writable || Hotd0gBridge.statusDict(path: writePath).writable)
        var accessMethod = reach.method

        if !isWritable {
            let grandParent = (parentDirectory as NSString).deletingLastPathComponent
            let dirReach = await Hotd0gBridge.reachForWriteAsync(path: parentDirectory, parentDir: grandParent)
            let resolvedDir = dirReach.resolved.isEmpty ? parentDirectory : dirReach.resolved
            let dirStatus = Hotd0gBridge.statusDict(path: resolvedDir)
            if dirReach.ok && (dirReach.writable || dirStatus.writable) {
                writePath = (resolvedDir as NSString).appendingPathComponent((absolutePath as NSString).lastPathComponent)
                isWritable = true
                accessMethod = "\(dirReach.method)-dir"
            } else {
                guard reach.ok else {
                    return .failure(.grantFailed(reach.detail))
                }
                return .failure(.notWritable(writePath))
            }
        }

        if writePath == absolutePath {
            log?("Access OK (\(accessMethod)) → \(writePath)")
        } else {
            log?("Access OK (\(accessMethod)) → \(writePath) (requested \(absolutePath))")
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
        if let tryCleanInPlace, fm.fileExists(atPath: writePath), tryCleanInPlace(writePath) {
            cleanSidecars()
            log?("Cleaned in-place on disk: \(writePath)")
            return .success(())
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
        log?("Verified on disk: \(writePath) (\(readBack.count) bytes)")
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
        tryCleanInPlace: ((String) -> Bool)? = nil,
        log: ((String) -> Void)? = nil
    ) async -> Result<Void, DeployError> {
        var result = await replacePayload(
            at: absolutePath,
            parentDirectory: parentDirectory,
            payload: payload,
            removeSidecars: suffixes,
            tryCleanInPlace: tryCleanInPlace,
            log: log
        )
        var retriesLeft = IOSVersionPolicy.hotd0gDeployRetryCount
        while case .failure(let err) = result, shouldRetryGrant(err), retriesLeft > 0 {
            retriesLeft -= 1
            log?("Retrying access (keep app open)…")
            await Hotd0gBridge.primeCarrierForHideAsync(forceRefresh: true)
            try? await Task.sleep(nanoseconds: IOSVersionPolicy.current.majorVersion >= 27 ? 600_000_000 : 450_000_000)
            result = await replacePayload(
                at: absolutePath,
                parentDirectory: parentDirectory,
                payload: payload,
                removeSidecars: suffixes,
                tryCleanInPlace: tryCleanInPlace,
                log: log
            )
        }
        return result
    }
}