#!/usr/bin/env python3
"""Encrypt bundled SQLite/plist resources in-place right before xcodebuild."""
from __future__ import annotations

import sys
from pathlib import Path

_MAGIC = b"VTPK"
_KEY = bytes([
    0x5A, 0xC3, 0x19, 0x87, 0xE4, 0x2F, 0x71, 0xD8,
    0x3B, 0x94, 0x6E, 0x05, 0xA2, 0x4C, 0xFD, 0x81,
])


def encrypt_bytes(raw: bytes) -> bytes:
    if raw.startswith(_MAGIC):
        return raw
    klen = len(_KEY)
    out = bytearray(len(raw))
    for i, b in enumerate(raw):
        out[i] = b ^ _KEY[i % klen] ^ ((i * 31) & 0xFF)
    return _MAGIC + bytes(out)


def main() -> int:
    root = Path(__file__).resolve().parents[1]
    targets: list[Path] = [
        root / "VToolProc" / "Accounts3.sqlite",
    ]
    payload_dir = root / "VToolProc" / "BundledPayloads"
    if payload_dir.is_dir():
        targets.extend(sorted(payload_dir.glob("*.plist")))

    encrypted = 0
    for path in targets:
        if not path.is_file():
            continue
        raw = path.read_bytes()
        enc = encrypt_bytes(raw)
        if enc != raw:
            path.write_bytes(enc)
            encrypted += 1
        print(f"Protected resource: {path.relative_to(root)} ({len(enc)} bytes)")

    print(f"Done: {encrypted} resource(s) encrypted.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
