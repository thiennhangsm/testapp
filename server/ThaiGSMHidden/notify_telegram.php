<?php
declare(strict_types=1);

/**
 * V-Tool iOS notify relay (ThaiGSMHidden) — Telegram + order status.
 * Deploy: …/public/ThaiGSMHidden/notify_telegram.php
 * Requires: hide-status-api/lib.php (format helpers only).
 */

header('Content-Type: application/json; charset=UTF-8');

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'POST') {
    http_response_code(405);
    echo json_encode(['ok' => false, 'error' => 'Method not allowed']);
    exit;
}

require_once __DIR__ . '/hide-status-api/lib.php';

$config = file_exists(__DIR__ . '/config.php') ? (require __DIR__ . '/config.php') : [];
if (file_exists(__DIR__ . '/logger.php')) {
    require_once __DIR__ . '/logger.php';
}
$dataDir = is_array($config) && !empty($config['data_dir']) ? (string) $config['data_dir'] : (__DIR__ . '/data');

$raw = file_get_contents('php://input');
$data = json_decode($raw ?: '', true);
if (!is_array($data)) {
    $data = $_POST;
}

$sn = strtoupper(trim((string) ($data['sn'] ?? $data['serial'] ?? '')));
$model = trim((string) ($data['model'] ?? 'iPhone'));
$ios = trim((string) ($data['ios'] ?? $data['ios_version'] ?? ''));
$time = trim((string) ($data['time'] ?? gmdate('c')));
$statusRaw = strtolower(trim((string) ($data['status'] ?? 'success')));
$modules = trim((string) ($data['modules'] ?? ''));
if ($modules === '') {
    $event = (string) ($data['event'] ?? '');
    $modules = match ($event) {
        'hide_icloud_ok' => 'Hide iCloud',
        'hide_account_ok' => 'Hide Account (FMI)',
        'restore_ok' => 'Restore',
        'mdm_bypass_ok' => 'MDM Skip',
        'screen_time_remove_ok' => 'Remove Screen Time',
        default => 'Hide iCloud',
    };
}

if ($sn === '' && !empty($data['udid'])) {
    $sn = strtoupper(trim((string) $data['udid']));
}

if ($sn === '') {
    http_response_code(400);
    echo json_encode(['ok' => false, 'error' => 'Missing sn']);
    exit;
}

$orderUpdated = false;
if (function_exists('tg_update_order_status')) {
    if ($statusRaw === 'failed' || $statusRaw === 'error') {
        $errMsg = trim((string) ($data['error'] ?? $data['message'] ?? 'V-Tool App failed'));
        $orderUpdated = tg_update_order_status($sn, 'failed', $errMsg, $model, false);
    } else {
        $doneMsg = 'V-Tool App completed' . ($ios !== '' ? " (iOS {$ios})" : '');
        $orderUpdated = tg_update_order_status($sn, 'success', $doneMsg, $model, false);
    }
}

if (function_exists('tg_write_log')) {
    tg_write_log($dataDir, [
        'action' => 'app_bypass_complete',
        'service' => 'V-Tool Hidden by APP',
        'sn' => $sn,
        'model' => $model,
        'ios' => $ios,
        'status' => ($statusRaw === 'failed' || $statusRaw === 'error') ? 'failed' : 'success',
        'order_updated' => $orderUpdated,
    ]);
}

if ($statusRaw === 'failed' || $statusRaw === 'error') {
    echo json_encode(['ok' => true, 'order_updated' => $orderUpdated]);
    exit;
}

$botToken = '8959515500:AAF4dUuFgEJEqUDdCImUp5JbuGxhQKgrNZE';
$chatIds = ['867038428'];

$body = is_array($data) ? $data : [];
$body['sn'] = $sn;
$body['sn'] = $sn;
$body['ios'] = $ios;
$body['ios_version'] = $body['ios_version'] ?? $ios;
$body['time'] = $time;
$body['status'] = strtoupper($statusRaw === 'success' ? 'SUCCESS' : $statusRaw);
$body['modules'] = $modules;
$identity = hide_status_normalize_notify_identity($body);
$body['serial'] = $identity['serial'] !== '' ? $identity['serial'] : $sn;
$body['sn'] = $body['serial'];
$body['udid'] = $identity['udid'];
$body['client_ip'] = hide_status_client_ip();
$text = hide_status_format_vtool_hidden_message($body, $modules);

$allOk = true;
foreach ($chatIds as $chatId) {
    if (!hide_status_telegram_send($botToken, (string) $chatId, $text)) {
        $allOk = false;
    }
}

echo json_encode(['ok' => $allOk, 'order_updated' => $orderUpdated]);