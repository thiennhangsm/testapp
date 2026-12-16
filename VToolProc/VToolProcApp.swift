import SwiftUI

@main
struct VToolProcApp: App {
    init() {
#if !DEBUG
        VToolSecurityGuardCheck()
#endif
        if BuildInfo.showInternalDiagnostics {
            FlowTrace.installCrashMarkers()
            FlowTrace.mark("app-init")
        } else {
            hd_kr_set_quiet_logging(true)
            FlowTrace.removeLegacyTraceFileIfPresent()
        }
        BuildInfo.bonjourPairingName.withCString { minimuxer_set_rp_host_label($0) }
        MinimuxerBridge.pinCriticalFFISymbols()
        if BuildInfo.showInternalDiagnostics {
            FlowTrace.mark("app-init-done")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
