<?php
declare(strict_types=1);

/**
 * Returns the latest V-Tool IPA version metadata for in-app update checks.
 * Upload to: /home/u570015677/domains/thaigsmpro.com/public_html/public/ThaiGSMHidden/app_version.php
 * Edit version config in: data/app_version.json
 */

header('Content-Type: application/json; charset=UTF-8');
header('Cache-Control: no-store, no-cache, must-revalidate');

$default = [
    'ok' => true,
    'version' => '1.0',
    'build' => '1',
    'force' => false,
    'download_url' => 'https://thaigsmpro.com/ThaiGSMHidden/ipa/V-Tool%20Hidden%20Pro.ipa',
    'notes' => '',
];

$cfgFile = __DIR__ . '/data/app_version.json';
if (is_file($cfgFile)) {
    $raw = file_get_contents($cfgFile);
    $parsed = json_decode($raw ?: '', true);
    if (is_array($parsed)) {
        $default = array_merge($default, $parsed);
        $default['ok'] = true;
    }
}

echo json_encode($default, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
