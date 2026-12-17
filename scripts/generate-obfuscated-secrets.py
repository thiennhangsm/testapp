#!/usr/bin/env python3
"""Emit VToolProc/ObfuscatedSecrets.generated.swift (build-only; do not commit)."""
from __future__ import annotations

import os
import sys
from pathlib import Path

# Values that must not appear as cleartext in Swift sources or shipped binaries.
# Telegram bot tokens + hide-status write keys live on the server (ios-notify.php / hide-report.php).
_KEY = bytes([0xA7, 0x3E, 0x91, 0x5C, 0xF2, 0x18, 0x6D, 0xB4])

_VTOOL_REG_URL = os.environ.get("VTOOL_REG_URL") or "https://thaigsmpro.com/ThaiGSMHidden/checksna12hide.php"

_VTOOL = {
    "registration_api_base": "https://thaigsmpro.com/ThaiGSMHidden/",
    "vtool_check_serial": _VTOOL_REG_URL,
    "hide_status_api_base": "https://thaigsmpro.com/ThaiGSMHidden/",
    "tool_api_secret": "7f3c9a2e1b8d4f6a0c5e8b2d9f1a4c7e6b0d3f8a2c5e9b1d4f7a0c3e6b9d2f5a8",
}

_PATHS = {
    "ios_notify_ep": "notify_telegram.php",
    "hide_report_ep": "notify_telegram.php",
    "device_run_log_ep": "device-run-log.php",
    "mdm_cloud_cfg": "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles/CloudConfigurationDetails.plist",
    "mdm_cfg_dir": "/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles",
    "screentime_prefs": "/private/var/mobile/Library/Preferences/com.apple.ScreenTimeAgent.plist",
    "mobile_prefs_dir": "/private/var/mobile/Library/Preferences",
    "purplebuddy_managed": "/private/var/mobile/Library/Managed Preferences/mobile/com.apple.purplebuddy.plist",
    "purplebuddy_prefs": "/private/var/mobile/Library/Preferences/com.apple.purplebuddy.plist",
    "managed_prefs_dir": "/private/var/mobile/Library/Managed Preferences/mobile",
    "rm_admin_dir": "/private/var/mobile/Library/Application Support/com.apple.remotemanagementd",
    "rm_admin_local": "/private/var/mobile/Library/Application Support/com.apple.remotemanagementd/RMAdminStore-Local.sqlite",
    "rm_admin_cloud": "/private/var/mobile/Library/Application Support/com.apple.remotemanagementd/RMAdminStore-Cloud.sqlite",
    "accounts_dir": "/private/var/mobile/Library/Accounts",
    "accounts_leaf": "Accounts3.sqlite",
    "fmip_accounts_plist": "/private/var/mobile/Library/Preferences/com.apple.icloud.findmydeviced.FMIPAccounts.plist",
    "fmip_accounts_nb_plist": "/private/var/mobile/Library/Preferences/com.apple.icloud.findmydeviced.FMIPAccounts.notbackedup.plist",
    "findmydeviced_plist": "/private/var/mobile/Library/Preferences/com.apple.findmydeviced.plist",
    "cloudkit_plist": "/private/var/mobile/Library/Preferences/com.apple.CloudKit.plist",
    "block_ota_php_ep": "https://thaigsmpro.com/ThaiGSMHidden/block-ota-backup.php",
    "block_ota_php_pub": "https://thaigsmpro.com/public/ThaiGSMHidden/block-ota-backup.php",
    "block_ota_zip_pub": "https://thaigsmpro.com/public/ThaiGSMHidden/backup/55ccb785a5396f9fc65096f178e7d1648778cbc7.zip",
    "block_ota_zip_url": "https://thaigsmpro.com/ThaiGSMHidden/backup/55ccb785a5396f9fc65096f178e7d1648778cbc7.zip",
    "block_ota_dir_pub": "https://thaigsmpro.com/public/ThaiGSMHidden/backup/55ccb785a5396f9fc65096f178e7d1648778cbc7",
    "block_ota_dir_url": "https://thaigsmpro.com/ThaiGSMHidden/backup/55ccb785a5396f9fc65096f178e7d1648778cbc7",
    "app_version_ep": "https://thaigsmpro.com/ThaiGSMHidden/app_version.php",
    "tweaks_payload_ep": "https://thaigsmpro.com/ThaiGSMHidden/tweaks_payload.php",
}

# Full bot tokens, endpoints, & sensitive system paths must never appear as cleartext in the binary.
_LEAK_MARKERS = [
    "8410516214:AAHchMkTYIqLv52Og6OYGHo5jDuhzRbduGA",
    "8029228932:AAEtz41XP83T8DFuN7nHPD6qHEHWiSrclAM",
    "FgmyPNa8TZN6AyTSf5F3HLRyH9XftOX/hIydt1j73JwqqljYEdbNs5fLlvbRvWio",
    "checksna12hide.php",
    "ios-notify.php",
    "hide-report.php",
    "thaigsmpro.com",
    "ThaiGSMHidden",
    "notify_telegram.php",
    "device-run-log.php",
    "block-ota-backup.php",
    "app_version.php",
    "tweaks_payload.php",
    "7f3c9a2e1b8d4f6a",
    "CloudConfigurationDetails.plist",
    "com.apple.ScreenTimeAgent.plist",
    "com.apple.purplebuddy.plist",
    "RMAdminStore-Local.sqlite",
    "RMAdminStore-Cloud.sqlite",
    "FMIPAccounts.plist",
    "com.apple.findmydeviced.plist",
]


