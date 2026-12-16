# KRATIUS USB SETUP — re-export checklist (iOS 26.7 loopback restore)

**Nexa-style self-pair first?** See **`NEXA-PARALLEL-WORKFLOW.md`** (video flow = no PC plist until self-pair fails).

Use this when the phone shows **`lockdown=true rp=true`** but restore still times out (**pairing plist not accepted on loopback**). That usually means the file on the phone is **not a full iPASide / V-Tool merge for this device’s UDID**, not “VPN is down.”

## Phone — Files (KratiusProc)

1. Keep **only** `pairingfile.mobiledevicepairing` (~9–10 KB merged export).
2. **Delete** `pairingfile.lockdown.mobiledevicepairing` if it exists (sidecar confuses imports; use one merged file).
3. Do **not** replace the merged file with pymobiledevice3 **RP-only** or **lockdown-only** exports.

## PC — full KRATIUS USB SETUP (this iPhone)

Requirements:

- **`%LocalAppData%\iDeviceProHidden\runtime\`** unpacked (run **iDevicePro** or KRATIUS once; file **`runtime\.ready`** must exist). Same engine as V-Tool / iPASide — see **`docs/IDEVICEPRO-KRATIUS-RUNTIME.md`**.
- **USB** cable, phone **unlocked**, **Trust This Computer**.
- **KratiusProc** installed on the phone so the tool can push into app Documents.
- **iPASide merge** path (V-Tool runtime), **not** `pymobiledevice3 save-pair-record --remotepairing` alone.

Steps:

1. Run **KRATIUS.exe** → **KratiusProc USB SETUP** (complete run; wait for push).
2. Confirm the log includes:
   - `Merged lockdown + Remote Pairing plist exported (V-Tool / iPASide pipeline).`
   - **`Export health: … lockdown=True has_rppairing=True udid_match=True (device …)`**
3. If you **do not** see `Export health:` — rebuild **KRATIUS.exe** from the tree that includes the health line, then re-run USB SETUP.

### Export health — how to read it

| Field | Required for loopback restore |
|--------|------------------------------|
| `lockdown=True` | Classic lockdown keys (HostCertificate, HostID, RootCertificate, …) |
| `has_rppairing=True` | RP keys (`public_key`, `private_key`, `identifier`, …) in the **same** plist |
| `udid_match=True` | Plist `UDID` equals the USB-connected device’s UDID |

**Bad signs:**

- `udid_match=False` → re-trust USB, re-run full USB SETUP; do not copy an old plist from another phone.
- `has_rppairing=True` but `lockdown=False` → RP-only export; use iPASide merge, not RP-only tools.
- `lockdown=True` but `has_rppairing=False` → PC lockdown-only; not enough for iOS 26.4+ loopback.

### Optional: validate plist on PC (PowerShell)

From the folder containing the exported `pairingfile.mobiledevicepairing`:

```powershell
.\Test-KratiusPairingExportHealth.ps1 -PairingPath .\pairingfile.mobiledevicepairing -DeviceUdid "<paste UDID from KRATIUS or ideviceinfo>"
```

Expect: `Export health: lockdown=True has_rppairing=True udid_match=True`.

## Phone — Start again (after push)

1. **LocalDevVPN / StosVPN ON** → **Start** (not “Pair over VPN” if you already have the merged file).
2. In the app log, look for:
   - `KratiusProc restore pipeline loopback-usbmux-mb2-2025-12e`
   - **`Pairing: lockdown=true rp=true udid_in_file=true udid=…XXXXXXXX udid_match=true`**
3. If `udid_match=false` → fix export on PC (steps above); **Retry Start will not fix a wrong UDID.**
4. **Other Devices often stays empty** when you only used USB export — that is normal on iOS 26.7. An empty list does **not** mean “wait and tap Continue”; it means **re-export on PC** if StartSession still fails.
5. Approve **Other Devices** only if a **KratiusProc / pairable-host** row appears (Bonjour / Pair over VPN path).

## Mac — IPA build

Ship **`loopback-usbmux-mb2-2025-12e`**: lockdownd peer **`10.7.0.1`** (not utun **`10.7.1.1`**), usbmux restore path, UDID audit logs. See `docs/IOS-26-LOCKDOWN-MB2-BLOCKED.md`.

## If it still fails after `udid_match=True`

Send:

1. PC: full **`Export health:`** line from KRATIUS.
2. Phone: **`Pairing:`** line at Start.
3. Phone: full **`Restore failed:`** line.

That separates **bad export** vs **iOS block** vs **needs newer IPA**.

## Ignore for this fix

- **RSD Wi‑Fi** / `device not found` on `192.168.x.x` — not the KratiusProc loopback path.
- **`EnableWifiDebugging failed`** — optional for loopback MB2 restore.