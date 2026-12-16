# iDevicePro Hidden runtime vs KratiusProc restore

This doc ties the **Windows** “Hidden” / iDevicePro bundle to **KRATIUS USB pairing** and the **phone** KratiusProc restore path. They share one PC runtime; they do **not** share the same restore pipeline.

## What `iDevicePro Hidden Account 27x Tool V1.0.exe` is

| Property | Detail |
|----------|--------|
| Packaging | ~187 MB **.NET 8** single-file **WPF** app (native apphost + embedded managed DLL). |
| First run | `iDeviceProHidden.Services.RuntimeBootstrapper` unpacks **`iDeviceProHidden.runtime.zip`** to `%LocalAppData%\iDeviceProHidden\runtime\` and marks ready with **`runtime\.ready`**. |
| “27x” | Product branding for **iOS 27.x** in strings — not a separate wire protocol. |

### Unpacked engine (the real work)

```
%LocalAppData%\iDeviceProHidden\runtime\
├── device-tools\ref\libimobiledevice\   # idevicepair, ideviceinfo, idevicebackup2, iproxy, …
└── engine\
    ├── python\                            # embedded Python + pymobiledevice3
    └── iPASide.Engine\                    # V-Tool / iPASide pairing, GSA, sideload helpers
```

The EXE is a **thin shell** over that tree — not “magic in the apphost.”

### What Hidden Account adds (vs plain pairing)

Closed-source C# UI (inner DLL embedded in single-file). From the bundle, it layers **activation / iCloud–style** flows on top of the same stack:

- `ideviceactivation.exe`, libideviceactivation, pymobiledevice3 `activation` / `mobile_activation`
- iPASide `gsa.py` (Apple ID / GSA-style auth)

That is a **different product goal** from KratiusProc **loopback VPN + minimuxer + MobileBackup2 on `10.7.0.1`**.

## How KRATIUS uses the same runtime

**Hidden3.0 / KRATIUS** on PC already resolves:

`%LocalAppData%\iDeviceProHidden\runtime\`

USB SETUP / merged pairing runs:

- `engine\python\python.exe` + **iPASide.Engine** (`pairing.py` merge: lockdown + Remote Pairing in one plist)
- Optional helper: `Data\kratius_ipaside_pairing.py` (documented as same pipeline as V-Tool Hidden Pro)

So:

1. **Run iDevicePro once** (or any tool that unpacks that runtime) so **`runtime\.ready`** exists.
2. **KRATIUS → KratiusProc USB SETUP** produces **`pairingfile.mobiledevicepairing`** and pushes to the app Documents.
3. On the phone: **LocalDevVPN** + **KratiusProc 12e** → lockdownd peer **`10.7.0.1`**, not utun **`10.7.1.1`**.

iDevicePro does **not** implement step 3.

## Reuse matrix

| From iDevicePro / runtime | Helps KratiusProc one-click restore? |
|---------------------------|--------------------------------------|
| Merged `pairingfile.mobiledevicepairing` (iPASide export) | **Yes** — same as KRATIUS USB SETUP |
| USB trust (`idevicepair` / usbmux) | **Yes** |
| pymobiledevice3 RP merge (KRATIUS fallback) | **Yes** if documented in KRATIUS |
| Hidden iCloud / activation flows | **No** — won’t fix MB2 or missing `UniqueDeviceID` on loopback |
| On-device loopback restore | **No** — only in **12e IPA** |

## Practical checklist

1. Keep **`%LocalAppData%\iDeviceProHidden\runtime\`** (with **`.ready`**).
2. **KRATIUS USB SETUP** (or equivalent iPASide export from the same runtime) → log **`udid_match=True`**, **`has_rppairing=True`**, **`lockdown=True`**.
3. Phone: one merged plist in Files → KratiusProc; install **`dist-ci/KratiusProc.ipa` (12e)**.
4. Start: **`Lockdown loopback host: 10.7.0.1`**, then **`Lockdown session udid_match=true`** or restore progress.

See **`docs/KRATIUS-REEXPORT-CHECKLIST.md`** and **`docs/IOS-26-LOCKDOWN-MB2-BLOCKED.md`**.

## Reverse-engineering a Hidden Account button

Orchestration lives in **`iDevicePro Hidden Account 27x Tool V1.0.dll`** (embedded in the single-file EXE). To map one UI action to CLI:

1. Run the action once.
2. Capture **Process Monitor** or task manager command lines for  
   `%LocalAppData%\iDeviceProHidden\runtime\engine\python\python.exe` or  
   `device-tools\...\ideviceactivation.exe`.

Paste that log if you want it mapped to pymobiledevice3 / iPASide — useful for **pairing-only** improvements to KRATIUS, not for activation bypass.

## Security

“Hidden account” / activation tooling touches **Apple activation and iCloud identity**. Use only on devices you own. Treat Telegram-distributed binaries as **untrusted** (large self-extracting packer).