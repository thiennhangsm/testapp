# Restore prep API (PHP) — Mac iOS + Windows

All four Windows tools (**Kratius**, **i3U**, **iKeypro**, **i-Activator**) and each branded IPA share one server API.  
**No VPN** is required for this handshake.

1. Windows **Install** puts the IPA on the phone.  
2. The IPA runs the on-device **restore prep** trick (step 1).  
3. The IPA **POSTs** `restore_prep_ready` when prep succeeds.  
4. Windows **polls** until `ready: true`, then enables **Hide Account** to restore the **prebuilt** backup (step 2).

## Upload on server

1. Upload the whole `server/hide-status-api` folder from this repo to your host:  
   `https://kratius.com/api/hide-status/`
2. Copy `config.example.php` → `config.php` and set:
   - `read_api_key` (Windows poll only)
   - `ios_tool_secrets` (`kratius-hidden` / `i3u-hidden` — same HMAC secret as Maker / IPA `toolApiSecret`)
   - `telegram_by_brand` (bot tokens **server only**; not in the IPA)
   - Optional legacy `write_api_key` for manual curl tests only
3. Ensure `data/` is writable by PHP (`chmod 750` on `data`, owned by web user)
4. Require **HTTPS** in production (`ios-notify.php` + signed `hide-report.php` included in folder)

**Public URLs (base `https://kratius.com/api/hide-status/`):**

| Script | Who | Method |
|--------|-----|--------|
| `hide-report.php` | iOS app (HMAC signed JSON, no write key on phone) | POST JSON |
| `ios-notify.php` | iOS app → server → Telegram | POST JSON |
| `hide-status.php` | Windows app (poll) | GET |
| `hide-consume.php` | Windows after restore starts (optional) | POST JSON |

**i3U Tools Hidden IPA:** brand `i3u` — deploy the **same** `server/hide-status-api` folder to  
`https://api.skynet-tool.com/27hidden/api/hide-status/` with an `i3u` Telegram block in `config.php`.

**Windows poll:** `GET https://kratius.com/api/hide-status/hide-status.php?udid={UDID}&brand=i3u` with header `X-Hide-Status-Key: {read_api_key}`.

### Test with curl

```bash
# Report (iOS / manual test) — same host as the IPA
curl -sS -X POST "https://kratius.com/api/hide-status/hide-report.php" \
  -H "Content-Type: application/json" \
  -d '{"api_key":"WRITE_KEY","event":"restore_prep_ready","brand":"i3u","udid":"00008101-001270340110801e"}'

# Poll (Windows)
curl -sS "https://kratius.com/api/hide-status/hide-status.php?udid=00008101-001270340110801e&brand=i3u" \
  -H "X-Hide-Status-Key: READ_KEY"
```

Full JSON bodies and flow: `docs/README-HIDE-STATUS-API-full.md`.