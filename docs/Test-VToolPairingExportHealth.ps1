param(
    [Parameter(Mandatory = $true)]
    [string] $PairingPath,
    [string] $DeviceUdid = ""
)

function Get-PlistText {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Pairing file not found: $Path"
    }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    # XML plist from KRATIUS / idevice; UTF-8 is typical.
    return [System.Text.Encoding]::UTF8.GetString($bytes)
}

$text = Get-PlistText -Path $PairingPath
$lockdown = ($text -match "HostCertificate") -and ($text -match "HostID") -and ($text -match "RootCertificate")
$hasRp = ($text -match "public_key") -and ($text -match "private_key") -and ($text -match "identifier")

$udidInFile = $null
if ($text -match "<key>UDID</key>\s*<string>([^<]+)</string>") {
    $udidInFile = $Matches[1].Trim()
}

$udidMatch = $false
if ($DeviceUdid -and $udidInFile) {
    $udidMatch = ($udidInFile -eq $DeviceUdid) -or ($udidInFile -ieq $DeviceUdid)
} elseif (-not $DeviceUdid -and $udidInFile) {
    $udidMatch = $null
}

$deviceNote = if ($DeviceUdid) { "device $DeviceUdid" } else { "device (no UDID passed — udid_match unchecked)" }

Write-Host "Merged lockdown + Remote Pairing plist check (local file)."
Write-Host ("Export health: lockdown={0} has_rppairing={1} udid_in_file={2} udid_match={3} ({4})" -f `
    $lockdown, $hasRp, [bool]$udidInFile, $(if ($null -eq $udidMatch) { "n/a" } else { $udidMatch }), $deviceNote)

if (-not $lockdown -or -not $hasRp) { exit 2 }
if ($DeviceUdid -and -not $udidMatch) { exit 3 }
exit 0