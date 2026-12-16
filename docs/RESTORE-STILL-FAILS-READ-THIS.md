# Restore still fails: `RSD on [192.168…, 10.7.0.1]: device not found`

Use this if **minimuxer READY** and **9711-byte pairing** look fine but restore dies with **RSD** or **Wi‑Fi address for RPPairing**.

---

## You are still on the **old IPA** (not a pairing problem)

Your log shows **all** of these (old build):

| Old IPA sign | Your log |
|--------------|----------|
| `Wi-Fi address for RPPairing: 192.168.…` | Yes |
| `Restore failed: … RSD on [192.168.…, 10.7.0.1]` | Yes |
| `Tunnel active (utun3: **10.7.1.1**)` | Yes — VPN is **not** on `10.7.0.1` |
| Hint about `pairingfile.lockdown.mobiledevicepairing` | Yes |

The old app tries **Remote Pairing / RSD over LAN Wi‑Fi** plus fixed **`10.7.0.1`**. Your VPN endpoint is **`10.7.1.1`**, so that path often returns **device not found**. Changing pairing on the phone **does not** switch the restore code path.

A **fixed** build logs something like:

```text
KratiusProc restore pipeline loopback-mb2-2025-12; core: minimuxer-idevice …
Lockdown loopback host: 10.7.1.1
Restore using loopback host 10.7.1.1 (stay on Wi‑Fi, VPN on)
```

If you **never** see `loopback-mb2-2025-12` or `Restore using loopback host`, you have **not** installed the Mac rebuild yet.

---

## Do **not** follow the in-app lockdown-only pairing hint (for this failure)

The old error text says to copy **`pairingfile.lockdown.mobiledevicepairing`** (USB save-pair-record **without** remotepairing). That is for the **old RSD** stack.

You already have a **merged** file (~9711 bytes) with Remote Pairing keys from **KRATIUS USB SETUP**. Replacing it with lockdown-only usually **makes iOS 26+ worse**, not better.

**Keep** `Documents/pairingfile.mobiledevicepairing` as exported from Windows (`has_rppairing: true`).

---

## What actually fixes it

1. **Mac** builds a new IPA from this repo — see **`docs/MAC-RESTORE-FIX.md`** (rebuild `libminimuxer.a` + Xcode archive).
2. **Windows / user** installs that IPA (Sideloadly, etc.). **No** repeat USB setup unless the pairing file was deleted.
3. On device: **LocalDevVPN ON**, Wi‑Fi ON, KratiusProc **Start** — confirm the **new log lines** above.

---

## Optional checks (while waiting for new IPA)

These **will not** fix old RSD restore by themselves, but are good hygiene:

- Settings → Privacy & Security → **Developer Mode** → enable **wireless debugging** if shown.
- Stay on the same Wi‑Fi; keep VPN connected until restore finishes.
- Do not kill the app during restore.

---

## Wireless Lockdown: `no pairing loaded; start minimuxer first`

On the **old** IPA this is a known race (wireless step runs without `ACTIVE_PAIRING` on that thread). The **new** Swift pipeline enables wireless lockdown on the **same** thread right after start. Loopback restore should still work once you have the **loopback-mb2** build; wireless debug is optional for that path.

---

## Who does what

| Who | Task |
|-----|------|
| **Mac builder** | Follow `MAC-RESTORE-FIX.md`, ship **KratiusProc.ipa** |
| **You (device)** | Install new IPA, VPN on, Start — verify `loopback-mb2-2025-12` in log |
| **Windows KRATIUS** | Only re-run USB setup if pairing file missing or &lt; ~8 KB / no RP keys |

---

*Pairing OK + RSD error = wrong app binary, not wrong plist.*