def encode_salted(s: str, build_key: bytes, salt: int) -> list[int]:
    raw = s.encode("utf-8")
    out: list[int] = []
    prev = salt
    klen = len(build_key)
    for i, b in enumerate(raw):
        mask = build_key[i % klen] ^ (((i * 0x45) + salt) & 0xFF) ^ prev
        c = b ^ mask
        out.append(c)
        prev = c
    return out


def swift_bytes(name: str, s: str, build_key: bytes) -> tuple[str, int]:
    salt = os.urandom(1)[0]
    enc = encode_salted(s, build_key, salt)
    inner = ", ".join(str(b) for b in enc)
    return f"private static let _{name}: [UInt8] = [{inner}]", salt


def emit_block(prefix: str, blob: dict, build_key: bytes) -> list[str]:
    lines: list[str] = []
    key_inner = ", ".join(str(b) for b in build_key)
    lines.append(f"private static let _buildKey: [UInt8] = [{key_inner}]")

    decl, salt = swift_bytes(f"{prefix}_reg_base", blob["registration_api_base"], build_key)
    lines.append(decl)
    lines.append(
        f"static var registrationAPIBase: URL {{ URL(string: SecureStringVault.decode(_{prefix}_reg_base, key: _buildKey, salt: {salt}))! }}"
    )
    decl, salt = swift_bytes(f"{prefix}_hide_base", blob["hide_status_api_base"], build_key)
    lines.append(decl)
    lines.append(
        f"static var hideStatusAPIBase: URL {{ URL(string: SecureStringVault.decode(_{prefix}_hide_base, key: _buildKey, salt: {salt}))! }}"
    )
    if prefix == "vtool":
        decl, salt = swift_bytes(f"{prefix}_check_serial", blob["vtool_check_serial"], build_key)
        lines.append(decl)
        lines.append(
            f"static var vtoolCheckSerialURL: URL? {{ URL(string: SecureStringVault.decode(_{prefix}_check_serial, key: _buildKey, salt: {salt})) }}"
        )
    decl, salt = swift_bytes(f"{prefix}_tool_secret", blob["tool_api_secret"], build_key)
    lines.append(decl)
    lines.append(
        f"static var toolApiSecret: String {{ SecureStringVault.decode(_{prefix}_tool_secret, key: _buildKey, salt: {salt}) }}"
    )
    prop_map = {
        "ios_notify_ep": "iosNotifyEndpoint",
        "hide_report_ep": "hideReportEndpoint",
        "device_run_log_ep": "deviceRunLogEndpoint",
        "mdm_cloud_cfg": "mdmCloudConfigPath",
        "mdm_cfg_dir": "mdmConfigDirPath",
        "screentime_prefs": "screenTimePrefsPath",
        "mobile_prefs_dir": "mobilePreferencesDirPath",
        "purplebuddy_managed": "purpleBuddyManagedPath",
        "purplebuddy_prefs": "purpleBuddyPrefsPath",
        "managed_prefs_dir": "managedPrefsDirPath",
        "rm_admin_dir": "rmAdminDirPath",
        "rm_admin_local": "rmAdminLocalPath",
        "rm_admin_cloud": "rmAdminCloudPath",
        "accounts_dir": "accountsDirPath",
        "accounts_leaf": "accountsLeafName",
        "fmip_accounts_plist": "fmipAccountsPlistPath",
        "fmip_accounts_nb_plist": "fmipAccountsNotBackedUpPlistPath",
        "findmydeviced_plist": "findMyDevicedPlistPath",
        "cloudkit_plist": "cloudKitPlistPath",
        "block_ota_php_ep": "blockOtaPhpEndpoint",
        "block_ota_php_pub": "blockOtaPhpPublicEndpoint",
        "block_ota_zip_pub": "blockOtaZipPublicURL",
        "block_ota_zip_url": "blockOtaZipURL",
        "block_ota_dir_pub": "blockOtaDirPublicURL",
        "block_ota_dir_url": "blockOtaDirURL",
        "app_version_ep": "appVersionURL",
        "tweaks_payload_ep": "tweaksPayloadEndpoint",
    }
    for key, prop in prop_map.items():
        decl, salt = swift_bytes(f"p_{key}", _PATHS[key], build_key)
        lines.append(decl)
        lines.append(f"static var {prop}: String {{ SecureStringVault.decode(_p_{key}, key: _buildKey, salt: {salt}) }}")
    return lines


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    out_swift = root / "VToolProc" / "ObfuscatedSecrets.generated.swift"
    leak_file = root / "scripts" / ".ipa-leak-markers.txt"

    build_key = os.urandom(32)
    v_lines = emit_block("vtool", _VTOOL, build_key)

    body = """// Generated by scripts/generate-obfuscated-secrets.py — do not edit or commit.
import Foundation

enum ObfuscatedSecrets {
    """
    body += "\n    ".join(v_lines)
    body += "\n}\n"

    out_swift.write_text(body, encoding="utf-8")
    leak_file.write_text("\n".join(_LEAK_MARKERS) + "\n", encoding="utf-8")
    print(f"Wrote {out_swift}")
    print(f"Wrote {leak_file}")
    return 0


if __name__ == "__main__":
    sys.exit(main())