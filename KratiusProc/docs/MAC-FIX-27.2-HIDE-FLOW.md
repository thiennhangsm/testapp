# MAC TASK — Kratius Hidden Hide on iOS 27.2+

**Status (2025-12-10):** iOS **must** publish Bonjour via **Swift `NetService` → mDNSResponder** (raw Rust `mdns-sd` multicast is invisible to Settings). Success log: **`Bonjour published OK (mDNSResponder)`** + optional **`Bonjour browse self-check: host visible on LAN.`** Rust only owns the TCP listener on the ephemeral port.

**Goal:** On **27.2 / 27.2.1 / 27.3+**, user taps **Hide** → completes **Pair with host** in Settings → second **Hide** → log shows **`Lockdown session OK` / `UniqueDeviceID`** → MobileBackup2 restore → reboot. **Windows USB plist is optional** on 27.2+ (backup only).

**Not goal:** Do not promise Hide on **26.x**; do not tell users to use **Pair with host** when `IOSVersionPolicy.pairWithHostAvailable == false`.

---

## User flow (27.2.1) — app must guide this in UI + log

1. VPN ON (LocalDevVPN / StosVPN). Log: `10.7.0.1:62078 open`, `Lockdown loopback host: 10.7.0.1`.
2. Tap **Hide** (first time).
3. If PC/USB plist fails loopback (`broken pipe` / code **11**): **on 27.2+ only**, switch to wireless self-pair (see below). **Do not** loop forever or only say “re-push Windows.”
4. User: **Settings → Privacy & Security → Developer Mode → Pair with host → tap “Kratius Hidden”.**
5. App shows **PIN**; user enters PIN in Settings.
6. User taps **Hide** again.
7. **Gate:** `minimuxer_get_udid()` non-empty → then run bundled hide backup restore only.

---

## Rust / minimuxer (must be in shipped `libminimuxer.a`)

Already in customer logs — keep or implement:

| API / behavior | Purpose |
|----------------|---------|
| Lockdown peer **`10.7.0.1:62078`** (not utun `10.7.1.1`) | Loopback lockdownd |
| `minimuxer_start_with_paths` | After **on-device** pairing file exists |
| Return **11** = session rejected (no UniqueDeviceID) | Swift must branch, not spin retry 3 min |
| **`minimuxer_pairable_host_start`** | Advertise `_remotepairing-pairable-host` as **“Kratius Hidden”**, ephemeral TCP port |
| **`minimuxer_pairable_mdns_ready` / Rust mDNS** | So **Pair with host** lists the app |
| After wireless pair completes | Write **`pairingfile.mobiledevicepairing`** to app **Documents** with **on-device** lockdown certs (not PC-imported host certs) |

Autopair label: **`Kratius Hidden`** (not KratiusProc).

Pipeline string in binary:

`ios26-27-hidden-mb2-2025-12` / `minimuxer-idevice 0.2.0 ios26-27-hidden-mb2-2025-12`

Verify on Mac:

```bash
strings Minimuxer/libminimuxer.a | grep pairable_mdns
strings Minimuxer/libminimuxer.a | grep "ios26-27-hidden-mb2-2025-12"
```

---

## Swift — state machine (Hide button)

Use **`IOSVersionPolicy.swift`**:

- `isFullRestoreSupported` → **27.2+** (alias of `supportsFullHide`)
- `pairWithHostAvailable` → same
- `pairWithHostUnavailableMessage` → show on **26.x**, **do not** start pairable host or instruct Pair with host

### Suggested phases

```
.vpnCheck → .probeLockdown
→ if 27.2+ && (no pairing OR USB StartSession failed):
      .needSelfPair   // listener + PIN UI + log "Pair with host on this iPhone — PIN in app — then Hide again."
→ .startMinimuxer
→ if no UniqueDeviceID → stay in .needSelfPair (27.2+) OR fail clear (26.x)
→ .restoreMB2
```

**27.2+ after USB broken pipe:**

- Remove bad **PC** plist if you must, **then** start pairable host — OK.
- Log: *“Pair with host on this iPhone — PIN in app — then Hide again.”*
- **Do not** delete pairing **after** wireless pair succeeded.

**26.x:**

- Record legacy block; **skip Hide**; show `pairWithHostUnavailableMessage` — **never** “tap Pair with host” if Settings cannot show it.

---

## Xcode project checklist

1. Add **`IOSVersionPolicy.swift`** to target.
2. Merge latest **`ContentView` / Hide UI** with pairable-host path (`pairable_host_start` / dynamic port).
3. **`BuildInfo.restorePipelineID`** = `ios26-27-hidden-mb2-2025-12`.
4. Rebuild **`libminimuxer.a`** from `minimuxer-master/` → link in app.
5. **Info.plist:** `NSLocalNetworkUsageDescription` + `NSBonjourServices` for remote pairing.
6. Entitlements: network + TrollStore sign script (`scripts/sign-ipa-entitlements.sh`).
7. Archive → **`KratiusHidden.ipa`** → upload **`https://kratius.com/ipa/KratiusHidden.ipa`**.

Build steps: `KratiusProc/docs/MAC-BUILD-KRATIUS-HIDDEN-V34.md`.

---

## Acceptance test (required before ship)

**Device:** iPhone on **27.2.1**, Developer Mode ON, VPN ON, **Local Network** allowed for Kratius Hidden.

| Step | Pass |
|------|------|
| Fresh install IPA (Windows or TrollStore) | App opens |
| Hide (1st) | `Bonjour published OK (core mDNS)` + pairable host port |
| Settings → Pair with host → **Kratius Hidden** | Host visible |
| PIN in app → paired | OK in Settings |
| Hide (2nd) | Log: **`Lockdown session OK`** / **`UniqueDeviceID …`** |
| Restore | Completes, device reboots |

**Fail** if second Hide still shows `broken pipe` **without** ever getting UniqueDeviceID after Pair with host.

**Fail** if log still shows `NSNetServicesErrorCode 48` — that is an obsolete Swift Bonjour build; reinstall current IPA.

---

## Windows (no Mac work)

Client may use **`KRATIUS.exe`** only to **install** IPA. On **27.2.1**, Hide must work **without** USB re-push after wireless pair. Re-push remains optional fallback.