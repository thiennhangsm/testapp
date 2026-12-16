import Foundation

/// Survives instant quit — file + UserDefaults, shown on next launch (no copy needed).
enum FlowTrace {
    /// Debug only — customer Hide builds do not write `KratiusLastRun.txt` or trace UserDefaults.
    private static var persistenceEnabled: Bool {
        BuildInfo.showInternalDiagnostics
    }

    private static let stepKey = "kratius.flow.lastStep"
    private static let exceptionKey = "kratius.flow.lastException"
    private static let diagnosticKey = "kratius.lastDiagnostic"
    private static let hideInProgressKey = "kratius.flow.hideInProgress"

    static let fileName = "KratiusLastRun.txt"

    static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
    }

    static var lastStep: String {
        UserDefaults.standard.string(forKey: stepKey) ?? ""
    }

    static var lastException: String {
        UserDefaults.standard.string(forKey: exceptionKey) ?? ""
    }

    static var persistedDiagnostic: String {
        UserDefaults.standard.string(forKey: diagnosticKey) ?? ""
    }

    static var hideWasInterrupted: Bool {
        UserDefaults.standard.bool(forKey: hideInProgressKey)
    }

    static func fullReport() -> String {
        let fileText: String = {
            guard let data = try? Data(contentsOf: fileURL),
                  let s = String(data: data, encoding: .utf8) else { return "(no log file)" }
            return s
        }()
        var parts: [String] = [
            "Build: \(BuildInfo.clientBuildStamp)",
            "Pipeline: \(BuildInfo.pipelineTag)",
        ]
        if !lastException.isEmpty { parts.append("Exception: \(lastException)") }
        parts.append("———")
        parts.append(fileText)
        return parts.joined(separator: "\n")
    }

    static func beginHideSession() {
        guard persistenceEnabled else { return }
        UserDefaults.standard.set(true, forKey: hideInProgressKey)
        let header = """
        === Hide session \(ISO8601DateFormatter().string(from: Date())) ===
        Build \(BuildInfo.clientBuildStamp)

        """
        try? header.write(to: fileURL, atomically: true, encoding: .utf8)
        syncFile()
        mark("hide-session-begin")
    }

    static func endHideSessionSuccess() {
        guard persistenceEnabled else { return }
        mark("hide-session-ok")
        UserDefaults.standard.set(false, forKey: hideInProgressKey)
        syncAll()
    }

    static func endHideSessionGraceful(_ reason: String) {
        guard persistenceEnabled else { return }
        mark("hide-session-end-\(reason)")
        UserDefaults.standard.set(false, forKey: hideInProgressKey)
        syncAll()
    }

    static func mark(_ step: String) {
        guard persistenceEnabled else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(step)"
        UserDefaults.standard.set(line, forKey: stepKey)
        appendFile("\(line)\n")
        syncDiagnosticSnapshot()
    }

    static func log(_ line: String) {
        guard persistenceEnabled else { return }
        appendFile("\(line)\n")
        syncDiagnosticSnapshot()
    }

    static func recordException(_ description: String) {
        guard persistenceEnabled else { return }
        UserDefaults.standard.set(description, forKey: exceptionKey)
        appendFile("EXCEPTION \(description)\n")
        syncAll()
    }

    /// Remove legacy trace file from Files → On My iPhone after shipping builds drop logging.
    static func removeLegacyTraceFileIfPresent() {
        guard !persistenceEnabled else { return }
        try? FileManager.default.removeItem(at: fileURL)
        UserDefaults.standard.removeObject(forKey: stepKey)
        UserDefaults.standard.removeObject(forKey: exceptionKey)
        UserDefaults.standard.removeObject(forKey: diagnosticKey)
        UserDefaults.standard.removeObject(forKey: hideInProgressKey)
    }

    static func installCrashMarkers() {
        NSSetUncaughtExceptionHandler(flowTraceUncaughtExceptionHandler)
    }

    private static func appendFile(_ chunk: String) {
        guard let data = chunk.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.synchronize()
                try? handle.close()
            }
        } else {
            try? data.write(to: fileURL, options: .atomic)
            syncFile()
        }
    }

    private static func syncFile() {
        if let handle = try? FileHandle(forReadingFrom: fileURL) {
            try? handle.synchronize()
            try? handle.close()
        }
    }

    private static func syncDiagnosticSnapshot() {
        let snap = fullReport()
        let capped = String(snap.suffix(12_000))
        UserDefaults.standard.set(capped, forKey: diagnosticKey)
        UserDefaults.standard.synchronize()
    }

    private static func syncAll() {
        syncDiagnosticSnapshot()
        UserDefaults.standard.synchronize()
        syncFile()
    }
}

private func flowTraceUncaughtExceptionHandler(_ exception: NSException) {
    let msg = "\(exception.name.rawValue): \(exception.reason ?? "?")"
    UserDefaults.standard.set(msg, forKey: "kratius.flow.lastException")
    UserDefaults.standard.set(
        "uncaught-exception-\(ISO8601DateFormatter().string(from: Date()))",
        forKey: "kratius.flow.lastStep"
    )
    FlowTrace.log("UNCAUGHT \(msg)")
    UserDefaults.standard.set(FlowTrace.fullReport(), forKey: "kratius.lastDiagnostic")
    UserDefaults.standard.synchronize()
}