# Restore: `lockdown=true rp=true` but all paths timeout

## What your log means

You have the **loopback-usbmux-mb2-2025-12d** IPA and **minimuxer READY** with a **~9711 byte** `pairingfile.mobiledevicepairing`.

If restore still shows:

```text
loaded: lockdown=true rp=true
classic lockdown MB2 … timeout
RSD via remotepairing lockdown … timed out
RSD Wi‑Fi scan … device not found
```

then the plist is **loaded in memory** but **iOS lockdownd is not accepting it** over LocalDevVPN (`10.7.0.1:62078`). A raw TCP probe can succeed while the SSL/lockdown session never completes.

## Do this (pairing file)

1. **Delete** `pairingfile.lockdown.mobiledevicepairing` if you added it separately — keep **one** file only.
2. Re-export **`pairingfile.mobiledevicepairing`** with **KRATIUS / Hide Tool USB SETUP** (merged record with **`has_rppairing`** / RP keys **and** classic lockdown fields like **HostCertificate**, **UDID**).
3. Do **not** rely on pymobiledevice3-only:
   - `save-pair-record --remotepairing` alone → RP keys only → **loopback restore fails**
   - Classic `save-pair-record` without merge → often missing RP → core may start but restore fails on 26.7
4. Copy the **single** merged file to **Files → KratiusProc** again.
5. Install the latest **`dist-ci/KratiusProc.ipa`**, LocalDevVPN ON, **Start**.

## Optional (while phone on USB to PC)

With **Developer Mode** and **Trust** on Windows:

```powershell
pymobiledevice3 lockdown pair
pymobiledevice3 lockdown remotepairing --pair
```

Then run **KRATIUS / Hide Tool** prepare flow so the tool writes the **merged** plist into the app — not two separate files.

Enable **wireless debugging** on PC if your tool supports it, then retry restore on phone (helps the Wi‑Fi RSD fallback only).

## Success looks like

```text
minimuxer READY
Restore using loopback host 10.7.0.1 …
Restore completed successfully
```

(or long progress before reboot)

## Not fixed by

- More taps on **Pair over VPN**
- Replacing merged file with **lockdown-only** export
- Turning Wi‑Fi off (stay on Wi‑Fi; loopback uses VPN)