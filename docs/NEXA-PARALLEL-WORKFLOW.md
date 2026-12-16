# Nexa / UnlockNexa video workflow vs Kratius Hidden (iOS 27+)

Reference: community demos such as **“UnlockNexa Hide Tool — iOS 27.2–27.3”** (LocalDevVPN + minimuxer + prebuilt MobileBackup2 restore). **Kratius Hidden** (iOS **27+** deployment) uses the **same architecture**, not a different engine.

## Shared architecture

| Component | Role |
|-----------|------|
| **Windows sideloader** | Sign/install custom `.ipa` (Apple ID / AltServer-style or Sideloadly) |
| **LocalDevVPN** | `utun` e.g. **10.7.1.1**; lockdownd peer **10.7.0.1:62078** |
| **pairingfile.mobiledevicepairing** | Trust material for lockdownd SSL |
| **minimuxer** (Rust) | usbmux / lockdownd / MobileBackup2 over loopback |
| **Prebuilt backup** | Local MB2 restore (not server activation bypass) |

**KRATIUS / iDevicePro** on PC = USB pairing + iPASide merge (optional/required by iOS version).  
**KratiusProc.ipa** on phone = same loopback restore role as “Hide Account” apps in those videos.

## What the video proves vs what it does not

**Proves**

- VPN ON → self-pair or trust → **minimuxer READY** → **`UniqueDeviceID` / session OK** → **prebuilt restore**.

**Does not prove**

- Server-side Find My / Activation Lock removal (FMI stays ON).
- That a **PC-merged plist alone** skips on-phone trust on every build.
- That **26.7** shows the same **Other Devices** UI as **27.2 beta** in the video.

## Why Nexa videos often “work” while PC-plist users stall

Typical **video log**:

```text
No pairing record — starting iOS 27 self-pairing
→ Settings → Developer Mode → Other Devices (passcode)
→ minimuxer READY → restore
```

Typical **KRATIUS-first log**:

```text
Pairing record found (9711 bytes) from PC
→ StartSession fails (broken pipe / no UniqueDeviceID)
→ Other Devices empty on 26.7
```

Same stack; different **trust path**. Loopback still needs a pairing record **iOS accepts on the phone**. That may come from:

1. **On-device self-pair** (Nexa-style, when Apple shows Other Devices), or  
2. **USB iPASide merge + loopback acceptance** (common on 26.7+), sometimes after **Xcode → Devices** USB trust once.

Until **`Lockdown UniqueDeviceID OK`** (or `minimuxer_get_udid` non-empty), **neither Nexa nor KratiusProc** runs MB2 successfully.

## Product support matrix (one engine)

| iOS | Pairing strategy |
|-----|------------------|
| **26.0–26.6** | Self-pair may work; USB KRATIUS merge recommended if self-pair stalls |
| **26.7+** | **KRATIUS USB SETUP** merged plist + **Export health `udid_match=True`** often required |
| **27.x** | Same as video when **Other Devices** appears; try **self-pair-first** before PC push |

Version labels (“27x”, “V-Tool”) are **reseller branding**. KratiusProc target: **iOS 26.x–27.x**, same VPN + minimuxer + MB2 path; **10.7.0.1** lockdownd peer (**12e+**).

## Runbook A — Nexa-style self-pair (match video)

1. **Developer Mode** ON.  
2. Install **Kratius Hidden** IPA (iOS 27+).  
3. **Delete** old pairing: remove plist from **Files → KratiusProc** *or* in app tap **Delete pairing & self-pair (Nexa flow)**.  
4. **Do not** run KRATIUS USB push yet (optional: delete app data / reinstall for clean state).  
5. **LocalDevVPN** ON.  
6. **Start** → wait for **Pairing Needed** / self-pair.  
7. If **Other Devices** appears → passcode → approve.  
8. Log must show **`Lockdown UniqueDeviceID OK`** then restore.  
9. Post-restore: same class of warnings as hide tools (**Reset All Settings**, do not factory erase if FMI on server).

## Runbook B — 26.7+ USB merge (when self-pair UI missing)

1. **`%LocalAppData%\iDeviceProHidden\runtime\`** ready (see `IDEVICEPRO-KRATIUS-RUNTIME.md`).  
2. **KRATIUS → KratiusProc USB SETUP** → **`udid_match=True`**.  
3. VPN ON → **Start**.  
4. If StartSession still fails: fresh export, delete sidecar, optional **Mac Xcode → Window → Devices and Simulators** USB pair once, then **Retry Start**.  
5. See **`KRATIUS-REEXPORT-CHECKLIST.md`**.

## Mac vs Windows vs phone

| Who | Job |
|-----|-----|
| **Mac** | Build/sign **`KratiusProc.ipa`** (`MAC-BUILD-PLAYBOOK.md`) |
| **Windows** | Sideload, **KRATIUS USB SETUP**, iPASide runtime |
| **iPhone** | VPN, **Start**, trust UI, restore |

## Security / legal caveats (for end-user docs)

- Third-party sideloaders handle **Apple ID / 2FA** — treat as untrusted unless you control the build.  
- Local MB2 restore manipulates device state; wrong payload → data loss / boot issues.  
- **Activation Lock / FMI** remain on Apple’s servers; erase/restore can re-lock.  
- KratiusProc in restore role = same **local MB2** class as demos; not a server “unlock.”

## Related

- `IOS-26-LOCKDOWN-MB2-BLOCKED.md`  
- `KRATIUS-REEXPORT-CHECKLIST.md`  
- `IDEVICEPRO-KRATIUS-RUNTIME.md`