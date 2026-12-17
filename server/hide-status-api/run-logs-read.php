<?php
declare(strict_types=1);

/**
 * Support: GET ?api_key=…&sn=SERIAL&limit=20 — last N run log entries for that serial (JSON).
 */
require __DIR__ . '/lib.php';

if ($_SERVER['REQUEST_METHOD'] !== 'GET') {
    hide_status_json_response(['ok' => false, 'error' => 'GET required'], 405);
}

$cfg = hide_status_load_config();
$apiKey = (string) ($_GET['api_key'] ?? '');
$cfgRead = (string) ($cfg['read_api_key'] ?? '');
if ($cfgRead === '' || $apiKey === '' || !hash_equals($cfgRead, $apiKey)) {
    hide_status_json_response(['ok' => false, 'error' => 'unauthorized'], 401);
}

$serial = strtoupper(trim((string) ($_GET['sn'] ?? $_GET['serial'] ?? '')));
if ($serial === '' || !preg_match('/^[A-Z0-9]{6,20}$/', $serial)) {
    hide_status_json_response(['ok' => false, 'error' => 'invalid serial'], 400);
}

$limit = (int) ($_GET['limit'] ?? 15);
if ($limit < 1) {
    $limit = 1;
}
if ($limit > 50) {
    $limit = 50;
}

$entries = hide_status_read_device_run_logs($serial, $limit);
hide_status_json_response([
    'ok' => true,
    'serial' => $serial,
    'count' => count($entries),
    'entries' => $entries,
]);