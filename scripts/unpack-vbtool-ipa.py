#!/usr/bin/env python3
"""Unpack VBTool IPA and emit a text parity map (no binaries committed)."""
from __future__ import annotations

import plistlib
import sys
import zipfile
from pathlib import Path


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    ipa = Path(sys.argv[1]) if len(sys.argv) > 1 else root.parent / "VBtool-2.3.0.ipa"
    out_doc = root / "docs" / "VBTOOL_IPA_REFERENCE.md"
    if not ipa.is_file():
        print(f"Missing IPA: {ipa}", file=sys.stderr)
        return 1

    unpack = root / "agent-tools" / "VBtool-unpack-fresh"
    if not (unpack / "Payload").exists():
        unpack.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(ipa) as zf:
            zf.extractall(unpack)

    app = next((unpack / "Payload").glob("*.app"))
    main_plist = plistlib.loads((app / "Info.plist").read_bytes())
    appex = app / "PlugIns" / "TunnelProv.appex"
    tunnel_plist = plistlib.loads((appex / "Info.plist").read_bytes()) if appex.is_dir() else {}

    lines = [
        "# VBTool 2.3.0 IPA reference (auto-generated)",
        "",
        f"Source IPA: `{ipa}`",
        "",
        "## Main app",
        f"- Bundle ID: `{main_plist.get('CFBundleIdentifier')}`",
        f"- Version: `{main_plist.get('CFBundleShortVersionString')}` ({main_plist.get('CFBundleVersion')})",
        f"- Min iOS: `{main_plist.get('MinimumOSVersion')}`",
        f"- Bonjour: `{main_plist.get('NSBonjourServices')}`",
        "",
        "## TunnelProv.appex",
    ]
    if tunnel_plist:
        ext = tunnel_plist.get("NSExtension", {})
        lines += [
            f"- Bundle ID: `{tunnel_plist.get('CFBundleIdentifier')}`",
            f"- Extension point: `{ext.get('NSExtensionPointIdentifier')}`",
            f"- Principal class: `{ext.get('NSExtensionPrincipalClass')}`",
            "",
        ]
    else:
        lines += ["- **Not present in unpack**", ""]

    lines += [
        "## VTool parity checklist",
        "- [ ] `PlugIns/TunnelProv.appex` embedded in `VToolProc.app`",
        "- [ ] `NETunnelProviderManager` → `pro.vbtool.ios.selfhost.TunnelProv`",
        "- [ ] Loopback `10.7.0.1` / client `10.7.1.x` (lockdownd / RPPairing)",
        "- [ ] minimuxer `vtool_device_afc_*` for Hide file I/O (iOS 18–26)",
        "- [ ] AFC path order per `VBStyleHideTargetCatalog`",
        "",
    ]

    out_doc.parent.mkdir(parents=True, exist_ok=True)
    out_doc.write_text("\n".join(lines), encoding="utf-8")
    print(f"Wrote {out_doc}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())