import Foundation
import Darwin

/// In-app AFC session (VBTool-style idevice AFC). This is **not** Windows `virlife --write` / PerformBooksRestore over USB from a PC.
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
                return "Device AFC engine is not embedded in this build (TunnelProv + idevice FFI — same stack as VBTool 2.3)."
            case .writeFailed(let path): return "AFC write failed: \(path)"
            case .removeFailed(let path): return "AFC remove failed: \(path)"
            }
        }
    }

    /// True when TunnelProv extension is present and a future `VToolDeviceAfc` FFI is linked.
    static var isRuntimeAvailable: Bool {
        PacketTunnelHideManager.extensionIsBundled && _afcRuntimeLinked
    }

    private typealias AfcWriteFn = @convention(c) (UnsafePointer<CChar>, UnsafePointer<UInt8>, Int) -> Int32
    private typealias AfcRemoveFn = @convention(c) (UnsafePointer<CChar>) -> Int32
    private typealias AfcBeginFn = @convention(c) () -> Int32
    private typealias AfcEndFn = @convention(c) () -> Void

    private static var _afcWrite: AfcWriteFn?
    private static var _afcRemove: AfcRemoveFn?
    private static var _afcBegin: AfcBeginFn?
    private static var _afcEnd: AfcEndFn?
    private static var _symbolsResolved = false

    private static var _afcRuntimeLinked: Bool {
        resolveAfcSymbolsIfNeeded()
        return _afcWrite != nil && _afcRemove != nil && _afcBegin != nil
    }

    private static func resolveAfcSymbolsIfNeeded() {
        guard !_symbolsResolved else { return }
        _symbolsResolved = true
        guard let main = dlopen(nil, RTLD_NOW) else { return }
        defer { dlclose(main) }
        _afcWrite = unsafeBitCast(dlsym(main, "vtool_device_afc_write_file"), to: AfcWriteFn?.self)
        _afcRemove = unsafeBitCast(dlsym(main, "vtool_device_afc_remove_path"), to: AfcRemoveFn?.self)
        _afcBegin = unsafeBitCast(dlsym(main, "vtool_device_afc_session_begin"), to: AfcBeginFn?.self)
        _afcEnd = unsafeBitCast(dlsym(main, "vtool_device_afc_session_end"), to: AfcEndFn?.self)
        FlowTrace.log(
            "device AFC symbols write=\(_afcWrite != nil) remove=\(_afcRemove != nil) begin=\(_afcBegin != nil)"
        )
    }

    @MainActor
    static func ensureSession(log: @escaping (String) -> Void) async -> Result<Void, BridgeError> {
        guard PacketTunnelHideManager.extensionIsBundled else {
            let msg = ConsumerHideLog.HideICloud.deviceAfcTunnelMissing
            log(msg)
            return .failure(.tunnelUnavailable(msg))
        }
        let tunnel = await PacketTunnelHideManager.ensureTunnelRunning(log: log)
        guard tunnel else {
            return .failure(.tunnelUnavailable(ConsumerHideLog.HideICloud.deviceAfcTunnelStartFailed))
        }
        guard _afcRuntimeLinked else {
            log(ConsumerHideLog.HideICloud.deviceAfcEngineMissing)
            return .failure(.afcNotLinked)
        }
        if _afcBegin?() != 0 {
            return .failure(.afcNotLinked)
        }
        return .success(())
    }

    @MainActor
    static func writeRemoteFile(at afcPath: String, payload: Data, log: ((String) -> Void)? = nil) async -> Result<Void, BridgeError> {
        guard _afcRuntimeLinked, let write = _afcWrite else { return .failure(.afcNotLinked) }
        FlowTrace.log("device AFC write \(afcPath) (\(payload.count) bytes)")
        log?("Writing \(URL(fileURLWithPath: afcPath).lastPathComponent)…")
        let ok: Bool = payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
            return afcPath.withCString { cPath in
                write(cPath, base, raw.count) == 0
            }
        }
        return ok ? .success(()) : .failure(.writeFailed(afcPath))
    }

    @MainActor
    static func removeRemoteFile(at afcPath: String, log: ((String) -> Void)? = nil) async -> Result<Void, BridgeError> {
        guard _afcRuntimeLinked, let remove = _afcRemove else { return .failure(.afcNotLinked) }
        FlowTrace.log("device AFC remove \(afcPath)")
        log?("Removing \(URL(fileURLWithPath: afcPath).lastPathComponent)…")
        let ok = afcPath.withCString { remove($0) == 0 }
        return ok ? .success(()) : .failure(.removeFailed(afcPath))
    }

    static func endSessionIfNeeded() {
        _afcEnd?()
    }
}