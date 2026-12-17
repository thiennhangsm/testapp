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

function hide_status_normalize_imei_digits(string $raw, string $serial = ''): string
{
    $raw = trim($raw);
    if ($raw === '') {
        return '';
    }
    $serial = strtoupper(trim($serial));
    if ($serial !== '' && strtoupper($raw) === $serial) {
        return '';
    }
    if (preg_match('/[A-Fa-f]/', $raw)) {
        return '';
    }
    $digits = preg_replace('/\D+/', '', $raw) ?? '';
    if (strlen($digits) < 14 || strlen($digits) > 17) {
        return '';
    }
    if ($serial !== '') {
        $snDigits = preg_replace('/\D+/', '', $serial) ?? '';
        if ($snDigits !== '' && $digits === $snDigits) {
            return '';
        }
    }
    return $digits;
}

function hide_status_serial_extra_meta_path(): string
{
    return hide_status_thaigsm_data_dir() . '/serial_extra_meta.json';
}

/** @return array{imei?: string} */
function hide_status_read_serial_extra_meta(string $serial): array
{
    $serial = strtoupper(trim($serial));
    if ($serial === '') {
        return [];
    }
    $path = hide_status_serial_extra_meta_path();
    if (!is_file($path)) {
        return [];
    }
    $json = json_decode((string) file_get_contents($path), true);
    if (!is_array($json)) {
        return [];
    }
    $row = $json[$serial] ?? null;
    return is_array($row) ? $row : [];
}

function hide_status_persist_serial_imei(string $serial, string $imei): void
{
    $serial = strtoupper(trim($serial));
    $imei = hide_status_normalize_imei_digits($imei, $serial);
    if ($serial === '' || $imei === '') {
        return;
    }
    $path = hide_status_serial_extra_meta_path();
    $json = [];
    if (is_file($path)) {
        $decoded = json_decode((string) file_get_contents($path), true);
        if (is_array($decoded)) {
            $json = $decoded;
        }
    }
    $prev = is_array($json[$serial] ?? null) ? $json[$serial] : [];
    if (($prev['imei'] ?? '') === $imei) {
        return;
    }
    $json[$serial] = array_merge($prev, ['imei' => $imei, 'updated_at' => gmdate('c')]);
    file_put_contents($path, json_encode($json, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES), LOCK_EX);
}

/** Panel user label from Laravel `users` (never bank `account_name` on payment orders). */
function hide_status_panel_user_label(string $email, string $name): string
{
    $email = trim($email);
    $name = trim($name);
    if ($email !== '' && str_contains($email, '@')) {
        return $email;
    }
    return $name;
}

