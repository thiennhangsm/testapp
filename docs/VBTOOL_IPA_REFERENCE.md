# VBTool 2.3.0 IPA reference (auto-generated)

Source IPA: `C:\Users\MY PC\Desktop\V-TOOL SOURE CODE\VBtool-2.3.0.ipa`

## Main app
- Bundle ID: `pro.vbtool.ios.selfhost`
- Version: `2.3.0` (230)
- Min iOS: `17.4`
- Bonjour: `['_remotepairing._tcp', '_remotepairing-pairable-host._tcp']`

## TunnelProv.appex
- Bundle ID: `pro.vbtool.ios.selfhost.TunnelProv`
- Extension point: `com.apple.networkextension.packet-tunnel`
- Principal class: `TunnelProv.PacketTunnelProvider`

## VTool parity checklist
- [x] `PlugIns/TunnelProv.appex` embedded in `VToolProc.app` (source: `TunnelProv/`)
- [x] `NETunnelProviderManager` → `pro.vbtool.ios.selfhost.TunnelProv` (`TunnelProvManager.swift`)
- [x] Loopback `10.7.0.1` / client `10.7.1.x` (lockdownd / RPPairing)
- [x] minimuxer `vtool_device_afc_*` for Hide file I/O (iOS 18–26)
- [x] AFC path order per `VBStyleHideTargetCatalog`
