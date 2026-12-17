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

function hide_status_dash(string $value): string
{
    $v = trim($value);
    return $v === '' ? '' : $v;
}

/** First non-empty trimmed value from body keys (treats explicit "" as empty for fallback). */
function hide_status_first_nonempty(array $body, string ...$keys): string
{
    foreach ($keys as $key) {
        $v = trim((string) ($body[$key] ?? ''));
        if ($v !== '') {
            return $v;
        }
    }
    return '';
}

/** Split serial vs UDID when older clients sent factory serial in `udid`. */
function hide_status_normalize_notify_identity(array $body): array
{
    $serial = strtoupper(hide_status_first_nonempty($body, 'serial', 'sn'));
    $udid = trim((string) ($body['udid'] ?? ''));
    if ($udid !== '' && strlen($udid) < 20 && !str_contains($udid, '-')) {
        if ($serial === '') {
            $serial = strtoupper($udid);
        }
        $udid = '';
    }
    return ['serial' => $serial, 'udid' => $udid];
}

function hide_status_thaigsm_data_dir(): string
{
    foreach ([__DIR__ . '/../data', dirname(__DIR__) . '/data'] as $dir) {
        if (is_dir($dir)) {
            return $dir;
        }
    }
    return __DIR__ . '/../data';
}

function hide_status_maybe_load_thaigsm_logger(): void
{
    static $loaded = false;
    if ($loaded) {
        return;
    }
    $path = dirname(__DIR__) . '/logger.php';
    if (is_file($path)) {
        require_once $path;
    }
    $loaded = true;
}

function hide_status_lookup_udid_from_bindings(string $serial): string
{
    $serial = strtoupper(trim($serial));
    if ($serial === '') {
        return '';
    }
    $path = hide_status_thaigsm_data_dir() . '/serial_bindings.json';
    if (!is_file($path)) {
        return '';
    }
    $json = json_decode((string) file_get_contents($path), true);
    if (!is_array($json)) {
        return '';
    }
    return trim((string) ($json[$serial] ?? ''));
}

/** @return array{udid: string, user: string, imei: string} */
function hide_status_lookup_thaigsm_device_meta(string $serial): array
{
    $serial = strtoupper(trim($serial));
    $meta = ['udid' => '', 'user' => '', 'imei' => ''];
    if ($serial === '') {
        return $meta;
    }

    $meta['udid'] = hide_status_lookup_udid_from_bindings($serial);

    $ordersPath = hide_status_thaigsm_data_dir() . '/orders.json';
    if (is_file($ordersPath)) {
        $orders = json_decode((string) file_get_contents($ordersPath), true);
        if (is_array($orders)) {
            $best = null;
            $bestTs = 0;
            foreach ($orders as $order) {
                if (!is_array($order)) {
                    continue;
                }
                if (strtoupper(trim((string) ($order['serial'] ?? ''))) !== $serial) {
                    continue;
                }
                $ts = (int) ($order['created_at'] ?? 0);
                if ($ts >= $bestTs) {
                    $bestTs = $ts;
                    $best = $order;
                }
            }
            if (is_array($best)) {
                if ($meta['udid'] === '') {
                    $meta['udid'] = trim((string) ($best['udid'] ?? ''));
                }
                $user = trim((string) ($best['account_name'] ?? $best['customer_name'] ?? $best['customer'] ?? ''));
                if ($user !== '') {
                    $meta['user'] = $user;
                }
            }
        }
    }

    hide_status_maybe_load_thaigsm_logger();
    if (function_exists('tg_main_db')) {
        $pdo = tg_main_db();
        if ($pdo instanceof PDO) {
            try {
                $stmt = $pdo->prepare(
                    'SELECT o.imei, o.bound_serial, o.bound_fingerprint, u.email, u.name
                     FROM imei_orders o
                     LEFT JOIN users u ON u.id = o.user_id
                     WHERE (UPPER(o.bound_serial) = :sn OR UPPER(o.imei) = :sn2)
                     ORDER BY o.id DESC
                     LIMIT 1'
                );
                $stmt->execute([':sn' => $serial, ':sn2' => $serial]);
                $row = $stmt->fetch(PDO::FETCH_ASSOC);
                if (is_array($row)) {
                    if ($meta['udid'] === '') {
                        $fp = trim((string) ($row['bound_fingerprint'] ?? ''));
                        if (strlen($fp) >= 20 && str_contains($fp, '-')) {
                            $meta['udid'] = $fp;
                        }
                    }
                    $imeiRaw = trim((string) ($row['imei'] ?? ''));
                    $imeiDigits = preg_replace('/\D+/', '', $imeiRaw) ?? '';
                    if ($meta['imei'] === '' && strlen($imeiDigits) >= 14 && strlen($imeiDigits) <= 17) {
                        $meta['imei'] = $imeiDigits;
                    }
                    if ($meta['user'] === '') {
                        $email = trim((string) ($row['email'] ?? ''));
                        $name = trim((string) ($row['name'] ?? ''));
                        $meta['user'] = $email !== '' ? $email : $name;
                    }
                }
            } catch (Throwable $e) {
                // optional enrichment
            }
        }
    }

    return $meta;
}

