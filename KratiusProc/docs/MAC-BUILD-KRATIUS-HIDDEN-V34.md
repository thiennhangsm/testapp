# Mac build — Kratius Hidden V3.4

Ship **`KratiusHidden.ipa`** with tier policy: **iOS 27.2+** = production Hide; **26.x–27.1.x** = legacy best-effort banner + Windows USB re-push.

Pipeline tag: `ios26-27-hidden-mb2-2025-12` (unchanged).

---

## Prerequisites

- Xcode + `rustup target add aarch64-apple-ios`
- This tree: `KratiusProc-build-mac/`

New in V3.4:

| File | Role |
|------|------|
| `KratiusProc/IOSVersionPolicy.swift` | 27.2+ gate vs legacy banner |
| `KratiusProc/BuildInfo.swift` | `releaseVersion = V3.4`, Windows tool strings |
| `KratiusProc/ContentView.swift` | Legacy UI + Re-push copy (no “KRATIUS USB SETUP”) |

---

## 1 — Rebuild `libminimuxer.a`

```bash
cd /path/to/KratiusProc-build-mac/minimuxer-master
export SDKROOT=$(xcrun --sdk iphoneos --show-sdk-path)
cargo build --release --target aarch64-apple-ios \
  --target-dir /path/to/KratiusProc-build-mac/minimuxer-ios-target
cp ../minimuxer-ios-target/aarch64-apple-ios/release/libminimuxer.a ../Minimuxer/libminimuxer.a
strings ../Minimuxer/libminimuxer.a | grep "Kratius Hidden"
strings ../Minimuxer/libminimuxer.a | grep "ios26-27-hidden-mb2-2025-12"
strings ../Minimuxer/libminimuxer.a | grep pairable_mdns
```

Autopair host label must remain **`Kratius Hidden`** in `minimuxer-master/src/lib.rs`.

---

## 2 — Xcode / CLI archive

1. Add **`IOSVersionPolicy.swift`** to target **KratiusProc** (if not already in `project.pbxproj`).
2. **Product → Archive** (or CLI below).

```bash
cd /path/to/KratiusProc-build-mac
xcodebuild -project KratiusProc.xcodeproj -target KratiusProc \
  -configuration Release -sdk iphoneos \
  CONFIGURATION_BUILD_DIR="$PWD/build-ci" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

---

## 3 — Sign IPA (TrollStore / ldid)

```bash
rm -rf dist-ci && mkdir -p dist-ci/Payload
cp -R build-ci/KratiusProc.app dist-ci/Payload/
./scripts/sign-ipa-entitlements.sh
cd dist-ci && zip -qr KratiusHidden.ipa Payload
```

Upload **`dist-ci/KratiusHidden.ipa`** to kratius.com.

---

## Release gate (27.2+ device)

On a **27.2+** iPhone with VPN on:

1. Tap **Hide** → allow Local Network.
2. Log: **`Bonjour published OK (core mDNS)`** (not `NSNetServicesErrorCode 48`).
3. **Settings → Developer Mode → Pair with host → Kratius Hidden** → PIN in app.
4. Log must show **`Lockdown session OK`** / **`Lockdown UniqueDeviceID OK`** before MobileBackup2 restore.

5. Device reboots after restore.

Full acceptance table: `MAC-FIX-27.2-HIDE-FLOW.md`.

Do **not** use 26.7.x as the only sign-off for Hide.

---

## Windows pairing (V3.4)

PC build: `Hidden3.0\bin\Release\net8.0-windows\KRATIUS.exe`

- **Re-push USB pairing** (no Apple ID).
- Status: `Export health: lockdown=True has_rppairing=True udid_match=True`
- On 26.x, repair text explains re-push fixes **delivery**, not loopback SSL on legacy iOS.

Mac does not run USB pairing; Windows pushes; iPhone runs VPN + Hide.

---

## Legacy iOS 26.x UX (Mac app behavior)

On **&lt; iOS 27.2** the app must not trap users in **delete → Windows re-push → broken pipe**:

| Behavior | Legacy (&lt; 27.2) | Production (27.2+) |
|----------|-------------------|---------------------|
| `minimuxer_start` code **10** | Wait / USB re-push messaging | Retry while trust pending |
| `minimuxer_start` code **11** | **Return immediately** — no RPPairing retry loop | May fall back to RPPairing / Pair with host |
| StartSession **broken pipe** with complete export (`lockdown`+`RP`+`UDID`) | **Fail once**, **keep** plist, set `legacyLoopbackBlocked` | Delete bad import / wireless repair |
| Further **Hide** taps | One-line skip (fingerprint = file size + UDID tail; not mtime) | Full pipeline |

Implementation: `IOSVersionPolicy.swift`, `ContentView.noteLegacyLoopbackOsLimit`, `PairingPlistAudit.appearsCompleteMergedExport`, `RestoreSessionPipeline.startMinimuxerCore` (no code-11 retry on legacy).

**QA:** 26.7.3 → install + VPN + banner only. **27.2+** → log must show `Lockdown UniqueDeviceID OK` before MB2.