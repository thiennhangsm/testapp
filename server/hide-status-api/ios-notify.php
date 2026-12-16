<?php
declare(strict_types=1);

require __DIR__ . '/lib.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    hide_status_json_response(['ok' => false, 'error' => 'POST required'], 405);
}

$cfg = hide_status_load_config();
$rawBody = file_get_contents('php://input') ?: '';
hide_status_require_ios_hmac($cfg, 'POST', $rawBody);

$body = json_decode($rawBody, true);
if (!is_array($body)) {
    hide_status_json_response(['ok' => false, 'error' => 'invalid JSON'], 400);
}

$event = (string) ($body['event'] ?? '');
$labels = [
    'hide_icloud_ok' => 'Hide iCloud OK',
    'hide_account_ok' => 'Hide Account OK (FMI patch)',
    'restore_ok' => 'restore OK',
    'mdm_bypass_ok' => 'MDM Bypass OK',
    'screen_time_remove_ok' => 'Screen Time Remove OK',
];
if (!isset($labels[$event])) {
    hide_status_json_response(['ok' => false, 'error' => 'invalid event'], 400);
}

$brand = strtolower((string) ($body['brand'] ?? ''));
$udid = hide_status_normalize_udid((string) ($body['udid'] ?? ''));
if ($udid === '' || strlen($udid) < 8) {
    hide_status_json_response(['ok' => false, 'error' => 'invalid udid'], 400);
}
hide_status_assert_brand($cfg, $brand);

$tg = hide_status_telegram_for_brand($cfg, $brand);
if ($tg === null) {
    hide_status_json_response(['ok' => false, 'error' => 'telegram not configured'], 500);
}

$botToken = (string) ($tg['bot_token'] ?? '');
$chatIds = $tg['chat_ids'] ?? [];
if ($botToken === '' || !is_array($chatIds) || $chatIds === []) {
    hide_status_json_response(['ok' => false, 'error' => 'telegram not configured'], 500);
}

$displayName = trim((string) ($body['display_name'] ?? $brand));
$model = trim((string) ($body['model'] ?? ''));
$iosVersion = trim((string) ($body['ios_version'] ?? ''));
$appBuild = trim((string) ($body['app_build'] ?? ''));
$timeIso = gmdate('c');

$lines = [
    $displayName . ' — ' . $labels[$event],
    'UDID: ' . $udid,
];
if ($model !== '') {
    $lines[] = 'Model: ' . $model;
}
if ($iosVersion !== '') {
    $lines[] = 'iOS: ' . $iosVersion;
}
if ($appBuild !== '') {
    $lines[] = 'Build: ' . $appBuild;
}
$lines[] = 'Time: ' . $timeIso;
$text = implode("\n", $lines);

$sent = 0;
$failed = 0;
foreach ($chatIds as $chatId) {
    $cid = (string) $chatId;
    if ($cid === '') {
        continue;
    }
    if (hide_status_telegram_send($botToken, $cid, $text)) {
        $sent++;
    } else {
        $failed++;
    }
}

if ($sent === 0) {
    hide_status_json_response(['ok' => false, 'error' => 'telegram send failed', 'failed' => $failed], 502);
}

hide_status_json_response([
    'ok' => true,
    'sent' => $sent,
    'failed' => $failed,
]);