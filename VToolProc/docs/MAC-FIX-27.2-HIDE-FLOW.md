# MAC TASK â€” V-Tool Hide on iOS 27.2+

**Status (2025-12-10):** iOS **must** publish Bonjour via **Swift `NetService` â†’ mDNSResponder** (raw Rust `mdns-sd` multicast is invisible to Settings). Success log: **`Bonjour published OK (mDNSResponder)`** + optional **`Bonjour browse self-check: host visible on LAN.`** Rust only owns the TCP listener on the ephemeral port.

**Goal:** On **27.2 / 27.2.1 / 27.3+**, user taps **Hide** â†’ completes **Pair with host** in Settings â†’ second **Hide** â†’ log shows **`Lockdown session OK` / `UniqueDeviceID`** â†’ MobileBackup2 restore â†’ reboot. **Windows USB plist is optional** on 27.2+ (backup only).

**Not goal:** Do not promise Hide on **26.x**; do not tell users to use **Pair with host** when `IOSVersionPolicy.pairWithHostAvailable == false`.

---

## User flow (27.2.1) â€” app must guide this in UI + log

1. VPN ON (LocalDevVPN / StosVPN). Log: `10.7.0.1:62078 open`, `Lockdown loopback host: 10.7.0.1`.
2. Tap **Hide** (first time).
3. If PC/USB plist fails loopback (`broken pipe` / code **11**): **on 27.2+ only**, switch to wireless self-pair (see below). **Do not** loop forever or only say â€œre-push Windows.â€
4. User: **Settings â†’ Privacy & Security â†’ Developer Mode â†’ Pair with host â†’ tap â€œV-Toolâ€.**
5. App shows **PIN**; user enters PIN in Settings.
6. User taps **Hide** again.
7. **Gate:** `minimuxer_get_udid()` non-empty â†’ then run bundled hide backup restore only.

---

## Rust / minimuxer (must be in shipped `libminimuxer.a`)

Already in customer logs â€” keep or implement:

| API / behavior | Purpose |
|----------------|---------|
| Lockdown peer **`10.7.0.1:62078`** (not utun `10.7.1.1`) | Loopback lockdownd |
| `minimuxer_start_with_paths` | After **on-device** pairing file exists |
| Return **11** = session rejected (no UniqueDeviceID) | Swift must branch, not spin retry 3 min |
| **`minimuxer_pairable_host_start`** | Advertise `_remotepairing-pairable-host` as **â€œV-Toolâ€**, ephemeral TCP port |
| **`minimuxer_pairable_mdns_ready` / Rust mDNS** | So **Pair with host** lists the app |
| After wireless pair completes | Write **`pairingfile.mobiledevicepairing`** to app **Documents** with **on-device** lockdown certs (not PC-imported host certs) |

Autopair label: **`V-Tool`** (not VToolProc).

Pipeline string in binary:

`ios26-27-hidden-mb2-2025-12` / `minimuxer-idevice 0.2.0 ios26-27-hidden-mb2-2025-12`

Verify on Mac:

```bash
strings Minimuxer/libminimuxer.a | grep pairable_mdns
strings Minimuxer/libminimuxer.a | grep "ios26-27-hidden-mb2-2025-12"
```

---

## Swift â€” state machine (Hide button)

Use **`IOSVersionPolicy.swift`**:

- `isFullRestoreSupported` â†’ **27.2+** (alias of `supportsFullHide`)
- `pairWithHostAvailable` â†’ same
- `pairWithHostUnavailableMessage` â†’ show on **26.x**, **do not** start pairable host or instruct Pair with host

### Suggested phases

```
.vpnCheck â†’ .probeLockdown
â†’ if 27.2+ && (no pairing OR USB StartSession failed):
      .needSelfPair   // listener + PIN UI + log "Pair with host on this iPhone â€” PIN in app â€” then Hide again."
â†’ .startMinimuxer
â†’ if no UniqueDeviceID â†’ stay in .needSelfPair (27.2+) OR fail clear (26.x)
â†’ .restoreMB2
```

**27.2+ after USB broken pipe:**

- Remove bad **PC** plist if you must, **then** start pairable host â€” OK.
- Log: *â€œPair with host on this iPhone â€” PIN in app â€” then Hide again.â€*
- **Do not** delete pairing **after** wireless pair succeeded.

**26.x:**

- Record legacy block; **skip Hide**; show `pairWithHostUnavailableMessage` â€” **never** â€œtap Pair with hostâ€ if Settings cannot show it.

---

## Xcode project checklist

1. Add **`IOSVersionPolicy.swift`** to target.
2. Merge latest **`ContentView` / Hide UI** with pairable-host path (`pairable_host_start` / dynamic port).
3. **`BuildInfo.restorePipelineID`** = `ios26-27-hidden-mb2-2025-12`.
4. Rebuild **`libminimuxer.a`** from `minimuxer-master/` â†’ link in app.
5. **Info.plist:** `NSLocalNetworkUsageDescription` + `NSBonjourServices` for remote pairing.
6. Entitlements: network + TrollStore sign script (`scripts/sign-ipa-entitlements.sh`).
7. Archive â†’ **`VToolProc.ipa`** â†’ upload **`https://vtool`**.

Build steps: `VToolProc/docs/MAC-BUILD-VTOOL-V34.md`.

---

## Acceptance test (required before ship)

**Device:** iPhone on **27.2.1**, Developer Mode ON, VPN ON, **Local Network** allowed for V-Tool.

| Step | Pass |
|------|------|
| Fresh install IPA (Windows or TrollStore) | App opens |
| Hide (1st) | `Bonjour published OK (core mDNS)` + pairable host port |
| Settings â†’ Pair with host â†’ **V-Tool** | Host visible |
| PIN in app â†’ paired | OK in Settings |
| Hide (2nd) | Log: **`Lockdown session OK`** / **`UniqueDeviceID â€¦`** |
| Restore | Completes, device reboots |

**Fail** if second Hide still shows `broken pipe` **without** ever getting UniqueDeviceID after Pair with host.

**Fail** if log still shows `NSNetServicesErrorCode 48` â€” that is an obsolete Swift Bonjour build; reinstall current IPA.

---

## Windows (no Mac work)

Client may use **`V-Tool.exe`** only to **install** IPA. On **27.2.1**, Hide must work **without** USB re-push after wireless pair. Re-push remains optional fallback.