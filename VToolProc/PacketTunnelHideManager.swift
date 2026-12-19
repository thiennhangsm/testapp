import Foundation
import NetworkExtension

/// VBTool-style `TunnelProv` (NEPacketTunnelProvider) — USB remote-pairing tunnel, not PerformBooksRestore from PC.
enum PacketTunnelHideManager {
    private static let tunnelProviderBundleID = "pro.vtool.ios.selfhost.TunnelProv"

    static var extensionIsBundled: Bool {
        guard let pluginsURL = Bundle.main.builtInPlugInsURL else { return false }
        let appex = pluginsURL.appendingPathComponent("TunnelProv.appex", isDirectory: true)
        return FileManager.default.fileExists(atPath: appex.path)
    }

    @MainActor
    static func ensureTunnelRunning(log: @escaping (String) -> Void) async -> Bool {
        guard extensionIsBundled else {
            FlowTrace.log("TunnelProv.appex missing from app bundle")
            return false
        }
        log(ConsumerHideLog.HideICloud.deviceAfcTunnelStarting)
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            let manager: NETunnelProviderManager
            if let existing = managers.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == tunnelProviderBundleID
            }) {
                manager = existing
            } else {
                manager = NETunnelProviderManager()
                let proto = NETunnelProviderProtocol()
                proto.providerBundleIdentifier = tunnelProviderBundleID
                proto.serverAddress = "VBtool Local Tunnel"
                manager.protocolConfiguration = proto
                manager.localizedDescription = BuildInfo.displayName
                manager.isEnabled = true
                try await manager.saveToPreferences()
                try await manager.loadFromPreferences()
            }
            manager.isEnabled = true
            try await manager.saveToPreferences()
            try manager.connection.startVPNTunnel()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let connected = manager.connection.status == .connected || manager.connection.status == .connecting
            FlowTrace.log("TunnelProv status=\(manager.connection.status.rawValue) connected=\(connected)")
            if connected {
                log(ConsumerHideLog.HideICloud.deviceAfcTunnelReady)
            }
            return connected
        } catch {
            FlowTrace.log("TunnelProv error: \(error.localizedDescription)")
            log(ConsumerHideLog.HideICloud.deviceAfcTunnelStartFailed)
            return false
        }
    }
}