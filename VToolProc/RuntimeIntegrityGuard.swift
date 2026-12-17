import Foundation
import MachO
import Darwin
import UIKit

/// Detects runtime debugging, reverse-engineering dylib injection, or tampered bundled resources.
enum RuntimeIntegrityGuard {
    static func collectFindings() -> [String] {
        var findings: [String] = []

        if isDebuggerAttached() {
            findings.append("debugger_attached")
        }
        if let dyldEnv = getenv("DYLD_INSERT_LIBRARIES"), String(cString: dyldEnv).isEmpty == false {
            findings.append("dyld_insert")
        }
        if let injected = detectInjectedReversingDylib() {
            findings.append("dylib:\(injected)")
        }
        if !hasValidBundledResourceHeaders() {
            findings.append("resource_tampered")
        }
        return findings
    }

    private static func isDebuggerAttached() -> Bool {
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        let rc = mib.withUnsafeMutableBufferPointer { buf in
            sysctl(buf.baseAddress, u_int(buf.count), &info, &size, nil, 0)
        }
        guard rc == 0 else { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
    }

    private static func detectInjectedReversingDylib() -> String? {
        let suspicious = [
            "frida",
            "substrate",
            "substitute",
            "ellekit",
            "cycript",
            "ssl_kill_switch",
            "objection",
        ]
        let count = _dyld_image_count()
        for i in 0..<count {
            guard let cName = _dyld_get_image_name(i) else { continue }
            let lower = String(cString: cName).lowercased()
            for marker in suspicious where lower.contains(marker) {
                return marker
            }
        }
        return nil
    }

    private static func hasValidBundledResourceHeaders() -> Bool {
        let vtpkMagic = Data([0x56, 0x54, 0x50, 0x4B]) // VTPK
        let vtpkChecks: [(name: String, ext: String)] = [
            ("Accounts3", "sqlite"),
            ("CloudConfigurationDetails", "vtpk"),
            ("com.apple.ScreenTimeAgent", "vtpk"),
            ("com.apple.purplebuddy", "vtpk"),
        ]
        for item in vtpkChecks {
            guard let url = Bundle.main.url(forResource: item.name, withExtension: item.ext),
                  let fh = try? FileHandle(forReadingFrom: url) else {
                return false
            }
            let head = (try? fh.read(upToCount: 4)) ?? Data()
            try? fh.close()
            if head != vtpkMagic {
                return false
            }
        }
        if let zipURL = Bundle.main.url(forResource: "PrebuiltBackup", withExtension: "zip"),
           let fh = try? FileHandle(forReadingFrom: zipURL) {
            let head = (try? fh.read(upToCount: 2)) ?? Data()
            try? fh.close()
            if head != Data([0x50, 0x4B]) {
                return false
            }
        }
        return true
    }
}
