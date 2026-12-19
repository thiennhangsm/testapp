import NetworkExtension

/// Loopback packet tunnel (VBTool 2.3 `TunnelProv` parity — LocalDevVPN-style 10.7.0.1 lockdownd peer).
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private static let tunnelPeer = "10.7.0.1"
    private static let clientAddress = "10.7.1.1"
    private static let subnetMask = "255.255.255.0"

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: Self.tunnelPeer)
        let ipv4 = NEIPv4Settings(addresses: [Self.clientAddress], subnetMasks: [Self.subnetMask])
        ipv4.includedRoutes = [
            NEIPv4Route(destinationAddress: "10.7.0.0", subnetMask: "255.255.255.0"),
        ]
        settings.ipv4Settings = ipv4
        settings.dnsSettings = NEDNSSettings(servers: [Self.tunnelPeer])
        settings.mtu = NSNumber(value: 1500)

        setTunnelNetworkSettings(settings) { error in
            if let error {
                completionHandler(error)
                return
            }
            self.pumpPackets()
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    private func pumpPackets() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self else { return }
            if !packets.isEmpty {
                self.packetFlow.writePackets(packets, withProtocols: protocols)
            }
            self.pumpPackets()
        }
    }
}