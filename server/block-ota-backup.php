<?php
declare(strict_types=1);

/**
 * Serves the Block OTA backup directory:
 *   /home/u570015677/domains/thaigsmpro.com/public_html/public/ThaiGSMHidden/backup/55ccb785a5396f9fc65096f178e7d1648778cbc7/
 * Upload this file to:
 *   /home/u570015677/domains/thaigsmpro.com/public_html/public/ThaiGSMHidden/block-ota-backup.php
 */

$backupId = '55ccb785a5396f9fc65096f178e7d1648778cbc7';
$baseDir = realpath(__DIR__ . '/backup/' . $backupId);
if ($baseDir === false || !is_dir($baseDir)) {
    http_response_code(404);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode(['ok' => false, 'error' => 'Backup directory missing on server']);
    exit;
}

$action = (string)($_GET['action'] ?? 'manifest');

if ($action === 'bundle') {
    if (!class_exists('ZipArchive')) {
        http_response_code(501);
        header('Content-Type: application/json; charset=utf-8');
        echo json_encode(['ok' => false, 'error' => 'ZipArchive unavailable — use action=manifest']);
        exit;
    }
    $cacheZip = rtrim(sys_get_temp_dir(), '/\\') . '/vtool_block_ota_' . $backupId . '.zip';
    $manifestMtime = @filemtime($baseDir . '/Manifest.db') ?: time();
    if (!is_file($cacheZip) || @filemtime($cacheZip) < $manifestMtime) {
        $tmpZip = $cacheZip . '.tmp.' . bin2hex(random_bytes(4));
        $zip = new ZipArchive();
        if ($zip->open($tmpZip, ZipArchive::CREATE | ZipArchive::OVERWRITE) !== true) {
            http_response_code(500);
            header('Content-Type: application/json; charset=utf-8');
            echo json_encode(['ok' => false, 'error' => 'Cannot create zip bundle']);
            exit;
        }
        $it = new RecursiveIteratorIterator(
            new RecursiveDirectoryIterator($baseDir, FilesystemIterator::SKIP_DOTS)
        );
        foreach ($it as $fileInfo) {
            if (!$fileInfo->isFile()) {
                continue;
            }
            $full = $fileInfo->getPathname();
            $rel = ltrim(str_replace('\\', '/', substr($full, strlen($baseDir))), '/');
            $zip->addFile($full, $rel);
        }
        $zip->close();
        @rename($tmpZip, $cacheZip);
    }

    header('Content-Type: application/zip');
    header('Content-Disposition: attachment; filename="' . $backupId . '.zip"');
    header('Content-Length: ' . filesize($cacheZip));
    header('Cache-Control: no-store');
    readfile($cacheZip);
    exit;
}

if ($action === 'file') {
    $rel = str_replace('\\', '/', (string)($_GET['path'] ?? ''));
    $rel = ltrim($rel, '/');
    if ($rel === '' || str_contains($rel, '..') || str_contains($rel, "\0")) {
        http_response_code(400);
        header('Content-Type: application/json; charset=utf-8');
        echo json_encode(['ok' => false, 'error' => 'Invalid path']);
        exit;
    }
    $target = realpath($baseDir . '/' . $rel);
    if ($target === false || !str_starts_with($target, $baseDir . DIRECTORY_SEPARATOR) || !is_file($target)) {
        http_response_code(404);
        header('Content-Type: application/json; charset=utf-8');
        echo json_encode(['ok' => false, 'error' => 'File not found']);
        exit;
    }
    header('Content-Type: application/octet-stream');
    header('Content-Length: ' . filesize($target));
    header('Cache-Control: no-store');
    readfile($target);
    exit;
}

$files = [];
$it = new RecursiveIteratorIterator(
    new RecursiveDirectoryIterator($baseDir, FilesystemIterator::SKIP_DOTS)
);
foreach ($it as $fileInfo) {
    if (!$fileInfo->isFile()) {
        continue;
    }
    $full = $fileInfo->getPathname();
    $rel = ltrim(str_replace('\\', '/', substr($full, strlen($baseDir))), '/');
    $files[] = [
        'rel' => $rel,
        'size' => $fileInfo->getSize(),
    ];
}
usort($files, static fn(array $a, array $b): int => strcmp($a['rel'], $b['rel']));

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
echo json_encode([
    'ok' => true,
    'backup_id' => $backupId,
    'count' => count($files),
    'files' => $files,
], JSON_UNESCAPED_SLASHES);
