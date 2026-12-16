<?php
declare(strict_types=1);

function hide_status_load_config(): array
{
    $path = __DIR__ . '/config.php';
    if (!is_file($path)) {
        http_response_code(500);
        header('Content-Type: application/json');
        echo json_encode(['ok' => false, 'error' => 'config.php missing']);
        exit;
    }
    /** @var array $cfg */
    $cfg = require $path;
    return $cfg;
}

function hide_status_json_response(array $payload, int $code = 200): void
{
    http_response_code($code);
    header('Content-Type: application/json');
    echo json_encode($payload, JSON_UNESCAPED_SLASHES);
    exit;
}

function hide_status_normalize_udid(string $udid): string
{
    return strtolower(trim($udid));
}

function hide_status_record_path(array $cfg, string $udid, string $brand): string
{
    $key = hash('sha256', hide_status_normalize_udid($udid) . '|' . strtolower($brand));
    $dir = $cfg['data_dir'];
    if (!is_dir($dir)) {
        mkdir($dir, 0750, true);
    }
    return $dir . '/' . $key . '.json';
}

function hide_status_read_record(array $cfg, string $udid, string $brand): ?array
{
    $path = hide_status_record_path($cfg, $udid, $brand);
    if (!is_file($path)) {
        return null;
    }
    $raw = file_get_contents($path);
    if ($raw === false) {
        return null;
    }
    $data = json_decode($raw, true);
    if (!is_array($data)) {
        return null;
    }
    $ttl = (int) ($cfg['ttl_seconds'] ?? 86400);
    $at = (int) ($data['hide_success_at'] ?? 0);
    if ($at > 0 && (time() - $at) > $ttl) {
        @unlink($path);
        return null;
    }
    return $data;
}

function hide_status_write_record(array $cfg, string $udid, string $brand, int $timestamp): array
{
    $path = hide_status_record_path($cfg, $udid, $brand);
    $record = [
        'udid' => hide_status_normalize_udid($udid),
        'brand' => strtolower($brand),
        'hide_success_at' => $timestamp,
        'consumed' => false,
    ];
    file_put_contents($path, json_encode($record, JSON_UNESCAPED_SLASHES), LOCK_EX);
    return $record;
}

function hide_status_assert_brand(array $cfg, string $brand): void
{
    $allowed = $cfg['allowed_brands'] ?? $cfg['brands'] ?? [];
    if (!in_array(strtolower($brand), $allowed, true)) {
        hide_status_json_response(['ok' => false, 'error' => 'invalid brand'], 400);
    }
}

function hide_status_request_path(): string
{
    $path = parse_url($_SERVER['REQUEST_URI'] ?? '', PHP_URL_PATH);
    return is_string($path) ? $path : '';
}

/** @return array{tool_id: string} */
function hide_status_require_ios_hmac(array $cfg, string $method, string $rawBody): array
{
    $toolId = (string) ($_SERVER['HTTP_X_TOOL_ID'] ?? '');
    $ts = (string) ($_SERVER['HTTP_X_TOOL_TS'] ?? '');
    $sign = strtolower((string) ($_SERVER['HTTP_X_TOOL_SIGN'] ?? ''));
    $secrets = $cfg['ios_tool_secrets'] ?? [];
    if ($toolId === '' || $ts === '' || $sign === '') {
        hide_status_json_response(['ok' => false, 'error' => 'unauthorized'], 401);
    }
    if (!isset($secrets[$toolId]) || !is_string($secrets[$toolId]) || $secrets[$toolId] === '') {
        hide_status_json_response(['ok' => false, 'error' => 'unauthorized'], 401);
    }
    $skew = (int) ($cfg['ios_sign_skew_seconds'] ?? 300);
    if (abs(time() - (int) $ts) > $skew) {
        hide_status_json_response(['ok' => false, 'error' => 'expired'], 401);
    }
    $path = hide_status_request_path();
    $bodySha = hash('sha256', $rawBody);
    $script = basename($_SERVER['SCRIPT_NAME'] ?? '');
    $candidates = array_values(array_unique(array_filter([
        $path,
        $script !== '' ? '/' . ltrim(dirname($path) . '/' . $script, '/') : '',
        $script !== '' ? '/' . $script : '',
    ])));
    $verified = false;
    foreach ($candidates as $candidate) {
        $payload = $ts . '|' . $toolId . '|' . strtoupper($method) . '|' . $candidate . '|' . $bodySha;
        $expected = hash_hmac('sha256', $payload, $secrets[$toolId]);
        if (hash_equals($expected, $sign)) {
            $verified = true;
            break;
        }
    }
    if (!$verified) {
        hide_status_json_response(['ok' => false, 'error' => 'unauthorized'], 401);
    }
    return ['tool_id' => $toolId];
}

function hide_status_hide_report_authorized(array $cfg, array $body, string $rawBody): bool
{
    $apiKey = (string) ($body['api_key'] ?? '');
    if ($apiKey !== '' && hash_equals((string) $cfg['write_api_key'], $apiKey)) {
        return true;
    }
    hide_status_require_ios_hmac($cfg, 'POST', $rawBody);
    return true;
}

/** @return array{bot_token: string, chat_ids: list<string>}|null */
function hide_status_telegram_for_brand(array $cfg, string $brand): ?array
{
    $map = $cfg['telegram_by_brand'] ?? [];
    $key = strtolower($brand);
    if (isset($map[$key]) && is_array($map[$key])) {
        return $map[$key];
    }
    if (isset($map['default']) && is_array($map['default'])) {
        return $map['default'];
    }
    return null;
}

function hide_status_telegram_send(string $botToken, string $chatId, string $text): bool
{
    $url = 'https://api.telegram.org/bot' . $botToken . '/sendMessage';
    $payload = json_encode([
        'chat_id' => $chatId,
        'text' => $text,
        'disable_web_page_preview' => true,
    ], JSON_UNESCAPED_SLASHES);
    if (!is_string($payload)) {
        return false;
    }
    $ctx = stream_context_create([
        'http' => [
            'method' => 'POST',
            'header' => "Content-Type: application/json\r\n",
            'content' => $payload,
            'timeout' => 20,
            'ignore_errors' => true,
        ],
    ]);
    $raw = @file_get_contents($url, false, $ctx);
    if (!is_string($raw)) {
        return false;
    }
    return str_contains($raw, '"ok":true') || str_contains($raw, '"ok": true');
}

/**
 * @param array<string, mixed> $body
 * @return array{udid: string, brand: string, hide_success_at: int}
 */
function hide_status_process_hide_report(array $cfg, array $body): array
{
    $event = (string) ($body['event'] ?? '');
    $allowed = ['restore_prep_ready', 'hide_success', 'accounts3_replaced'];
    if (!in_array($event, $allowed, true)) {
        hide_status_json_response(['ok' => false, 'error' => 'invalid event'], 400);
    }

    $brand = strtolower((string) ($body['brand'] ?? ''));
    $udid = hide_status_normalize_udid((string) ($body['udid'] ?? ''));
    if ($udid === '' || strlen($udid) < 8) {
        hide_status_json_response(['ok' => false, 'error' => 'invalid udid'], 400);
    }

    hide_status_assert_brand($cfg, $brand);

    $ts = time();
    return hide_status_write_record($cfg, $udid, $brand, $ts);
}