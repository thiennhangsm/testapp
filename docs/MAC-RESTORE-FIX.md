# Mac: fix MobileBackup2 restore (`RPPairing / RSD` / `device not found`)

**→ Step-by-step Mac build:** [`docs/MAC-BUILD-PLAYBOOK.md`](MAC-BUILD-PLAYBOOK.md) (rebuild `libminimuxer.a` → IPA → 12e smoke-test).

This guide is for whoever builds **KratiusProc.ipa** on macOS. End users with a good pairing file and VPN **do not** need to redo USB pairing—they need an IPA that restores over **loopback lockdownd**, not the old **RSD + LAN Wi‑Fi** path.

---

## Symptom (old IPA)

On device, Start succeeds through minimuxer READY, then restore fails:

```text
Wi-Fi address for RPPairing: 192.168.x.x
Restore failed: MobileBackup2 could not connect. RSD on [192.168.x.x, 10.7.0.1]: device not found
  (older builds said: RPPairing / RSD MobileBackup2 connect failed on [...])
Wireless Lockdown optional step: no pairing loaded; start minimuxer first
```

The old app may also suggest **`pairingfile.lockdown.mobiledevicepairing`** — ignore that for VPN loopback restore; users should keep the merged USB export. See `docs/RESTORE-STILL-FAILS-READ-THIS.md`.

Typical context:

- LocalDevVPN / StosVPN shows **`utun3: 10.7.1.1`** (not always `10.7.0.1`).
- `pairingfile.mobiledevicepairing` is present (~9 KB, includes Remote Pairing keys from Windows KRATIUS USB setup).

**Cause:** The sideloaded binary used an **RSD / Wi‑Fi** MobileBackup2 connector and a **single** loopback IP (`10.7.0.1`). Restore must talk to lockdownd on **`10.7.x.x:62078`** through the VPN tunnel.

**Fix:** Rebuild **`libminimuxer.a`** from `minimuxer-master` in this tree and archive the **Swift app** that includes the loopback host + restore pipeline changes below. Ship the new IPA via Sideloadly / TrollStore / your usual channel.

---

## What changed in this repo (must be in the Mac build)

| Area | Files |
|------|--------|
| Rust – multi-host MB2 + Wi‑Fi lockdown | `minimuxer-master/src/lib.rs` (`connect_mb2`, `lockdown_loopback_hosts`, `minimuxer_set_lockdown_host`, `enable_wireless_lockdown` tries several hosts) |
| Swift – pick tunnel IP | `KratiusProc/LockdownHost.swift`, `LoopbackMonitor.swift` (probes `10.7.0.1`, `10.7.1.1`, `10.7.1.2`) |
| Swift – restore pipeline | `RestoreSessionPipeline.swift` (`lockdownHost` on start, wireless lockdown on same thread, `runMobileBackup2Restore`) |
| Swift – UI | `ContentView.swift`, `HiddenView.swift` |
| Xcode project | `KratiusProc.xcodeproj` includes `LockdownHost.swift` |
| FFI header | `Minimuxer/minimuxer.h` – `minimuxer_set_lockdown_host` |

After a correct build, the in-app log should show lines like:

```text
KratiusProc restore pipeline loopback-usbmux-mb2-2025-12e; core: minimuxer-idevice … loopback-usbmux-mb2-2025-12e
Lockdownd probe: 10.7.0.1:62078 open, …
Lockdown loopback host: 10.7.0.1
Tunnel active (utun3: 10.7.1.1)
Restore using loopback host 10.7.0.1 (stay on Wi‑Fi, VPN on)
```

It should **not** show `RPPairing`, `RSD on [192.168`, or `Wi-Fi address for RPPairing`.

---

## Prerequisites on the Mac

