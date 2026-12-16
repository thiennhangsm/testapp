# Minimuxer + LocalDevVPN integration (own-device, non-bypass)

This app already detects the pieces at runtime and exposes a C-ABI bridge via `dlsym`
(`MinimuxerBridge.swift`). This document explains how to actually link the Rust core so the
**Hidden** session can start. It describes the legitimate SideStore-style on-device flow
(pair with your own device, manage your own app data). It does **not** cover Screen Time /
MDM bypass or destructive wipes.

> The Swift bridge looks for these exported symbols on `RTLD_DEFAULT`:
> - `int32_t minimuxer_start(void)`
> - `void    minimuxer_stop(void)`
> - `const char *minimuxer_version(void)`
>
> Adapt `MinimuxerBridge.swift` if the crate's real FFI names differ.

---

## 1. Build the Rust core for iOS

minimuxer (https://github.com/SideStore/minimuxer) is a Rust library. You need an
iOS-capable Rust toolchain and a static library per architecture (arm64 device).

```bash
# toolchain + targets
rustup target add aarch64-apple-ios
rustup target add aarch64-apple-ios-sim

# build a static library (crate must be configured as a staticlib)
cargo build --release --target aarch64-apple-ios
# -> target/aarch64-apple-ios/release/libminimuxer.a
```

Create a shallow C header the app can see (`Minimuxer/minimuxer.h`):

```c
#ifndef MINIMUXER_BRIDGE_H
#define MINIMUXER_BRIDGE_H
#include <stdint.h>
int32_t minimuxer_start(void);
void    minimuxer_stop(void);
const char *minimuxer_version(void);
#endif
```

Because the bridge uses `dlsym(RTLD_DEFAULT, ...)`, the app compiles and runs **without**
the library (it will report "minimuxer not linked"). Linking the `.a` is what flips it on.

## 2. Link it into the app

In Xcode (or `project.pbxproj`):
1. Add `libminimuxer.a` to **Link Binary With Libraries** (Build Phases).
2. Add the folder that contains `minimuxer.h` to **Header Search Paths**.
3. If the crate uses a system C library surface, add the needed system libs (e.g. `-lc++`).
4. Build for a **real device** (`iphoneos`, arm64). Simulator `arm64-sim` needs its own lib.

For CLI builds the linker flags look like:

```bash
OTHER_LDFLAGS = ("-L$(SRCROOT)/Minimuxer", "-lminimuxer")
HEADER_SEARCH_PATHS = ("$(SRCROOT)/Minimuxer",)
```

## 3. Loopback tunnel (LocalDevVPN / StosVPN)

- Install **LocalDevVPN** and start it; it creates a `utun` that routes to `10.7.0.1:62078`
  (`lockdownd`).
- The app's **Hidden** screen probes `10.7.0.1:62078` (`LoopbackMonitor`) and reports
  whether the tunnel is up. If it's down, nothing else can proceed.
- This requires user consent for the VPN/local-network prompts. The app never creates a
  tunnel itself.

## 4. Pairing file (automatic self-pairing)

- Enable **Developer Mode** on the device (Settings → Privacy & Security → Developer Mode).
- Start **LocalDevVPN** (loopback to `10.7.0.1:62078`).
- Open the **Hidden** screen: the app calls `minimuxer_auto_pair` over lockdownd and writes
  `Documents/pairingfile.mobiledevicepairing` after you approve **Developer Mode → Other Devices**
  (passcode). No Mac / `idevice_pair` import is required for the default flow.
- No pairing file from a PC is required; the app creates `pairingfile.mobiledevicepairing` on the device after trust approval.
- Rebuild `libminimuxer.a` on macOS after changing `minimuxer-master` (needs `idevice` `pair` feature).
- After pairing, the core calls `EnableWifiDebugging` in `com.apple.mobile.wireless_lockdown`
  (Wireless Lockdown) so loopback restore on iOS 17+ is more reliable over LocalDevVPN.

## 5. Signing / entitlements

- The device build must retain entitlements (LDID/TrollStore) — stock developer signing
  strips private entitlements and the loopback/pairing path won't work.
- `KratiusProc.entitlements` already carries the MobileGestalt serial key used by the UI.
  Add whatever entitlement the pairing/backup services require for your setup, and re-sign
  with `ldid` (see `dist/` packaging step).

## 6. Scoped session behavior (by design)

- `MinimuxerBridge.start()` is only called after: tunnel up **and** pairing present **and**
  minimuxer linked **and** the user taps **Start Restore Session**.
- No destructive/anti-forensic operations, no Screen Time/MDM domains — see
  `THREAT_MODEL.md` §5.
