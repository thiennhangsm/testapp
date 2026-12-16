# Branded Hidden IPAs — separate art per product

| Folder | IPA | Hide-status `brand` | Registration |
|--------|-----|---------------------|--------------|
| `KratiusHidden/` | `dist-ci/KratiusHidden.ipa` | `kratius` | kratius.com serveme |
| `I3UToolsHidden/` | `dist-ci/i3UToolsHidden.ipa` | `i3u` | skynet `checkSerial` |
| `IKeyproHidden/` | `dist-ci/iKeyproHidden.ipa` | `ikeypro` | kratius.com serveme |
| `IActivatorHidden/` | `dist-ci/iActivatorHidden.ipa` | `iactivator` | kratius.com serveme |

Drop **1024×1024** `AppIcon-1024.png` and in-app `BrandLogo.png` into each folder before `./scripts/verify-and-build-ipa.sh`.

Each product has its own theme colors and background hero art in `ProductTheme.swift` / `FlavorHeroLayers.swift`.