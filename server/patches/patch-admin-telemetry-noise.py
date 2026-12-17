#!/usr/bin/env python3
from pathlib import Path

path = Path("/home/u570015677/domains/thaigsmpro.com/public_html/app/Http/Controllers/Admin/AdminController.php")
text = path.read_text(encoding="utf-8")
if "isNoiseTelemetryLog" in text:
    print("already patched")
    raise SystemExit(0)
method = """
    private function isNoiseTelemetryLog(object $row): bool
    {
        $tag = strtoupper(trim((string) ($row->tag ?? '')));
        $msg = strtolower(trim((string) ($row->message ?? '')));
        if ($tag === 'VTOOLHIDDENPRO-PC' || $tag === 'VTOOL-HIDDEN-PC') {
            if (str_contains($msg, 'waiting for device process')) {
                return true;
            }
            if (str_contains($msg, 'ipa staged via usb')) {
                return true;
            }
        }
        return false;
    }

"""
needle = "    private function buildDeviceLogGroups(string $q = '')\n"
if needle not in text:
    raise SystemExit("needle not found")
text = text.replace(needle, method + needle, 1)
loop_needle = "        foreach ($rows as $l) {\n            $meta = is_string($l->payload_json)"
loop_insert = (
    "        foreach ($rows as $l) {\n"
    "            if ($this->isNoiseTelemetryLog($l)) {\n"
    "                continue;\n"
    "            }\n"
    "            $meta = is_string($l->payload_json)"
)
if loop_needle not in text:
    raise SystemExit("loop needle not found")
text = text.replace(loop_needle, loop_insert, 1)
path.write_text(text, encoding="utf-8")
print("patched ok")