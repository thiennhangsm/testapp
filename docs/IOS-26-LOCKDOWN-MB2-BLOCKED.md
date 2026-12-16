# iOS 26.x — loopback lockdownd / MobileBackup2

## What is blocked

On **iOS 26.4+**, **on-device self-pair** to loopback lockdownd (`10.7.0.1:62078` over LocalDevVPN) is often **blocked**. The reliable path is **USB pairing on PC** → **merged** `pairingfile.mobiledevicepairing` → VPN → restore.

## VPN vs lockdown peer

LocalDevVPN usually exposes:

- **Peer** (lockdownd): **`10.7.0.1:62078`** — this is what MobileBackup2 must dial.
- **Utun local** on the phone: often **`10.7.1.1`** on `utun*` — **not** lockdownd; connecting here gives **broken pipe** / timeout.

**12d** mistakenly preferred the utun local IP; **12e** probes **`10.7.0.1` first** and normalizes `10.7.1.x` → **`10.7.0.1`** in Rust usbmux + restore.

## “Keys present” but restore times out

If logs show **`loaded: lockdown=true rp=true`** (or Swift **`Pairing:`** with both true) but every path **times out** with **pairing plist is not accepted on loopback**:

- VPN is likely fine.
- The plist is probably **wrong UDID**, **RP-only**, or **PC lockdown without iPASide merge** — not fixed by **Retry Start** alone.

See **`docs/KRATIUS-REEXPORT-CHECKLIST.md`**.

## Pipeline tags

| Tag | Notes |
|-----|--------|
| `loopback-mb2-2025-12` | Direct TCP MB2 only |
| `loopback-usbmux-mb2-2025-12` | Adds localhost usbmux |
| `loopback-usbmux-mb2-2025-12d` | (bug) dialed utun local `10.7.1.1` for lockdownd |
| **`loopback-usbmux-mb2-2025-12e`** | Lockdownd peer `10.7.0.1` + UDID audit logs |