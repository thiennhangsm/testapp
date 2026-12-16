# Restore prep API (PHP) — Mac iOS + Windows

All four Windows tools (**Kratius**, **i3U**, **iKeypro**, **i-Activator**) and each branded IPA share one server API.  
**No VPN** is required for this handshake.

1. Windows **Install** puts the IPA on the phone.  
2. The IPA runs the on-device **restore prep** trick (step 1).  
3. The IPA **POSTs** `restore_prep_ready` when prep succeeds.  
4. Windows **polls** until `ready: true`, then enables **Hide Account** to restore the **prebuilt** backup (step 2).

## Upload on server

1. Upload the whole `hide-status-api` folder to your host, e.g.  
   `https://kratius.com/api/hide-status/`
2. Copy `config.example.php` → `config.php`
3. Set strong random `write_api_key` (iOS only) and `read_api_key` (Windows only)
4. Ensure `data/` is writable by PHP (`chmod 750` on `data`, owned by web user)
5. Require **HTTPS** in production

**Public URLs (example base `https://kratius.com/api/hide-status/`):**

| Script | Who | Method |
|--------|-----|--------|
| `hide-report.php` | iOS app after restore prep succeeds | POST JSON |
| `hide-status.php` | Windows app (poll) | GET |
| `hide-consume.php` | Windows after restore starts (optional) | POST JSON |

---

## For Mac / iOS (IPA)

When the on-device **restore prep** trick finishes successfully (user-visible success in the app):

**POST** `https://YOUR-DOMAIN/.../hide-report.php`  
**Content-Type:** `application/json`

```json
{
  "api_key": "SAME_AS_write_api_key_IN_config.php",
  "event": "restore_prep_ready",
  "brand": "kratius",
  "udid": "00008101-001270340110801E",
  "ios_version": "27.2.1",
  "app_build": "34"
}
```

(`hide_success` is still accepted as an alias for older builds.)

**`brand` must be one of:** `kratius` | `i3u` | `ikeypro` | `iactivator`  
(use the value for that IPA build — same ids as Windows `Brand` builds)

**`udid`:** device UDID (40 hex or `XXXXXXXX-XXXXXXXXXXXXXXXX` form, lower case is fine)

**Success response (200):**

```json
{ "ok": true, "udid": "...", "brand": "kratius", "hide_success_at": 1733962800 }
```

Call once per successful prep (retries with same payload are OK; overwrites timestamp).

Swift sketch:

```swift
struct HideReport: Encodable {
    let api_key: String
    let event: String = "restore_prep_ready"
    let brand: String
    let udid: String
    let ios_version: String
    let app_build: String
}
// URLSession.shared.dataTask POST to hide-report.php
```

Embed `write_api_key` per brand in the IPA (or one key for all brands if you prefer).

---

## For Windows (after you send the live base URL)

After PC **Install** finishes, poll every **3–5 seconds** (do not enable Hide Account until ready):

**GET**  
`https://YOUR-DOMAIN/.../hide-status.php?udid={UDID}&brand={brand}`  

**Header:** `X-Hide-Status-Key: {read_api_key from config.php}`

**Not ready:**

```json
{ "ok": true, "ready": false, "udid": "...", "brand": "kratius" }
```

**Ready (enable Hide Account button):**

```json
{ "ok": true, "ready": true, "udid": "...", "brand": "kratius", "hide_success_at": 1733962800 }
```

Optional after user starts restore:

**POST** `hide-consume.php` with same header and body `{ "udid", "brand" }` to clear the flag.

---

## End-to-end flow

```mermaid
sequenceDiagram
  participant PC as Windows tool
  participant S as PHP server
  participant iOS as Hidden IPA

  PC->>PC: Install IPA + pairing
  PC->>S: GET hide-status (ready false)
  iOS->>iOS: Restore prep trick, Success
  iOS->>S: POST hide-report restore_prep_ready
  PC->>S: GET hide-status (ready true)
  PC->>PC: Enable Hide Account
  PC->>PC: idevicebackup2 restore
  PC->>S: POST hide-consume optional
```

---

## Security notes

- Never ship `write_api_key` in Windows builds; only in IPA (or server-mediated auth later).
- `read_api_key` in Windows is acceptable for a status flag (no PII in response).
- Records expire after `ttl_seconds` (default 24h).
- Status files live in `data/` as hashed JSON — not web-accessible if `.htaccess` is applied.

---

## Test with curl

```bash
# Report (iOS)
curl -sS -X POST "https://YOUR-DOMAIN/.../hide-report.php" \
  -H "Content-Type: application/json" \
  -d '{"api_key":"WRITE_KEY","event":"restore_prep_ready","brand":"kratius","udid":"00008101-001270340110801e"}'

# Poll (Windows)
curl -sS "https://YOUR-DOMAIN/.../hide-status.php?udid=00008101-001270340110801e&brand=kratius" \
  -H "X-Hide-Status-Key: READ_KEY"
```

When you have the live base URL, send it and we wire Windows polling + only enable **Hide Account** when `ready === true`.