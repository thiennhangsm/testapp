import Foundation

/// POST hide-status events (HMAC; write_api_key only on server).
enum HideStatusAPI {
  @MainActor
  static func reportAccounts3Replaced(
    udid: String,
    appendLog: ((String) -> Void)? = nil
  ) async {
    await report(
      event: "accounts3_replaced",
      udid: udid,
      appendLog: appendLog,
      successLine: "Hide status API: reported accounts3_replaced."
    )
  }

  @MainActor
  static func reportRestorePrepReady(
    udid: String,
    appendLog: ((String) -> Void)? = nil
  ) async {
    guard KratiusServeConfig.hideStatusReportingEnabled else { return }
    let trimmed = udid.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 8 else {
      appendLog?("Hide status API: skipped (no UDID).")
      return
    }

    await report(
      event: "restore_prep_ready",
      udid: trimmed,
      appendLog: appendLog,
      successLine: "Hide status API: reported restore_prep_ready (Windows can poll ready)."
    )
  }

  @MainActor
  private static func report(
    event: String,
    udid: String,
    appendLog: ((String) -> Void)?,
    successLine: String
  ) async {
    guard KratiusServeConfig.hideStatusReportingEnabled else { return }
    let trimmed = udid.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 8 else {
      appendLog?("Hide status API: skipped (no UDID).")
      return
    }

    let ok = await IosServerNotify.postHideStatusReport(event: event, udid: trimmed)
    if ok {
      appendLog?(successLine)
    } else {
      appendLog?("Hide status API: server rejected or network error.")
    }
  }
}