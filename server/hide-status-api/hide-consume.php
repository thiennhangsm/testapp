<?php
declare(strict_types=1);

require __DIR__ . '/lib.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    hide_status_json_response(['ok' => false, 'error' => 'POST required'], 405);
}

$cfg = hide_status_load_config();
$readKey = (string) ($_SERVER['HTTP_X_HIDE_STATUS_KEY'] ?? '');
$cfgRead = (string) ($cfg['read_api_key'] ?? '');
if ($cfgRead === '' || !hash_equals($cfgRead, $readKey)) {
    hide_status_json_response(['ok' => false, 'error' => 'unauthorized'], 401);
}

$body = json_decode(file_get_contents('php://input') ?: '', true);
if (!is_array($body)) {
    hide_status_json_response(['ok' => false, 'error' => 'invalid JSON'], 400);
}

$udid = hide_status_normalize_udid((string) ($body['udid'] ?? ''));
$brand = strtolower((string) ($body['brand'] ?? ''));
hide_status_assert_brand($cfg, $brand);

$path = hide_status_record_path($cfg, $udid, $brand);
if (is_file($path)) {
    @unlink($path);
}

hide_status_json_response(['ok' => true, 'udid' => $udid, 'brand' => $brand]);