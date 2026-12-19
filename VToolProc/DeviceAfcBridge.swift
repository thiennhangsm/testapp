import Foundation

/// Hide iCloud file I/O via minimuxer RSD/AFC (VBTool parity — not PC `virlife` / PerformBooksRestore).
enum DeviceAfcBridge {
    enum BridgeError: LocalizedError {
        case tunnelUnavailable(String)
        case afcNotLinked
        case writeFailed(String)
        case removeFailed(String)

        var errorDescription: String? {
            switch self {
            case .tunnelUnavailable(let detail): return detail
            case .afcNotLinked:
                return ConsumerHideLog.HideICloud.deviceAfcEngineMissing
            case .writeFailed(let path): return "AFC write failed: \(path)"
            case .removeFailed(let path): return "AFC remove failed: \(path)"
            }
        }
    }

    static var isRuntimeAvailable: Bool { true }

    @MainActor
    static func ensureSession(log: @escaping (String) -> Void) async -> Result<Void, BridgeError> {
        log(ConsumerHideLog.HideICloud.deviceAfcPreparing)
        let rc = MinimuxerBridge.deviceAfcSessionBegin()
        if rc == 0 {
            log(ConsumerHideLog.HideICloud.deviceAfcTunnelReady)
            return .success(())
        }
        let detail = MinimuxerBridge.lastError ?? ConsumerHideLog.HideICloud.deviceAfcTunnelStartFailed
        FlowTrace.log("device AFC session_begin failed rc=\(rc) \(detail)")
        if detail.localizedCaseInsensitiveContains("pairing") {
            log("Pair with host / pairing file required before Hide on this iOS version.")
        }
        log(detail)
        return .failure(.tunnelUnavailable(detail))
    }

    @MainActor
    static func writeRemoteFile(at afcPath: String, payload: Data, log: ((String) -> Void)? = nil) async -> Result<Void, BridgeError> {
        FlowTrace.log("device AFC write \(afcPath) (\(payload.count) bytes)")
        log?("Writing \(URL(fileURLWithPath: afcPath).lastPathComponent)…")
        let ok: Bool = {
            if payload.isEmpty {
                return afcPath.withCString { pathPtr in
                    MinimuxerBridge.deviceAfcWriteFile(
                        path: pathPtr,
                        bytes: UnsafePointer<UInt8>(bitPattern: 0)!,
                        length: 0
                    ) == 0
                }
            }
            return payload.withUnsafeBytes { raw -> Bool in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
                return afcPath.withCString { pathPtr in
                    MinimuxerBridge.deviceAfcWriteFile(path: pathPtr, bytes: base, length: UInt32(raw.count)) == 0
                }
            }
        }()
        if !ok {
            let detail = MinimuxerBridge.lastError ?? afcPath
            FlowTrace.log("device AFC write failed: \(detail)")
            return .failure(.writeFailed(afcPath))
        }
        return .success(())
    }

    @MainActor
    static func removeRemoteFile(at afcPath: String, log: ((String) -> Void)? = nil) async -> Result<Void, BridgeError> {
        FlowTrace.log("device AFC remove \(afcPath)")
        log?("Removing \(URL(fileURLWithPath: afcPath).lastPathComponent)…")
        let ok = afcPath.withCString { MinimuxerBridge.deviceAfcRemovePath($0) == 0 }
        if !ok {
            let detail = MinimuxerBridge.lastError ?? afcPath
            FlowTrace.recordException("afc remove \(afcPath): \(detail)")
            return .failure(.removeFailed(afcPath))
        }
        return .success(())
    }

    static func endSessionIfNeeded() {
        MinimuxerBridge.deviceAfcSessionEnd()
    }
}