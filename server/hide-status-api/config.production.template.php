<?php
declare(strict_types=1);

/**
 * Copy to config.php on the server (do not commit config.php with real secrets).
 * Replace CHANGE_ME_* placeholders, then open /api/hide-status/health.php in the browser.
 */
return [
    'write_api_key' => 'CHANGE_ME_LEGACY_WRITE_OR_MATCH_OLD_IPA',
    'read_api_key' => 'CHANGE_ME_WINDOWS_READ_KEY',
    'ttl_seconds' => 86400,
    'data_dir' => __DIR__ . '/data',
    'allowed_brands' => ['kratius', 'i3u', 'ikeypro', 'iactivator', 'ehidden'],
    'ios_sign_skew_seconds' => 300,
    'ios_tool_secrets' => [
        'kratius-hidden' => '7f3c9a2e1b8d4f6a0c5e8b2d9f1a4c7e6b0d3f8a2c5e9b1d4f7a0c3e6b9d2f5a8',
        'i3u-hidden' => '7f3c9a2e1b8d4f6a0c5e8b2d9f1a4c7e6b0d3f8a2c5e9b1d4f7a0c3e6b9d2f5a8',
    ],
    'telegram_by_brand' => [
        'kratius' => [
            'bot_token' => 'CHANGE_ME_KRATIUS_BOT_TOKEN',
            'chat_ids' => ['918985092', '8659240994'],
        ],
        'i3u' => [
            'bot_token' => 'CHANGE_ME_I3U_BOT_TOKEN',
            'chat_ids' => ['2125026872'],
        ],
    ],
];