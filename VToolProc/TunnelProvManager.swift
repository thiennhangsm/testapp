import Foundation
import NetworkExtension

/// In-app loopback VPN matching VBTool `TunnelProv.appex` (replaces external LocalDevVPN for Hide AFC).
enum TunnelProvManager {
    static let providerBundleID = "pro.vbtool.ios.selfhost.TunnelProv"

    static var hasEmbeddedExtension: Bool {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return false }
        return FileManager.default.fileExists(atPath: plugins.appendingPathComponent("TunnelProv.appex").path)
    }

    @MainActor
    static func ensureLoopbackTunnel(
        loop: LoopbackMonitor,
        log: ((String) -> Void)? = nil,
        timeout: TimeInterval = 25
    ) async -> Bool {
        await loop.refresh()
        if loop.isTunnelUp || loop.lockdowndReachable {
            return true
        }
        guard hasEmbeddedExtension else {
            FlowTrace.log("TunnelProv.appex missing — use LocalDevVPN/StosVPN or reinstall CI IPA")
            log?("Embedded tunnel extension missing. Turn on LocalDevVPN/StosVPN, or install latest VToolProc IPA.")
            return false
        }

        log?("Starting V-Tool loopback tunnel…")
        do {
            try await installAndStart()
        } catch {
            FlowTrace.log("TunnelProv start failed: \(error.localizedDescription)")
            log?("Could not start tunnel — allow VPN if iOS prompts, or use LocalDevVPN/StosVPN.")
            return false
        }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            await loop.refresh()
            if loop.isTunnelUp || loop.lockdowndReachable {
                log?("Loopback tunnel ready (\(loop.vpnInterface?.address ?? "10.7.0.1")).")
                return true
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        log?("Tunnel started but 10.7.0.1:62078 not reachable yet — wait and retry Hide.")
        return loop.isTunnelUp
    }

    @MainActor
    private static func installAndStart() async throws {
        let managers = try await loadManagers()
        let manager: NETunnelProviderManager
        if let existing = managers.first(where: { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerBundleID }) {
            manager = existing
        } else {
            manager = NETunnelProviderManager()
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = providerBundleID
            proto.serverAddress = "10.7.0.1"
            manager.protocolConfiguration = proto
            manager.localizedDescription = "V-Tool Tunnel"
            manager.isEnabled = true
        }
        manager.isEnabled = true
        try await save(manager)
        try manager.connection.startVPNTunnel()
    }

    private static func loadManagers() async throws -> [NETunnelProviderManager] {
        try await withCheckedThrowingContinuation { cont in
            NETunnelProviderManager.loadAllFromPreferences { managers, error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: managers ?? [])
                }
            }
        }
    }

    private static func save(_ manager: NETunnelProviderManager) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            manager.saveToPreferences { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            }
        }
    }
}