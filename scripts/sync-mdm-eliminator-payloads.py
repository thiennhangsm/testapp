#!/usr/bin/env python3
"""Sync Skip MDM payloads from VTOOL MdmX Eliminator Release into the iOS app + server upload JSON.

Applies the same on-disk edits as Form1 bypass (CloudConfigurationDetails + empty LockdownParameters).
"""
from __future__ import annotations

import argparse
import base64
import json
import plistlib
import shutil
import sys
from pathlib import Path

DOMAIN = "SysSharedContainerDomain-systemgroup.com.apple.configurationprofiles"
CLOUD_REL = "Library/ConfigurationProfiles/CloudConfigurationDetails.plist"
LOCK_REL = "Library/ConfigurationProfiles/LockdownParameters.plist"
MASK_SKIP_MDM = 2

DEFAULT_ELIMINATOR_ROOT = Path(
    r"C:\Users\MY PC\Desktop\MDMTOOL\VTool MdmX Eliminator\bin\Release"
)
BACKUP_SID = "da9d669485bfaefe9404a910a7cd5195719e3cc1"
CLOUD_HASH = "1e6c0783f9b33d00b152067a0661c8fc8841073f"
LOCK_HASH = "85cbb36a0a73dabd9e37d3d443bd186fa467e90f"


def repo_root() -> Path:
    return Path(__file__).resolve().parents[1]


def eliminator_backup(root: Path) -> Path:
    return root / "lib" / "MDM" / BACKUP_SID


def apply_bypass_cloud(plist_obj: dict) -> dict:
    """Form1.cpp: PostSetupProfileWasInstalled=false, IsSupervised=false."""
    out = dict(plist_obj)
    out["IsSupervised"] = False
    out["PostSetupProfileWasInstalled"] = False
    out.setdefault("AllowPairing", True)
    out.setdefault("CloudConfigurationUIComplete", True)
    return out


def empty_lockdown() -> dict:
    return {}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--eliminator-root",
        type=Path,
        default=DEFAULT_ELIMINATOR_ROOT,
        help="MdmX Eliminator bin/Release folder",
    )
    args = parser.parse_args()
    root = repo_root()
    elim = args.eliminator_root
    backup = eliminator_backup(elim)
    cloud_src = backup / "1e" / CLOUD_HASH
    lock_src = backup / "85" / LOCK_HASH
    if not cloud_src.is_file():
        print(f"Missing cloud plist: {cloud_src}", file=sys.stderr)
        return 1

    cloud_obj = plistlib.loads(cloud_src.read_bytes())
    if not isinstance(cloud_obj, dict):
        print("CloudConfiguration source is not a dict", file=sys.stderr)
        return 1
    cloud_bypass = apply_bypass_cloud(cloud_obj)
    cloud_data = plistlib.dumps(cloud_bypass, fmt=plistlib.FMT_BINARY)
    lock_data = plistlib.dumps(empty_lockdown(), fmt=plistlib.FMT_BINARY)

    bundled_dir = root / "VToolProc" / "BundledPayloads"
    bundled_dir.mkdir(parents=True, exist_ok=True)
    (bundled_dir / "CloudConfigurationDetails.plist").write_bytes(cloud_data)
    (bundled_dir / "LockdownParameters.plist").write_bytes(lock_data)

    server_dir = root / "server" / "ThaiGSMHidden" / "payloads"
    server_dir.mkdir(parents=True, exist_ok=True)
    upload = {
        "mask": MASK_SKIP_MDM,
        "mask_bit": "skipMDM",
        "ok": True,
        "files": [
            {
                "domain": DOMAIN,
                "rel_path": CLOUD_REL,
                "data_b64": base64.b64encode(cloud_data).decode("ascii"),
                "optional": True,
            },
            {
                "domain": DOMAIN,
                "rel_path": LOCK_REL,
                "data_b64": base64.b64encode(lock_data).decode("ascii"),
                "optional": True,
            },
        ],
        "source": str(elim),
        "note": "Upload into tweaks_payload.php store for mask=2 (Skip MDM).",
    }
    upload_path = server_dir / "skip_mdm_mask2.upload.json"
    upload_path.write_text(json.dumps(upload, indent=2), encoding="utf-8")

    ipa_mirror = bundled_dir / "mdm_skip_mask2.json"
    ipa_mirror.write_text(
        json.dumps({"ok": True, "files": upload["files"]}, indent=2),
        encoding="utf-8",
    )

    print(f"Wrote {bundled_dir / 'CloudConfigurationDetails.plist'} ({len(cloud_data)} bytes)")
    print(f"Wrote {bundled_dir / 'LockdownParameters.plist'} ({len(lock_data)} bytes)")
    print(f"Server upload JSON: {upload_path}")
    print(f"IPA server mirror: {ipa_mirror}")
    print("Run: python scripts/encrypt-bundled-resources.py --plists-only")
    return 0


if __name__ == "__main__":
    sys.exit(main())