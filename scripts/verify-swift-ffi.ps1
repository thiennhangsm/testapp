# Quick pre-push checks on Windows (no Xcode). Catches known Swift/C FFI signature mismatches.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)

$bridge = Join-Path $root "VToolProc\MinimuxerBridge.swift"
$text = Get-Content $bridge -Raw
if ($text -match 'UnsafePointer<UInt8>\?\).*vtool_device_afc_write_file') {
    Write-Error "MinimuxerBridge: vtool_device_afc_write_file must use non-optional UnsafePointer<UInt8> (C const uint8_t*)."
}
if ($text -match 'DeviceAfcWriteFile\([^\)]*bytes:\s*nil') {
    Write-Error "DeviceAfcBridge/MinimuxerBridge: do not pass nil bytes; use length 0 with dummy pointer."
}
if (Test-Path (Join-Path $root "VToolProc\PacketTunnelHideManager.swift")) {
    Write-Error "Remove PacketTunnelHideManager.swift or link NetworkExtension — breaks CI link."
}
$hdr = Get-Content (Join-Path $root "Minimuxer\minimuxer.h") -Raw
if ($hdr -notmatch 'vtool_device_afc_write_file') {
    Write-Error "minimuxer.h missing vtool_device_afc_write_file declaration."
}
Write-Host "verify-swift-ffi: OK"