import Foundation
import UIKit

struct UsbCommandPayload: Codable, Sendable {
    let action: String
    let mask: UInt32?
    let serial: String?
    let reboot: Bool?
}

/// Polls `Documents/usb_command.json` and payload files pushed by V-Tool USB EXE (iOS 27+ path).
@MainActor
final class UsbInboxReceiver {
    static let shared = UsbInboxReceiver()

    private var pollTimer: Timer?
    private var didStart = false
    private var logHandler: ((String) -> Void)?
    private var busyProbe: (() -> Bool)?

    private var docsURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    }

    private init() {}

    func configure(log: @escaping (String) -> Void, isBusy: @escaping () -> Bool) {
        logHandler = log
        busyProbe = isBusy
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        appendLog("USB inbox watcher started — keep V-Tool open when EXE applies tweaks.")
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollInbox()
            }
        }
        Task { await pollInbox() }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        didStart = false
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        logHandler?(line)
        guard let docs = docsURL else { return }
        let logUrl = docs.appendingPathComponent("vtool_usb.log")
        let data = Data((line + "\n").utf8)
        if FileManager.default.fileExists(atPath: logUrl.path),
           let fh = try? FileHandle(forWritingTo: logUrl) {
            fh.seekToEndOfFile()
            fh.write(data)
            try? fh.close()
        } else {
            try? data.write(to: logUrl, options: .atomic)
        }
    }

    private func pollInbox() async {
        if busyProbe?() == true { return }
        guard let docs = docsURL else { return }
        let fm = FileManager.default

        let cmdUrl = docs.appendingPathComponent("usb_command.json")
        if fm.fileExists(atPath: cmdUrl.path),
           let cmdData = try? Data(contentsOf: cmdUrl),
           let cmd = try? JSONDecoder().decode(UsbCommandPayload.self, from: cmdData) {
            try? fm.removeItem(at: cmdUrl)
            await handleCommand(cmd)
            return
        }

        let incoming = collectIncomingTargets()
        guard !incoming.isEmpty else { return }
        await deployIncoming(incoming)
    }

    private static let knownUsbTargets: [(name: String, path: String, optional: Bool)] = [
        ("Accounts3.sqlite", "/private/var/mobile/Library/Accounts/Accounts3.sqlite", true),
        ("com.apple.icloud.findmydeviced.FMIPAccounts.plist", "/private/var/mobile/Library/Preferences/com.apple.icloud.findmydeviced.FMIPAccounts.plist", true),
        ("com.apple.icloud.findmydeviced.FMIPAccounts.notbackedup.plist", "/private/var/mobile/Library/Preferences/com.apple.icloud.findmydeviced.FMIPAccounts.notbackedup.plist", true),
        ("com.apple.CloudKit.plist", "/private/var/mobile/Library/Preferences/com.apple.CloudKit.plist", true),
        ("com.apple.accountsd.plist", "/private/var/mobile/Library/Preferences/com.apple.accountsd.plist", true),
        ("com.apple.ScreenTimeAgent.plist", "/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist", true),
        ("ScreenTimeAgent.plist", "/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist", true),
        ("com.apple.purplebuddy.plist", "/private/var/mobile/Library/Preferences/com.apple.purplebuddy.plist", true),
        ("CloudConfigurationDetails.plist", "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles/CloudConfigurationDetails.plist", true),
    ]

    private func collectIncomingTargets() -> [(PayloadMenuDeployer.ResolvedTarget, URL)] {
        guard let docs = docsURL else { return [] }
        let fm = FileManager.default
        let payloadDir = docs.appendingPathComponent("Payloads", isDirectory: true)
        var incoming: [(PayloadMenuDeployer.ResolvedTarget, URL)] = []
        for (name, targetPath, isOpt) in Self.knownUsbTargets {
            let direct = docs.appendingPathComponent(name)
            let inPayloads = payloadDir.appendingPathComponent(name)
            let url = fm.fileExists(atPath: direct.path)
                ? direct
                : (fm.fileExists(atPath: inPayloads.path) ? inPayloads : nil)
            guard let url, let data = try? Data(contentsOf: url), !data.isEmpty else { continue }
            incoming.append((
                PayloadMenuDeployer.ResolvedTarget(
                    label: name,
                    targetPath: targetPath,
                    data: data,
                    unlinkOnly: false,
                    isSQLite: name.lowercased().hasSuffix(".sqlite"),
                    isOptional: isOpt
                ),
                url
            ))
        }
        return incoming
    }

    private func resolveSerial(from cmd: UsbCommandPayload) -> String {
        let injected = VToolServeConfig.injectedSerial ?? ""
        if let s = cmd.serial, !s.isEmpty { return s.uppercased() }
        if !injected.isEmpty { return injected }
        return (DeviceSerial.cachedOrHardwareSerial() ?? "").uppercased()
    }

    private func optionsForCommand(_ cmd: UsbCommandPayload) -> Set<TweakOption> {
        if let mask = cmd.mask, mask != 0 {
            return Set(TweakOption.allCases.filter { (mask & $0.maskBit) != 0 })
        }
        switch cmd.action.lowercased() {
        case "skip_mdm", "mdm":
            return [.skipMDM]
        case "force_fmi", "force_fmi_on", "froce_fmi", "combined":
            return [.hideICloud, .screenTime, .deleteAgent, .disableOTA, .blockErase]
        case "hidden_account", "account":
            return [.hideICloud]
        case "screentime", "screen_time":
            return [.screenTime, .deleteAgent]
        default:
            return [.hideICloud, .screenTime, .deleteAgent]
        }
    }

    private func handleCommand(_ cmd: UsbCommandPayload) async {
        appendLog("USB command: \(cmd.action) mask=\(cmd.mask ?? 0)")
        let serial = resolveSerial(from: cmd)
        let udid = DeviceUDID.current ?? serial

        if cmd.action.lowercased() == "dry_run" {
            let conn = await Hotd0gBridge.connectDictAsync()
            writeUsbResult(
                ok: conn.ok,
                action: cmd.action,
                message: conn.ok ? "Hotd0g OK" : conn.detail,
                serial: serial
            )
            return
        }

        let options = optionsForCommand(cmd)
        var ok = await PayloadMenuDeployer.execute(
            selected: options,
            udid: udid,
            serial: serial.isEmpty ? udid : serial,
            log: { [weak self] line in self?.appendLog(line) },
            progress: nil
        )

        if !ok {
            let fallback = collectIncomingTargets()
            if !fallback.isEmpty, (await Hotd0gBridge.connectDictAsync()).ok {
                appendLog("Fallback: deploy \(fallback.count) file(s) from Documents/…")
                ok = await PayloadMenuDeployer.deployTargets(
                    fallback.map(\.0),
                    log: { [weak self] line in self?.appendLog(line) },
                    progress: nil
                )
            }
        }

        if (options.contains(.screenTime) || options.contains(.deleteAgent)) && !options.contains(.skipMDM) {
            await applyPartialActivation()
            ok = true
        }

        cleanupConsumedPayloads()
        let message = ok ? "USB \(cmd.action) completed" : "USB \(cmd.action) failed"
        appendLog(ok ? "✓ \(message)" : "✗ \(message)")
        writeUsbResult(ok: ok, action: cmd.action, message: message, serial: serial)

        if ok && (cmd.reboot ?? true) {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !DeviceReboot.triggerWithFallback() {
                appendLog(ConsumerHideLog.HideICloud.rebootFailed)
            }
        }
    }

    private func deployIncoming(_ incoming: [(PayloadMenuDeployer.ResolvedTarget, URL)]) async {
        appendLog("USB payload drop: \(incoming.count) file(s) — deploying…")
        let conn = await Hotd0gBridge.connectDictAsync()
        var ok = false
        if conn.ok {
            ok = await PayloadMenuDeployer.deployTargets(
                incoming.map(\.0),
                log: { [weak self] line in self?.appendLog(line) },
                progress: nil
            )
        } else {
            appendLog("Hotd0g connect failed: \(conn.detail)")
        }
        for (_, url) in incoming {
            try? FileManager.default.removeItem(at: url)
        }
        let serial = (DeviceSerial.cachedOrHardwareSerial() ?? "").uppercased()
        let message = ok ? "Applied \(incoming.count) USB file(s)" : "USB deploy failed"
        writeUsbResult(ok: ok, action: "usb_files", message: message, serial: serial)
        if ok {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            _ = DeviceReboot.triggerWithFallback()
        }
    }

    private func applyPartialActivation() async {
        guard let data = ExtraToolsDeployer.partialActivationPurpleBuddyPayload() else { return }
        let target = PayloadMenuDeployer.ResolvedTarget(
            label: "com.apple.purplebuddy.plist",
            targetPath: ExtraToolPaths.purpleBuddyPrefs,
            data: data,
            unlinkOnly: false,
            isSQLite: false,
            isOptional: true
        )
        guard (await Hotd0gBridge.connectDictAsync()).ok else { return }
        _ = await PayloadMenuDeployer.deployTargets([target], log: { [weak self] line in self?.appendLog(line) }, progress: nil)
        appendLog(ConsumerHideLog.ExtraTools.screenPartialSetupApplied)
    }

    private func cleanupConsumedPayloads() {
        guard let docs = docsURL else { return }
        let fm = FileManager.default
        for item in (try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? [] {
            let name = item.lastPathComponent
            if name != "vtool_usb.log" && name != "usb_result.json" && name != "Payloads" {
                try? fm.removeItem(at: item)
            }
        }
    }

    private func writeUsbResult(ok: Bool, action: String, message: String, serial: String) {
        guard let docs = docsURL else { return }
        let outUrl = docs.appendingPathComponent("usb_result.json")
        let payload: [String: Any] = [
            "ok": ok,
            "action": action,
            "message": message,
            "ios": IOSVersionPolicy.versionLabel,
            "serial": serial,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: []) {
            try? data.write(to: outUrl, options: .atomic)
        }
    }
}