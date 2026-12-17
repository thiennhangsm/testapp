<?php
declare(strict_types=1);

return [
    // Legacy: Windows tools use read_api_key. iOS IPAs should use HMAC (ios_tool_secrets), not write_api_key.
    'write_api_key' => 'CHANGE_ME_WRITE_KEY_LEGACY_CURL_ONLY',
    'read_api_key' => 'CHANGE_ME_READ_KEY_FOR_WINDOWS',
    'ttl_seconds' => 86400,
    'data_dir' => __DIR__ . '/data',
    'allowed_brands' => ['kratius', 'i3u', 'ikeypro', 'iactivator', 'ehidden', 'vtool'],
    'ios_sign_skew_seconds' => 300,

    // Must match KratiusProc toolApiId + ObfuscatedSecrets tool secret in the IPA.
    'ios_tool_secrets' => [
        'kratius-hidden' => 'CHANGE_ME_SAME_AS_MAKER_TOOL_SECRET',
        'i3u-hidden' => 'CHANGE_ME_I3U_TOOL_SECRET',
        'vtool-hidden' => 'CHANGE_ME_VTOOL_IPA_TOOL_SECRET',
    ],

    // Telegram bots live on the server only (not in the IPA).
    'telegram_by_brand' => [
        'default' => [
            'bot_token' => 'KRATIUS_BOT_TOKEN',
            'chat_ids' => ['918985092', '8659240994'],
        ],
        'kratius' => [
            'bot_token' => 'KRATIUS_BOT_TOKEN',
            'chat_ids' => ['918985092', '8659240994'],
        ],
        'ikeypro' => [
            'bot_token' => 'KRATIUS_BOT_TOKEN',
            'chat_ids' => ['918985092', '8659240994'],
        ],
        'iactivator' => [
            'bot_token' => 'KRATIUS_BOT_TOKEN',
            'chat_ids' => ['918985092', '8659240994'],
        ],
        'ehidden' => [
            'bot_token' => 'KRATIUS_BOT_TOKEN',
            'chat_ids' => ['918985092', '8659240994'],
        ],
        'i3u' => [
            'bot_token' => 'I3U_BOT_TOKEN',
            'chat_ids' => ['2125026872'],
        ],
        'vtool' => [
            'bot_token' => 'VTOOL_BOT_TOKEN',
            'chat_ids' => ['CHANGE_ME_CHAT_ID'],
        ],
    ],
];