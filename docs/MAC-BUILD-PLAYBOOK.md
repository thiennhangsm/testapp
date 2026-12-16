# Mac build playbook — ship `KratiusProc.ipa` (12e)

**Mac’s job in one sentence:** Take the current KratiusProc tree (12e loopback + session fixes), rebuild **`libminimuxer.a`** for iOS, archive/sign the app, and deliver **`KratiusProc.ipa`** to sideload.

Mac does **not** do USB pairing, VPN, or restore. **Windows** does USB prep; the **iPhone** does VPN + **Start**.

---

## Before you start

Sync the **same project** from PC to Mac (git, zip, Telegram folder). The tree must include:

| Check | Path |
|--------|------|
| Pipeline tag **12e** | `KratiusProc/BuildInfo.swift`, `KratiusProc/LockdownHost.swift` |
| Restore pipeline | `KratiusProc/RestoreSessionPipeline.swift`, `PairingPlistAudit.swift` |
| Rust core | `minimuxer-master/src/lib.rs`, `usbmux_loopback.rs` |
| FFI | `Minimuxer/minimuxer.h` (`minimuxer_pairing_status`, `minimuxer_get_device_udid`, …) |

Do **not** build from an old Mac-only clone that still does **RSD / `192.168.x`** as the primary restore path.

**This repo layout** (Mac build root):

```text
KratiusProc-build-mac/          # or your clone name
├── KratiusProc.xcodeproj
├── KratiusProc/                  # Swift sources
├── minimuxer-master/
├── Minimuxer/libminimuxer.a      # overwritten each Rust build
└── docs/
```

---

## Step 1 — Install Mac build tools (once)

```bash
# Xcode from App Store, then:
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer

# Rust iOS target
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
rustup target add aarch64-apple-ios
```

If `cargo build` complains about the SDK:

```bash
export SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path)
```

---

## Step 2 — Rebuild minimuxer (required after every Rust change)

```bash
cd /path/to/KratiusProc-build-mac/minimuxer-master

export SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path)
cargo build --release --target aarch64-apple-ios \
  --target-dir /path/to/KratiusProc-build-mac/minimuxer-ios-target

cp ../minimuxer-ios-target/aarch64-apple-ios/release/libminimuxer.a ../Minimuxer/libminimuxer.a
ls -lh ../Minimuxer/libminimuxer.a
```

**Sanity check** (wrong tree or stale `.a` if these miss):

```bash
strings ../Minimuxer/libminimuxer.a | grep "loopback session not accepted"
strings ../Minimuxer/libminimuxer.a | grep "minimuxer_get_udid"
```

Both must match. If either is missing, Xcode is linking a stale or wrong `libminimuxer.a`.

---

## Step 3 — Build the IPA

1. Open **`KratiusProc.xcodeproj`**.
2. **Product → Clean Build Folder** (⇧⌘K).
3. Archive for **real device** (`iphoneos`, `arm64`) with your normal signing (dev cert, `ldid`, TrollStore, etc.). See also `docs/MINIMUXER_SETUP.md`.

**Unsigned CI-style build** (no signing):

```bash
cd /path/to/KratiusProc-build-mac

xcodebuild \
  -project KratiusProc.xcodeproj \
  -target KratiusProc \
  -configuration Release \
  -sdk iphoneos \
  CONFIGURATION_BUILD_DIR="$PWD/build-ci" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  build
```

**Package IPA:**

```bash
rm -rf dist-ci && mkdir -p dist-ci/Payload
cp -R build-ci/KratiusProc.app dist-ci/Payload/
cd dist-ci && zip -qr KratiusProc.ipa Payload && ls -lh KratiusProc.ipa
```

Output: **`dist-ci/KratiusProc.ipa`** — copy to Windows (`Hidden3.0\Data\KratiusProc.ipa`) or Sideloadly.

---

## Step 4 — Smoke-test on a real iPhone

Install the **new** IPA on a test phone. **VPN ON**. Pairing file may already be in Documents from Windows KRATIUS; Mac does not need USB for this test unless the file is missing.

| Must see | Must **not** rely on |
|----------|----------------------|
| `KratiusProc restore pipeline loopback-usbmux-mb2-2025-12e` | Old tag `12d` only / `loopback-mb2-2025-12` |
| `Lockdownd probe: 10.7.0.1:62078 open` | Restore **only** on `10.7.1.1` as lockdownd target |
| `Lockdown loopback host: 10.7.0.1` | `Lockdown loopback host: 10.7.1.1` as MB2 peer |
| `Tunnel active (utun3: 10.7.1.1)` | (utun local is OK — not lockdownd) |
| `Lockdown UniqueDeviceID OK` before backup/restore | `minimuxer READY` then **immediate** MB2 fail |
| After trust: `Lockdown session udid_match=true` or restore progress | `Lockdown did not return UniqueDeviceID` then restore still runs |
| `minimuxer READY` → session gate → MB2 progress | Primary path `RSD on [192.168` / `device not found` |

---

## What Mac does **not** do

| Task | Who |
|------|-----|
| Export `pairingfile.mobiledevicepairing` | Windows KRATIUS / iPASide USB |
| USB trust / merged RP + lockdown | Windows (`%LocalAppData%\iDeviceProHidden\runtime\`) |
| LocalDevVPN | iPhone |
| Tap **Start**, **Other Devices** | iPhone |
| Classic USB `idevicebackup2` only (no app) | Windows Hidden package (different flow) |

See **`docs/IDEVICEPRO-KRATIUS-RUNTIME.md`** and **`docs/KRATIUS-REEXPORT-CHECKLIST.md`**.

---

## Handoff after Mac build

1. **Mac:** Ship **`KratiusProc.ipa`** (12e + fresh `libminimuxer.a`).
2. **Windows:** USB SETUP if needed → pairing in app → optional copy IPA into KRATIUS `Data\`.
3. **iPhone:** Install **new** IPA → **VPN ON** → **Start** → approve **Other Devices** if asked → restore.

---

## If restore behavior does not change after a Mac build

- `libminimuxer.a` timestamp not updated, or no **Clean Build** before archive.
- `LockdownHost.swift` / `BuildInfo.swift` not in Xcode target **Compile Sources**.
- Phone still on an **old sideloaded IPA** (confirm **12e** in log on Start).
- Phone still on **12d** (wrong lockdownd host `10.7.1.1`) — install **12e**.

---

## Related docs

- **`docs/MAC-RESTORE-FIX.md`** — why loopback restore replaced RSD-first builds  
- **`docs/IOS-26-LOCKDOWN-MB2-BLOCKED.md`** — `10.7.0.1` vs utun `10.7.1.1`  
- **`.github/workflows/build-ios.yml`** — reference CI steps for unsigned IPA  