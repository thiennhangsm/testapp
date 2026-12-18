import Foundation

/// Filters on-screen activity log — technical pipeline details go to FlowTrace / run log relay only.
enum ConsumerActivityLog {
    static func shouldDisplayInUI(_ line: String) -> Bool {
        if BuildInfo.showInternalDiagnostics { return true }
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        if trimmed.hasPrefix("[Block OTA]") || trimmed.hasPrefix("[Screen Time]") { return false }

        let lower = trimmed.lowercased()
        let blockedSubstrings = [
            "hotd0g",
            "manifest",
            "rmadmin",
            "configurationprofile",
            "userprofile",
            " namespaced",
            " bytes)",
            "entries from backup",
            "server backup",
            "cached configuration",
            "tweaks_",
            "unlink_only",
            "fidgrant",
            "deploy targets",
            "configuration ready (",
            "processing step ",
            "applied step #",
            "required step #",
            "optional step",
            "write failed on step",
            "no duplicate hide payloads",
            "item #",
            "already clean",
            "cleaned item",
            "all selected tasks completed",
            "initializing…",
            "companion profile",
        ]
        if blockedSubstrings.contains(where: { lower.contains($0) }) { return false }
        return true
    }

    static func noteTechnical(_ line: String) {
        FlowTrace.log(line)
        Task { @MainActor in
            DeviceRunLogCollector.shared.note(line)
        }
    }

    static func relayTechnical(_ line: String, to userLog: @escaping (String) -> Void) {
        noteTechnical(line)
        guard shouldDisplayInUI(line) else { return }
        Task { @MainActor in
            userLog(line)
        }
    }
}