/** @param array<string, mixed> $body */
function hide_status_enrich_notify_body(array $body): array
{
    $identity = hide_status_normalize_notify_identity($body);
    $serial = $identity['serial'];
    if ($serial === '') {
        return $body;
    }
    $meta = hide_status_lookup_thaigsm_device_meta($serial);
    if (trim((string) ($body['udid'] ?? '')) === '' && $meta['udid'] !== '') {
        $body['udid'] = $meta['udid'];
    }
    if (trim((string) ($body['user'] ?? '')) === '' && $meta['user'] !== '') {
        $body['user'] = $meta['user'];
    }
    if (trim((string) ($body['imei'] ?? '')) === '' && $meta['imei'] !== '') {
        $body['imei'] = $meta['imei'];
    }
    return $body;
}

function hide_status_format_notify_time(string $isoTime = ''): string
{
    try {
        $dt = $isoTime !== ''
            ? new DateTimeImmutable($isoTime)
            : new DateTimeImmutable('now', new DateTimeZone('UTC'));
        $dt = $dt->setTimezone(new DateTimeZone('Asia/Bangkok'));
        return $dt->format('H:i:s d/m/Y');
    } catch (Throwable $e) {
        return gmdate('H:i:s d/m/Y');
    }
}

/** @param array<string, mixed> $body */
function hide_status_client_ip(): string
{
    foreach (['HTTP_CF_CONNECTING_IP', 'HTTP_X_FORWARDED_FOR', 'REMOTE_ADDR'] as $key) {
        $raw = (string) ($_SERVER[$key] ?? '');
        if ($raw === '') {
            continue;
        }
        $ip = trim(explode(',', $raw)[0]);
        if ($ip !== '') {
            return $ip;
        }
    }
    return '';
}

function hide_status_lookup_country(string $ip): string
{
    if ($ip === '' || $ip === '127.0.0.1' || str_starts_with($ip, '10.') || str_starts_with($ip, '192.168.')) {
        return '';
    }
    $url = 'http://ip-api.com/json/' . rawurlencode($ip) . '?fields=status,country';
    $ctx = stream_context_create(['http' => ['timeout' => 2, 'ignore_errors' => true]]);
    $raw = @file_get_contents($url, false, $ctx);
    if (!is_string($raw)) {
        return '';
    }
    $json = json_decode($raw, true);
    if (!is_array($json) || ($json['status'] ?? '') !== 'success') {
        return '';
    }
    return hide_status_dash((string) ($json['country'] ?? ''));
}

/**
 * Telegram template: V-Tool APP Hidden (multi-line status card).
 *
 * @param array<string, mixed> $body
 */
function hide_status_format_vtool_hidden_message(array $body, string $modulesFallback = ''): string
{
    $body = hide_status_enrich_notify_body($body);
    $status = strtoupper(hide_status_dash((string) ($body['status'] ?? 'SUCCESS')));
    if ($status === '') {
        $status = 'SUCCESS';
    }
    $timeLine = hide_status_format_notify_time((string) ($body['time'] ?? ''));
    $modules = hide_status_dash((string) ($body['modules'] ?? ''));
    if ($modules === '') {
        $modules = $modulesFallback;
    }
    $ip = hide_status_dash((string) ($body['client_ip'] ?? ''));
    if ($ip === '') {
        $ip = hide_status_client_ip();
    }
    $country = hide_status_dash((string) ($body['country'] ?? ''));
    if ($country === '' && $ip !== '') {
        $country = hide_status_lookup_country($ip);
    }

    $identity = hide_status_normalize_notify_identity($body);
    $serialLine = hide_status_dash($identity['serial']);
    $udidLine = hide_status_dash($identity['udid']);
    $ipLine = $ip;
    if ($ipLine !== '') {
        $ipLine = '[' . $ipLine . '](https://' . $ipLine . '/)';
    }

    $lines = [
        '🔓 V-Tool APP Hidden',
        '✅ Status: ' . $status,
        '📅 Time: ' . $timeLine,
        '📱 Device: ' . hide_status_dash((string) ($body['device_name'] ?? '')),
        '🏷️ Product: ' . hide_status_dash((string) ($body['product_type'] ?? $body['model'] ?? '')),
        '🍎 iOS: ' . hide_status_dash((string) ($body['ios_version'] ?? $body['ios'] ?? '')),
        '🔢 Serial: ' . $serialLine,
        '👤 User: ' . hide_status_dash((string) ($body['user'] ?? '')),
        '📲 IMEI: ' . hide_status_dash((string) ($body['imei'] ?? '')),
        '🆔 UDID: ' . $udidLine,
        '🧩 Modules: ' . $modules,
        '🌐 IP: ' . $ipLine,
        '🌍 Country: ' . $country,
    ];
    return implode("\n", $lines);
}

function hide_status_telegram_send(string $botToken, string $chatId, string $text): bool
{
    $url = 'https://api.telegram.org/bot' . $botToken . '/sendMessage';
    $payload = json_encode([
        'chat_id' => $chatId,
        'text' => $text,
        'parse_mode' => 'Markdown',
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