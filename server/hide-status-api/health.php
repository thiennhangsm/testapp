<?php
declare(strict_types=1);

header('Content-Type: application/json');

try {
    require __DIR__ . '/lib.php';
    $cfg = hide_status_load_config();
    $brands = $cfg['allowed_brands'] ?? $cfg['brands'] ?? [];
    $hasRead = isset($cfg['read_api_key']) && (string) $cfg['read_api_key'] !== '';
    $hasWrite = isset($cfg['write_api_key']) && (string) $cfg['write_api_key'] !== '';
    $iosSecrets = $cfg['ios_tool_secrets'] ?? [];
    $tg = $cfg['telegram_by_brand'] ?? [];
    $dataDir = (string) ($cfg['data_dir'] ?? '');
    $dataWritable = $dataDir !== '' && (is_dir($dataDir) ? is_writable($dataDir) : is_writable(dirname($dataDir)));

    echo json_encode([
        'ok' => true,
        'php' => PHP_VERSION,
        'config_loaded' => true,
        'has_read_api_key' => $hasRead,
        'has_write_api_key' => $hasWrite,
        'ios_tool_secret_ids' => array_keys(is_array($iosSecrets) ? $iosSecrets : []),
        'telegram_brands' => array_keys(is_array($tg) ? $tg : []),
        'allowed_brands' => $brands,
        'data_dir_writable' => $dataWritable,
    ], JSON_UNESCAPED_SLASHES);
} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode([
        'ok' => false,
        'error' => 'health_check_failed',
        'message' => $e->getMessage(),
    ], JSON_UNESCAPED_SLASHES);
}