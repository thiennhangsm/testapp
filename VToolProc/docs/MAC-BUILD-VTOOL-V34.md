# Mac build â€” V-Tool V3.4

Ship **`VToolProc.ipa`** with tier policy: **iOS 27.2+** = production Hide; **26.xâ€“27.1.x** = legacy best-effort banner + Windows USB re-push.

Pipeline tag: `ios26-27-hidden-mb2-2025-12` (unchanged).

---

## Prerequisites

- Xcode + `rustup target add aarch64-apple-ios`
- This tree: `VToolProc-build-mac/`

New in V3.4:

| File | Role |
|------|------|
| `VToolProc/IOSVersionPolicy.swift` | 27.2+ gate vs legacy banner |
| `VToolProc/BuildInfo.swift` | `releaseVersion = V3.4`, Windows tool strings |
| `VToolProc/ContentView.swift` | Legacy UI + Re-push copy (no â€œKRATIUS USB SETUPâ€) |

---

## 1 â€” Rebuild `libminimuxer.a`

```bash
cd /path/to/VToolProc-build-mac/minimuxer-master
export SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path)
cargo build --release --target aarch64-apple-ios \
  --target-dir /path/to/VToolProc-build-mac/minimuxer-ios-target
cp ../minimuxer-ios-target/aarch64-apple-ios/release/libminimuxer.a ../Minimuxer/libminimuxer.a
strings ../Minimuxer/libminimuxer.a | grep "V-Tool"
strings ../Minimuxer/libminimuxer.a | grep "ios26-27-hidden-mb2-2025-12"
strings ../Minimuxer/libminimuxer.a | grep pairable_mdns
```

Autopair host label must remain **`V-Tool`** in `minimuxer-master/src/lib.rs`.

---

## 2 â€” Xcode / CLI archive

1. Add **`IOSVersionPolicy.swift`** to target **VToolProc** (if not already in `project.pbxproj`).
2. **Product â†’ Archive** (or CLI below).

```bash
cd /path/to/VToolProc-build-mac
xcodebuild -project VToolProc.xcodeproj -target VToolProc \
  -configuration Release -sdk iphoneos \
  CONFIGURATION_BUILD_DIR="$PWD/build-ci" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

---

## 3 â€” Sign IPA (TrollStore / ldid)

```bash
rm -rf dist-ci && mkdir -p dist-ci/Payload
cp -R build-ci/VToolProc.app dist-ci/Payload/
./scripts/sign-ipa-entitlements.sh
cd dist-ci && zip -qr VToolProc.ipa Payload
```

Upload **`dist-ci/VToolProc.ipa`** to vtool.

---

## Release gate (27.2+ device)

On a **27.2+** iPhone with VPN on:

1. Tap **Hide** â†’ allow Local Network.
2. Log: **`Bonjour published OK (core mDNS)`** (not `NSNetServicesErrorCode 48`).
3. **Settings â†’ Developer Mode â†’ Pair with host â†’ V-Tool** â†’ PIN in app.
4. Log must show **`Lockdown session OK`** / **`Lockdown UniqueDeviceID OK`** before MobileBackup2 restore.

5. Device reboots after restore.

Full acceptance table: `MAC-FIX-27.2-HIDE-FLOW.md`.

Do **not** use 26.7.x as the only sign-off for Hide.

---

## Windows pairing (V3.4)

PC build: `Hidden3.0\bin\Release\net8.0-windows\V-Tool.exe`

- **Re-push USB pairing** (no Apple ID).
- Status: `Export health: lockdown=True has_rppairing=True udid_match=True`
- On 26.x, repair text explains re-push fixes **delivery**, not loopback SSL on legacy iOS.

Mac does not run USB pairing; Windows pushes; iPhone runs VPN + Hide.

---

## Legacy iOS 26.x UX (Mac app behavior)

On **&lt; iOS 27.2** the app must not trap users in **delete â†’ Windows re-push â†’ broken pipe**:

| Behavior | Legacy (&lt; 27.2) | Production (27.2+) |
|----------|-------------------|---------------------|
| `minimuxer_start` code **10** | Wait / USB re-push messaging | Retry while trust pending |
| `minimuxer_start` code **11** | **Return immediately** â€” no RPPairing retry loop | May fall back to RPPairing / Pair with host |
| StartSession **broken pipe** with complete export (`lockdown`+`RP`+`UDID`) | **Fail once**, **keep** plist, set `legacyLoopbackBlocked` | Delete bad import / wireless repair |
| Further **Hide** taps | One-line skip (fingerprint = file size + UDID tail; not mtime) | Full pipeline |

Implementation: `IOSVersionPolicy.swift`, `ContentView.noteLegacyLoopbackOsLimit`, `PairingPlistAudit.appearsCompleteMergedExport`, `RestoreSessionPipeline.startMinimuxerCore` (no code-11 retry on legacy).

**QA:** 26.7.3 â†’ install + VPN + banner only. **27.2+** â†’ log must show `Lockdown UniqueDeviceID OK` before MB2.