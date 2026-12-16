# KratiusProc — Threat Model & Mitigations

Scope: the on-device "restore session" capability (the **Hidden** flow) that talks to
`lockdownd` over a loopback tunnel and may drive `MobileBackup2`, plus the **Screentime**
feature. This document is defensive: it describes the trust boundaries such a tool crosses,
what protects the platform today, and what mitigations exist or could be added.

> Boundary for this project: operations are limited to the device the app runs on, are
> user-initiated, and never perform destructive/anti-forensic wipes or bypass Screen Time,
> parental controls, or MDM.

---

## 1. System model

```
 ┌──────────────────────────── KratiusProc.app (sandboxed) ───────────────────────────┐
 │  SwiftUI UI ── LoopbackMonitor ── PairingStore ── MinimuxerBridge ── [minimuxer]     │
 └───────┬─────────────────────────────────────────────────────────────┬───────────────┘
         │ NEPacketTunnelProvider (LocalDevVPN / StosVPN)                │ dlsym
         ▼                                                               ▼
   utun interface ──► 10.7.0.1:62078 ──► lockdownd ──► services      Rust core (static lib)
                                              │
                            ┌─────────────────┼───────────────────┐
                            ▼                 ▼                   ▼
                     com.apple.mobilebackup2  installation_proxy  com.apple.* (gated)
```

- **LocalDevVPN / StosVPN**: raises a `utun` and routes to `10.7.0.1:62078` so the
  sandboxed app can reach the device's *own* `lockdownd` as if it were an external host.
- **minimuxer** (Rust, orig. SideStore): implements usbmuxd / lockdownd / MobileDevice
  framing + heartbeat so the app can open lockdown services over that loopback.
- **Pairing**: a `.mobiledevicepairing` record created via Developer Mode + passcode trust.
- **MobileBackup2**: Finder/iTunes restore protocol; **domain-scoped**, not arbitrary
  system write.

### Assets
- Device user data (app containers, keychain, preferences).
- Screen Time / parental-control configuration and usage records.
- MDM enrollment state, supervision, configuration profiles.
- Pairing records and host trust relationships.
- The user's expectation that device state is not silently altered.

### Actors
- **Device owner / user** (legitimate operator of this tool on their own device).
- **Malicious sideloader** (someone with brief physical/USB or app-install access).
- **Curious/minor user** seeking to evade parental controls or MDM.
- **Forensic / anti-forensic** operator (data preservation vs. destruction).

### Trust boundaries crossed
1. Sandboxed app → device-management channel (`lockdownd`). Anchor = pairing record + Developer Mode + loopback VPN, **not** the app sandbox.
2. App → `MobileBackup2` restore. Anchor = trusted host + valid, format-correct, (ideally encrypted) backup.
3. App → Screen Time / MDM data. Anchor = entitlement-gated protected containers.

---

## 2. Existing mitigations (platform, as shipped)

| Control | What it stops |
|---|---|
| App sandbox + no direct usbmuxd/lockdownd socket | Blind access to device-management ports from an unprivileged app |
| NetworkExtension entitlement + user **Allow** + config profile | Silent VPN/loopback creation |
| Local Network prompt | Undetected local probing |
| Developer Mode gate (Settings toggle, passcode, reboot) | Casual self-pairing; disallowed on supervised/MDM devices |
| Pairing trust (passcode approval, device-bound records, revocable) | Reuse of a pairing record off-device |
| Supervision / MDM (restrict developer mode, VPN, pairing, restore) | Managed-device circumvention |
| MobileBackup2 host trust + encrypted-backup password/key | Unauthorized restores |
| Protected/system backup domains + entitlement gating | Generic backup tools writing sensitive stores |
| Screen Time data behind entitlements/protected containers | Backup-domain exfiltration/tamper |
| Code signing + entitlement validation + notarization + App Store policy | Shipping private entitlements in a signed app |

---

## 3. Residual risk (what the described stack can still reach)

- Reading/altering **app-container** data via targeted restores when a valid pairing + tunnel exist.
- Enumerating installed apps (`installation_proxy`) and some unprotected preference domains.
- Detecting/observing that a loopback tunnel exists and that `lockdownd` is reachable.
- If Developer Mode + self-pairing are available and unsupervised: obtaining a pairing record that unlocks the above during the session.

These are bounded by the domain allowlist and protected-store gating; they are **not** full OS control and not Screen Time/MDM modification through normal backup domains.

---

## 4. Mitigations that could exist (proposed, defensive)

**Platform hardening**
- Hardware-backed (Secure Enclave) pairing so a usable record cannot be minted on-device by an app.
- Deny on-device self-pairing; require a cable-attached authenticated host or explicit per-session confirmation.
- Bind Developer Mode to supervision/parental approval; auto-expire after inactivity.
- Detect loopback tunnels terminating at `10.7.0.1:62078` and reject `lockdownd` sessions originating from them.
- Per-session trust prompts, rate limiting, and anomaly logging (pairing with no host, repeated restore attempts).
- Scope MobileBackup2 to non-sensitive domains; require encrypted backup + host identity for any restore.
- Hard-deny restore on supervised devices while Screen Time restrictions are active.

**Tool-builder guardrails (this project)**
- Require explicit user confirmation for every session; never run silently.
- Show exactly which service/domain will be touched before acting.
- Refuse destructive/anti-forensic operations and any Screen Time/MDM domain.
- Keep an in-app session log; make actions reversible where possible.
- Pin a review boundary: pairing file and tunnel must be visibly user-supplied.

**Detection & audit**
- Flag a `utun` interface that is looped to `10.7.0.1`/`62078` (app-side and MDM-side telemetry).
- Watch for `minimuxer`/usbmuxd handshakes from localhost on managed devices.
- Correlate Developer Mode enablement with VPN activation and lockdownd service opens.

---

## 5. Out of scope / explicitly not implemented
- Automated wiping/clearing of device or app data ("hidden" as anti-forensics).
- Bypassing Screen Time, parental controls, or MDM.
- Operating on a device the user does not own/control.
- Silent or background operation without user confirmation.
