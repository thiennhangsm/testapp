<?php
declare(strict_types=1);

require __DIR__ . '/lib.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    hide_status_json_response(['ok' => false, 'error' => 'POST required'], 405);
}

$cfg = hide_status_load_config();
$rawBody = file_get_contents('php://input') ?: '';
$body = json_decode($rawBody, true);
if (!is_array($body)) {
    hide_status_json_response(['ok' => false, 'error' => 'invalid JSON'], 400);
}

if (!hide_status_hide_report_authorized($cfg, $body, $rawBody)) {
    hide_status_json_response(['ok' => false, 'error' => 'unauthorized'], 401);
}

$record = hide_status_process_hide_report($cfg, $body);

hide_status_json_response([
    'ok' => true,
    'udid' => $record['udid'],
    'brand' => $record['brand'],
    'hide_success_at' => $record['hide_success_at'],
]);