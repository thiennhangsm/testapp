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

$result = hide_status_store_device_run_log($cfg, $body);
hide_status_json_response($result, ($result['ok'] ?? false) ? 200 : 400);