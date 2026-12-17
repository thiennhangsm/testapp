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