/** @return array{udid: string, user: string, imei: string} */
function hide_status_lookup_thaigsm_device_meta(string $serial, string $udidHint = ''): array
{
    $serial = strtoupper(trim($serial));
    $udidHint = strtolower(trim($udidHint));
    $meta = ['udid' => '', 'user' => '', 'imei' => ''];
    if ($serial === '') {
        return $meta;
    }

    $meta['udid'] = hide_status_lookup_udid_from_bindings($serial);

    hide_status_maybe_load_thaigsm_logger();
    if (function_exists('tg_main_db')) {
        $pdo = tg_main_db();
        if ($pdo instanceof PDO) {
            try {
                $licenseStmt = $pdo->prepare(
                    'SELECT l.imei, l.imei2, l.fingerprint, u.email, u.name
                     FROM licenses l
                     LEFT JOIN imei_orders o ON o.id = l.order_id
                     LEFT JOIN users u ON u.id = o.user_id
                     WHERE UPPER(l.serial) = :sn
                     ORDER BY l.id DESC
                     LIMIT 1'
                );
                $licenseStmt->execute([':sn' => $serial]);
                $license = $licenseStmt->fetch(PDO::FETCH_ASSOC);
                if (is_array($license)) {
                    foreach (['imei', 'imei2'] as $col) {
                        $imei = hide_status_normalize_imei_digits((string) ($license[$col] ?? ''), $serial);
                        if ($imei !== '') {
                            $meta['imei'] = $imei;
                            break;
                        }
                    }
                    $panelUser = hide_status_panel_user_label(
                        (string) ($license['email'] ?? ''),
                        (string) ($license['name'] ?? '')
                    );
                    if ($panelUser !== '') {
                        $meta['user'] = $panelUser;
                    }
                    if ($meta['udid'] === '') {
                        $fp = trim((string) ($license['fingerprint'] ?? ''));
                        if (strlen($fp) >= 20 && str_contains($fp, '-')) {
                            $meta['udid'] = $fp;
                        }
                    }
                }

                $orderSql = 'SELECT o.imei, o.bound_serial, o.bound_fingerprint, u.email, u.name
                     FROM imei_orders o
                     LEFT JOIN users u ON u.id = o.user_id
                     WHERE UPPER(o.bound_serial) = :sn';
                $params = [':sn' => $serial];
                if ($udidHint !== '' && strlen($udidHint) >= 20) {
                    $orderSql .= ' OR LOWER(o.bound_fingerprint) = :udid';
                    $params[':udid'] = $udidHint;
                }
                $orderSql .= ' ORDER BY o.id DESC LIMIT 1';
                $stmt = $pdo->prepare($orderSql);
                $stmt->execute($params);
                $row = $stmt->fetch(PDO::FETCH_ASSOC);
                if (is_array($row)) {
                    if ($meta['udid'] === '') {
                        $fp = trim((string) ($row['bound_fingerprint'] ?? ''));
                        if (strlen($fp) >= 20 && str_contains($fp, '-')) {
                            $meta['udid'] = $fp;
                        }
                    }
                    if ($meta['imei'] === '') {
                        $imei = hide_status_normalize_imei_digits((string) ($row['imei'] ?? ''), $serial);
                        if ($imei !== '') {
                            $meta['imei'] = $imei;
                        }
                    }
                    $panelUser = hide_status_panel_user_label(
                        (string) ($row['email'] ?? ''),
                        (string) ($row['name'] ?? '')
                    );
                    if ($panelUser !== '') {
                        $meta['user'] = $panelUser;
                    }
                }
            } catch (Throwable $e) {
                // optional enrichment
            }
        }
    }

    $extra = hide_status_read_serial_extra_meta($serial);
    if ($meta['imei'] === '' && isset($extra['imei'])) {
        $imei = hide_status_normalize_imei_digits((string) $extra['imei'], $serial);
        if ($imei !== '') {
            $meta['imei'] = $imei;
        }
    }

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
            if (is_array($best) && $meta['udid'] === '') {
                $meta['udid'] = trim((string) ($best['udid'] ?? ''));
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
    $udid = trim((string) ($body['udid'] ?? ''));
    $meta = hide_status_lookup_thaigsm_device_meta($serial, $udid);
    if ($udid === '' && $meta['udid'] !== '') {
        $body['udid'] = $meta['udid'];
    }
    $clientImei = hide_status_normalize_imei_digits((string) ($body['imei'] ?? ''), $serial);
    if ($clientImei !== '') {
        $body['imei'] = $clientImei;
        hide_status_persist_serial_imei($serial, $clientImei);
    } elseif ($meta['imei'] !== '') {
        $body['imei'] = $meta['imei'];
    } else {
        $body['imei'] = '';
    }
    if ($meta['user'] !== '') {
        $body['user'] = $meta['user'];
    } else {
        $body['user'] = '';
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

function hide_status_sanitize_serial_for_log_file(string $serial): string
{
    $serial = strtoupper(trim($serial));
    if ($serial === '' || !preg_match('/^[A-Z0-9]{6,20}$/', $serial)) {
        return '';
    }
    return $serial;
}

function hide_status_device_run_logs_dir(): string
{
    $dir = hide_status_thaigsm_data_dir() . '/run_logs_by_serial';
    if (!is_dir($dir)) {
        mkdir($dir, 0750, true);
    }
    return $dir;
}

function hide_status_laravel_sqlite_path(): ?string
{
    foreach ([
        dirname(__DIR__, 3) . '/database/database.sqlite',
        dirname(__DIR__, 2) . '/../../database/database.sqlite',
    ] as $path) {
        if (is_file($path)) {
            return $path;
        }
    }
    return null;
}

function hide_status_insert_telemetry_log(
    string $tag,
    string $level,
    string $serial,
    string $model,
    string $message,
    array $payload,
    string $ip
): bool {
    $db = hide_status_laravel_sqlite_path();
    if ($db === null) {
        return false;
    }
    try {
        $pdo = new PDO('sqlite:' . $db, null, null, [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_TIMEOUT => 5,
        ]);
        $now = gmdate('Y-m-d H:i:s');
        $stmt = $pdo->prepare(
            'INSERT INTO telemetry_logs (tag, level, code, model, imei, serial, message, payload_json, ip_address, created_at, updated_at)
             VALUES (:tag, :level, :code, :model, :imei, :serial, :message, :payload_json, :ip, :created_at, :updated_at)'
        );
        $json = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $stmt->execute([
            ':tag' => mb_substr($tag, 0, 32),
            ':level' => mb_substr(strtoupper($level), 0, 16),
            ':code' => '',
            ':model' => mb_substr($model, 0, 128),
            ':imei' => '',
            ':serial' => mb_substr(strtoupper($serial), 0, 128),
            ':message' => mb_substr($message, 0, 4000),
            ':payload_json' => is_string($json) ? $json : '{}',
            ':ip' => mb_substr($ip, 0, 45),
            ':created_at' => $now,
            ':updated_at' => $now,
        ]);
        return true;
    } catch (Throwable $e) {
        return false;
    }
}

/**
 * Push IPA run log into Laravel telemetry_logs (admin /admin/logs UI).
 *
 * @param array<string, mixed> $entry
 */
function hide_status_mirror_device_run_to_admin(array $entry): void
{
    $flow = (string) ($entry['flow'] ?? 'run');
    $status = strtoupper((string) ($entry['status'] ?? 'unknown'));
    $level = $status === 'SUCCESS' ? 'INFO' : 'ERROR';
    $serial = strtoupper(trim((string) ($entry['serial'] ?? '')));
    $model = trim((string) ($entry['model'] ?? 'iPhone'));
    if ($model === '') {
        $model = 'iPhone';
    }
    $ip = (string) ($entry['client_ip'] ?? hide_status_client_ip());
    $build = trim((string) ($entry['app_build'] ?? ''));
    $ios = trim((string) ($entry['ios'] ?? ''));
    $caption = trim((string) ($entry['caption'] ?? $flow));
    if ($caption === '') {
        $caption = $flow;
    }

    $lines = [];
    if (isset($entry['lines']) && is_array($entry['lines'])) {
        foreach ($entry['lines'] as $line) {
            if (is_string($line) && trim($line) !== '') {
                $lines[] = trim($line);
            }
        }
    }

    $summary = sprintf(
        '[V-Tool IPA] %s · %s%s%s',
        $caption,
        $status,
        $ios !== '' ? ' | iOS ' . $ios : '',
        $build !== '' ? ' | build ' . $build : ''
    );
    $payloadBase = [
        'source' => 'device-run-log',
        'flow' => $flow,
        'status' => strtolower($status),
        'app_build' => $build,
        'ios' => $ios,
        'line_count' => count($lines),
    ];
    hide_status_insert_telemetry_log('VTOOL_IPA', $level, $serial, $model, $summary, $payloadBase, $ip);

    $slice = count($lines) > 35 ? array_slice($lines, -35) : $lines;
    foreach ($slice as $line) {
        hide_status_insert_telemetry_log(
            'VTOOL_IPA',
            $level,
            $serial,
            $model,
            mb_substr($line, 0, 500),
            $payloadBase + ['activity_line' => true],
            $ip
        );
    }
}

/**
 * @param array<string, mixed> $body
 * @return array<string, mixed>
 */
function hide_status_store_device_run_log(array $cfg, array $body): array
{
    $brand = strtolower((string) ($body['brand'] ?? ''));
    if ($brand !== '') {
        hide_status_assert_brand($cfg, $brand);
    }

    $identity = hide_status_normalize_notify_identity($body);
    $serial = hide_status_sanitize_serial_for_log_file($identity['serial']);
    $udid = hide_status_normalize_udid($identity['udid']);
    if ($serial === '' && ($udid === '' || strlen($udid) < 8)) {
        return ['ok' => false, 'error' => 'invalid device identity'];
    }
    if ($serial === '' && $udid !== '') {
        $bound = hide_status_lookup_udid_from_bindings(strtoupper((string) ($body['sn'] ?? '')));
        if ($bound !== '') {
            $udid = hide_status_normalize_udid($bound);
        }
    }

    $flow = preg_replace('/[^a-z0-9_-]/i', '', (string) ($body['flow'] ?? 'unknown'));
    if ($flow === '') {
        $flow = 'unknown';
    }
    $status = strtolower((string) ($body['status'] ?? 'unknown'));
    if (!in_array($status, ['success', 'failed', 'cancelled', 'unknown'], true)) {
        $status = 'unknown';
    }

    $linesRaw = $body['lines'] ?? [];
    $lines = [];
    if (is_array($linesRaw)) {
        foreach ($linesRaw as $line) {
            if (!is_string($line)) {
                continue;
            }
            $t = trim(str_replace(["\0", "\r"], '', $line));
            if ($t === '') {
                continue;
            }
            if (strlen($t) > 2000) {
                $t = substr($t, 0, 2000) . '…';
            }
            $lines[] = $t;
            if (count($lines) >= 400) {
                break;
            }
        }
    }

    $fileKey = $serial !== '' ? $serial : 'udid_' . substr(hash('sha256', $udid), 0, 16);
    $path = hide_status_device_run_logs_dir() . '/' . $fileKey . '.jsonl';

    $entry = [
        'ts' => gmdate('c'),
        'flow' => $flow,
        'caption' => hide_status_dash((string) ($body['caption'] ?? '')),
        'status' => $status,
        'brand' => $brand !== '' ? $brand : 'vtool',
        'serial' => $serial,
        'udid' => $udid,
        'model' => hide_status_dash((string) ($body['model'] ?? '')),
        'ios' => hide_status_dash((string) ($body['ios'] ?? $body['ios_version'] ?? '')),
        'app_build' => hide_status_dash((string) ($body['app_build'] ?? '')),
        'device_name' => hide_status_dash((string) ($body['device_name'] ?? '')),
        'product_type' => hide_status_dash((string) ($body['product_type'] ?? '')),
        'phase' => hide_status_dash((string) ($body['phase'] ?? '')),
        'client_ip' => hide_status_client_ip(),
        'line_count' => count($lines),
        'lines' => $lines,
    ];

    $written = file_put_contents($path, json_encode($entry, JSON_UNESCAPED_SLASHES) . "\n", FILE_APPEND | LOCK_EX);
    if ($written === false) {
        return ['ok' => false, 'error' => 'write failed'];
    }

    hide_status_maybe_load_thaigsm_logger();
    if (function_exists('thaigsm_log')) {
        thaigsm_log('device_run_log', [
            'serial' => $serial,
            'flow' => $flow,
            'status' => $status,
            'line_count' => count($lines),
        ]);
    }

    hide_status_mirror_device_run_to_admin($entry);

    return [
        'ok' => true,
        'serial' => $serial,
        'flow' => $flow,
        'status' => $status,
        'stored' => $fileKey,
    ];
}

/**
 * @return list<array<string, mixed>>
 */
function hide_status_read_device_run_logs(string $serial, int $limit): array
{
    $serial = hide_status_sanitize_serial_for_log_file($serial);
    if ($serial === '') {
        return [];
    }
    $path = hide_status_device_run_logs_dir() . '/' . $serial . '.jsonl';
    if (!is_file($path)) {
        return [];
    }
    $raw = file_get_contents($path);
    if (!is_string($raw) || $raw === '') {
        return [];
    }
    $rows = array_filter(explode("\n", trim($raw)), static fn (string $line): bool => $line !== '');
    if ($limit > 0 && count($rows) > $limit) {
        $rows = array_slice($rows, -$limit);
    }
    $out = [];
    foreach ($rows as $line) {
        $decoded = json_decode($line, true);
        if (is_array($decoded)) {
            $out[] = $decoded;
        }
    }
    return $out;
}