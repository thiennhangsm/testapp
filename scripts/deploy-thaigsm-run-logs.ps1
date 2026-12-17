# Deploy device run-log PHP to thaigsmpro.com (SSH host alias: thaigsmpro-ip).
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$base = Join-Path $root "server"
$remote = "thaigsmpro-ip:/home/u570015677/domains/thaigsmpro.com/public_html/public/ThaiGSMHidden"
$remoteDir = "/home/u570015677/domains/thaigsmpro.com/public_html/public/ThaiGSMHidden"

$cfgBody = @'
<?php
declare(strict_types=1);

return [
    'write_api_key' => 'legacy-unused',
    'read_api_key' => 'thaigsmpro_admin_2026',
    'ttl_seconds' => 86400,
    'data_dir' => dirname(__DIR__) . '/data',
    'allowed_brands' => ['kratius', 'i3u', 'ikeypro', 'iactivator', 'ehidden', 'vtool'],
    'ios_sign_skew_seconds' => 300,
    'ios_tool_secrets' => [
        'kratius-hidden' => '7f3c9a2e1b8d4f6a0c5e8b2d9f1a4c7e6b0d3f8a2c5e9b1d4f7a0c3e6b9d2f5a8',
        'i3u-hidden' => '7f3c9a2e1b8d4f6a0c5e8b2d9f1a4c7e6b0d3f8a2c5e9b1d4f7a0c3e6b9d2f5a8',
        'vtool-hidden' => '7f3c9a2e1b8d4f6a0c5e8b2d9f1a4c7e6b0d3f8a2c5e9b1d4f7a0c3e6b9d2f5a8',
    ],
    'telegram_by_brand' => [],
];
'@
$cfgB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($cfgBody))

ssh thaigsmpro-ip "mkdir -p $remoteDir/hide-status-api $remoteDir/data/run_logs_by_serial"

$files = @(
    @{ Local = "hide-status-api\lib.php"; Remote = "hide-status-api/lib.php" },
    @{ Local = "hide-status-api\device-run-log.php"; Remote = "hide-status-api/device-run-log.php" },
    @{ Local = "hide-status-api\run-logs-read.php"; Remote = "hide-status-api/run-logs-read.php" },
    @{ Local = "device-run-log.php"; Remote = "device-run-log.php" },
    @{ Local = "run-logs-read.php"; Remote = "run-logs-read.php" }
)
foreach ($f in $files) {
    $src = Join-Path $base $f.Local
    scp $src "${remote}/$($f.Remote)"
}

ssh thaigsmpro-ip "echo $cfgB64 | base64 -d > $remoteDir/hide-status-api/config.php"

ssh thaigsmpro-ip @"
php -l $remoteDir/device-run-log.php &&
php -l $remoteDir/hide-status-api/lib.php &&
php -l $remoteDir/hide-status-api/config.php &&
ls -la $remoteDir/device-run-log.php $remoteDir/run-logs-read.php
"@

Write-Host "Deploy complete."