1. **Xcode** (current enough for your iOS SDK target).
2. **Rust** via [rustup](https://rustup.rs):

   ```bash
   curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
   rustup target add aarch64-apple-ios
   ```

3. Copy the **same** `KratiusProc` folder from Windows (Telegram / git)—do not build from an old Mac-only clone missing the files above.

Project root for commands below:

```text
KratiusProc/KratiusProc/     ← contains KratiusProc.xcodeproj, minimuxer-master/, Minimuxer/
```

---

## Step 1 – Build and install `libminimuxer.a`

```bash
cd minimuxer-master
cargo build --release --target aarch64-apple-ios
```

Copy the static library into the Xcode tree:

```bash
cp target/aarch64-apple-ios/release/libminimuxer.a ../Minimuxer/libminimuxer.a
```

**Sanity check** (optional)—new Rust should mention loopback hosts in the archive:

```bash
strings ../Minimuxer/libminimuxer.a | grep -F "loopback hosts" || echo "WARN: old lib or wrong source tree"
strings ../Minimuxer/libminimuxer.a | grep -F "minimuxer_set_lockdown_host" || echo "WARN: missing set_lockdown_host"
```

You should see `loopback hosts` in the error path used by `connect_mb2`.

Xcode is already set to force-load this archive (`OTHER_LDFLAGS` → `-force_load $(SRCROOT)/Minimuxer/libminimuxer.a`). No linker change needed if you only replace the `.a`.

---

## Step 2 – Build the iOS app (device, arm64)

Open **`KratiusProc.xcodeproj`** in Xcode, or use the CLI:

```bash
cd ..   # KratiusProc/KratiusProc (parent of .xcodeproj)
xcodebuild \
  -scheme KratiusProc \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

For your distribution pipeline, use your normal **signing / entitlements** (`KratiusProc.entitlements`, `ldid`, TrollStore, etc.). See `docs/MINIMUXER_SETUP.md` §5.

**Archive / IPA** (example—adjust team and export method):

```bash
xcodebuild archive \
  -scheme KratiusProc \
  -configuration Release \
  -sdk iphoneos \
  -archivePath build/KratiusProc.xcarchive \
  CODE_SIGN_IDENTITY="Apple Development" \
  DEVELOPMENT_TEAM=YOUR_TEAM_ID

# Then export .ipa via Xcode Organizer or xcodebuild -exportArchive ...
```

Deliver **`KratiusProc.ipa`** to Windows users for Sideloadly, or install directly on test devices.

---

## Step 3 – Verify on a real device (before wide release)

1. **USB pairing already done** on Windows (KRATIUS → pairing pushed to app Documents). No need to repeat unless the user deleted the pairing file.
2. Install **LocalDevVPN** or **StosVPN**; turn VPN **ON**.
3. Install the **new** KratiusProc IPA.
4. **Developer Mode** ON; approve **Other Devices** if prompted.
5. Tap **Start** (one-click flow).

**Pass criteria**

| Check | Expected |
|--------|----------|
| Tunnel | `Tunnel active (utun*: 10.7.x.x)` |
| Host | `Lockdown loopback host: 10.7.x.x` (often **10.7.1.1**) |
| Core | `minimuxer READY` |
| Wireless | `Wireless Lockdown … enabled` **or** a short optional warning—not `no pairing loaded` every time |
| Restore | `Restore using loopback host 10.7.x.x` then progress / success (device may reboot) |

**Fail criteria (still old build)**

- Any log line containing **`RPPairing / RSD`** or **`Wi-Fi address for RPPairing`**
- Restore only mentions **`192.168.x.x`** and **`10.7.0.1`** but VPN is **`10.7.1.1`**

---

## Troubleshooting

### `cargo build` fails on Mac

- Run `xcode-select -p`; should point to Xcode.app.
- If `ring` / SDK errors appear: `export SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path)` then retry `cargo build`.

### App builds but restore unchanged

- Confirm **`libminimuxer.a` timestamp** updated and Xcode **Clean Build Folder** (⇧⌘K) before archive.
- Confirm **`LockdownHost.swift`** is in the target’s **Compile Sources** in Xcode.

### Restore: `MobileBackup2 connect failed` (loopback hosts)

- VPN must stay **ON** during the whole restore; keep KratiusProc **foreground**.
- Wi‑Fi can stay ON; loopback does not require RSD to the LAN IP.
- Re-import pairing from PC if `public_key` / `private_key` missing (iOS 26+).

### `minimuxer_restore_backup not linked`

- `Minimuxer/libminimuxer.a` missing or stub build; repeat Step 1 and force_load in project settings.

---

## Windows ↔ Mac handoff

| Role | Action |
|------|--------|
| **Windows** | KRATIUS USB setup → `pairingfile.mobiledevicepairing` with `has_rppairing: true` → push to app Documents. |
| **Mac** | Build IPA from **this** repo (Steps 1–2) and ship to users. |
| **Device** | Import not required if pairing already in Documents; only **install new IPA** + VPN + Start. |

---

## Related docs

- `docs/MINIMUXER_SETUP.md` – linker, VPN, pairing overview  
- `Minimuxer/README.txt` – where to drop `libminimuxer.a`  
- Windows: `Hidden Tool Windows\Hidden3.0\Data\KRATIUSPROC-SETUP.txt` (USB pairing)

---

*Last updated for loopback restore fix (10.7.1.1 tunnel, MB2 via `connect_mb2`, Swift `LockdownHost` + `RestoreSessionPipeline`).*