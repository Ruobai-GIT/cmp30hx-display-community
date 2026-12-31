<#
.SYNOPSIS
Install a bridge that boots Rommel's CMP30HX Unlocker v1.1 first and chains to
the NOFLR CMP 30HX display EFI, which then starts Windows.

.DESCRIPTION
This script is an orchestrator only. It does not contain or redistribute any
Rommel binary. At run time it verifies the official CMP30HXUnlocker-v1.1.exe
SHA-256, extracts the eight payload files, installs them to the ESP, writes a
tx.ini whose chain_target points at the display EFI, and (by default) arms a
one-shot BootNext entry for the bridge.

It never flashes SPI, never writes OTP fuses, never modifies bootmgfw.efi, the
BCD, or \EFI\Boot\bootx64.efi.

.PARAMETER UnlockerExe
Path to the official CMP30HXUnlocker-v1.1.exe. If omitted, common locations
are searched and (for a real install) the official GitHub release is
downloaded.

.PARAMETER RommelEfi
Optional signed copy of Rommel's BOOTX64.EFI (for example a local Secure Boot
self-signed copy). Its normalized PE hash must match the official payload
unless -AllowCustomEfi is passed.

.PARAMETER EspDrive
ESP drive letter such as R:. Auto-detected when omitted.

.PARAMETER EnableMediaUnlock
Write \tu116-media.txt. Off by default: the display EFI already clears the
NVDEC/NVENC fuse shadows itself. Enable to also request Rommel's own path.

.PARAMETER EnableRebar
Write \tu116-rebar.txt (8 GiB ReBAR). Off by default.

.PARAMETER EnableTpcUnlock
Write \tu116-tpc-unlock.txt (dynamic 24 SM). Off by default: the display EFI
already unlocks all healthy TPCs (24 SM on the reference card).

.PARAMETER EnableGen3InEfi
Write \tu116-gen3.txt (Rommel in-EFI Gen3 stage). Off by default: Rommel's
Gen3 path can run a post-Gen3 FLR, which conflicts with the NOFLR display
design. Use the existing Windows CMP30HX-Gen3Speed task instead.

.PARAMETER PreserveFeatureMarkers
Do not manage the four tu116-*.txt markers; leave them exactly as found. By
default the bridge writes only the markers selected by the switches above and
removes the other three (backed up first).

.PARAMETER EnableRommelLog
Use a diagnostic tx.ini (output = normal, no_log = false, no_console = false)
instead of the silent ultrafast template.

.PARAMETER PersistInBootOrder
Put the bridge boot entry first in BootOrder for daily use and disable the
display installer's CMP30HX-DisplayBootNext task (it would otherwise re-arm a
display-only BootNext and skip Rommel on the next boot). Without this, only a
one-shot BootNext is armed; BootOrder is left unchanged so a failure falls back
to the existing boot flow. In one-shot mode a still-enabled CMP30HX-DisplayBootNext
task can overwrite BootNext on the next Windows startup; disable it or use
-PersistInBootOrder for a repeated chain.

.PARAMETER NoArm
Deploy files but do not create/change any UEFI boot entry.

.PARAMETER PlanOnly
Read-only preview. Does not write ESP files, registry, scheduled tasks, or
NVRAM. Payload extraction is checked in a temporary directory and removed.

.PARAMETER AllowUnverifiedHash
Allow an unlocker exe whose SHA-256 differs from the official v1.1.0 release.

.PARAMETER AllowCustomEfi
Allow a -RommelEfi whose normalized PE hash differs from the official payload.
#>
[CmdletBinding()]
param(
    [string]$UnlockerExe = '',
    [string]$RommelEfi = '',
    [string]$EspDrive = '',
    [string]$InstallDir = 'C:\ProgramData\cmp-display',
    [switch]$EnableMediaUnlock,
    [switch]$EnableRebar,
    [switch]$EnableTpcUnlock,
    [switch]$EnableGen3InEfi,
    [switch]$PreserveFeatureMarkers,
    [switch]$EnableRommelLog,
    [switch]$PersistInBootOrder,
    [switch]$NoArm,
    [switch]$PlanOnly,
    [switch]$AllowUnverifiedHash,
    [switch]$AllowCustomEfi
)

$ErrorActionPreference = 'Stop'
$OfficialExeSha = '05CE48FCEEA1598AB70F6C10906C23B77CE4ADCCD34B6CA9972E7FF14B9431E0'
$OfficialEfiNormSha = 'ADBCA749252AF1A885F736BF29158C32611D97F5A8269AD324573089BA12FB7F'
$OfficialReleaseUrl = 'https://github.com/rommel193911-sudo/cmp30hx-unlocker/releases/download/v1.1.0/CMP30HXUnlocker-v1.1.exe'
$BridgeDesc = 'CMP30HX Rommel Display Chain'
$RommelEfiRel = '\EFI\CMP30HX\CMP30HX.EFI'
$DisplayEfiRel = '\EFI\30HX\BOOTX64.EFI'

if ($NoArm -and $PersistInBootOrder) {
    throw '-NoArm and -PersistInBootOrder cannot be used together.'
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $PlanOnly -and -not $isAdmin) {
    throw 'Run this script from an elevated (Administrator) PowerShell, or use -PlanOnly.'
}

$here = $PSScriptRoot
$repoRoot = Split-Path -Parent (Split-Path -Parent $here)
$bridgePy = Join-Path $here 'rommel_bridge.py'
if (-not (Test-Path -LiteralPath $bridgePy)) {
    throw "rommel_bridge.py not found next to this script: $bridgePy"
}

function Find-Python {
    $auto = @((Join-Path $InstallDir 'python\python.exe'))
    $pf = Join-Path $InstallDir 'python-path.txt'
    if (Test-Path -LiteralPath $pf) {
        $line = Get-Content -LiteralPath $pf -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($line) { $auto += ($line + '').Trim() }
    }
    foreach ($c in $auto) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cands = @()
    $cands += @(Get-ChildItem 'C:\Users\*\AppData\Local\Python\pythoncore-*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    $cands += @(Get-ChildItem 'C:\Users\*\AppData\Local\Programs\Python\Python*\python.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | ForEach-Object { $_.FullName })
    $cands += @(Get-ChildItem 'C:\Program Files\Python*\python.exe' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

$py = Find-Python
if (-not $py) { throw 'python.exe not found' }

function Invoke-BridgePy {
    param([string[]]$Arguments)
    $out = & $py $bridgePy @Arguments 2>&1
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        $text = ($out | Out-String).Trim()
        throw "rommel_bridge.py $($Arguments[0]) failed (exit $code): $text"
    }
    return (($out | Out-String).Trim())
}

function Resolve-EspDrive {
    param([string]$Requested)
    if ($Requested) {
        $d = $Requested.TrimEnd('\')
        if ($d -match '^[A-Za-z]$') { $d = $d + ':' }
        if (-not (Test-Path -LiteralPath ($d + '\'))) {
            throw "ESP drive is not accessible: $d"
        }
        return $d
    }
    try {
        $part = Get-Partition -ErrorAction Stop | Where-Object {
            $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -and $_.DriveLetter
        } | Select-Object -First 1
        if ($part) { return ($part.DriveLetter + ':') }
    } catch {
        if ($PlanOnly) { return '' }
        throw
    }
    if ($PlanOnly) { return '' }
    $esp = Get-Partition -ErrorAction Stop | Where-Object {
        $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
    } | Select-Object -First 1
    if (-not $esp) { throw 'EFI System Partition not found' }
    $candidate = $null
    foreach ($letter in 'Q','S','T','U','V','W') {
        if (-not (Test-Path -LiteralPath ($letter + ':\'))) { $candidate = $letter; break }
    }
    if (-not $candidate) { throw 'No free drive letter to mount the ESP' }
    $esp | Add-PartitionAccessPath -AccessPath ($candidate + ':\') -ErrorAction Stop
    Start-Sleep -Milliseconds 500
    if (-not (Test-Path -LiteralPath ($candidate + ':\'))) {
        throw "Failed to mount ESP on $candidate`:"
    }
    return ($candidate + ':')
}

function Find-UnlockerExe {
    param([string]$Requested)
    if ($Requested) {
        if (-not (Test-Path -LiteralPath $Requested)) { throw "Unlocker exe not found: $Requested" }
        return (Resolve-Path -LiteralPath $Requested).Path
    }
    $cands = @(
        (Join-Path $here 'CMP30HXUnlocker-v1.1.exe'),
        (Join-Path $repoRoot 'CMP30HXUnlocker-v1.1.exe'),
        (Join-Path (Get-Location).Path 'CMP30HXUnlocker-v1.1.exe'),
        (Join-Path $env:USERPROFILE 'Downloads\CMP30HXUnlocker-v1.1.exe'),
        (Join-Path $env:USERPROFILE 'Desktop\CMP30HXUnlocker-v1.1.exe'),
        (Join-Path $env:ProgramData 'CMP30HXUnlocker\CMP30HXUnlocker.exe')
    )
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    if ($PlanOnly) { return '' }
    $destDir = Join-Path $InstallDir 'rommel-bridge'
    New-Item -ItemType Directory -Force -Path $destDir | Out-Null
    $dest = Join-Path $destDir 'CMP30HXUnlocker-v1.1.exe'
    Write-Host "[*] Downloading official Rommel v1.1.0 release..."
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    } catch { }
    Invoke-WebRequest -Uri $OfficialReleaseUrl -OutFile $dest -UseBasicParsing
    return $dest
}

function Get-NormalizedEfiHash {
    param([string]$Path)
    $json = Invoke-BridgePy @('pe-hash', '--file', $Path)
    $obj = $json | ConvertFrom-Json
    return $obj
}

function Get-RegistryProfileStatus {
    # Use the .NET 64-bit registry view directly: Windows PowerShell 5.1 can
    # report "Requested registry access is not allowed" through the provider
    # on this class key even when the caller is elevated.
    $found = @()
    try {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
            [Microsoft.Win32.RegistryHive]::LocalMachine,
            [Microsoft.Win32.RegistryView]::Registry64)
        $root = $base.OpenSubKey('SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}')
        if (-not $root) { throw 'GPU class key not found' }
        foreach ($sub in $root.GetSubKeyNames()) {
            if ($sub -notmatch '^\d{4}$') { continue }
            $k = $root.OpenSubKey($sub)
            if (-not $k) { continue }
            $mid = [string]$k.GetValue('MatchingDeviceId')
            if ($mid -match '(?i)VEN_10DE&DEV_2189') {
                $vb = $k.GetValue('vbios')
                $vbLen = 0
                if ($vb -is [byte[]]) { $vbLen = $vb.Length }
                $found += [pscustomobject]@{
                    Key = $sub
                    VbiosLength = $vbLen
                    EnableGpuFirmware = $k.GetValue('EnableGpuFirmware')
                    RmDisableGspLoad = $k.GetValue('RmDisableGspLoad')
                    RMPcieLinkSpeed = $k.GetValue('RMPcieLinkSpeed')
                }
            }
            $k.Close()
        }
        $root.Close()
        $base.Close()
    } catch {
        return [pscustomobject]@{ Available = $false; Ok = $false; Keys = @(); Error = $_.Exception.Message }
    }
    $ok = $false
    foreach ($k in $found) {
        if ($k.VbiosLength -eq 327168 -and $k.EnableGpuFirmware -eq 0 -and $k.RmDisableGspLoad -eq 1) {
            $ok = $true
        }
    }
    return [pscustomobject]@{ Available = $true; Ok = $ok; Keys = $found; Error = '' }
}

function Get-TaskStateSafe {
    param([string]$Name)
    try {
        $t = Get-ScheduledTask -TaskName $Name -ErrorAction Stop
        return [string]$t.State
    } catch {
        return 'Absent'
    }
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

Write-Host '=== CMP 30HX Rommel v1.1 -> NOFLR display bridge ==='
if ($PlanOnly) { Write-Host '[plan] read-only preview; nothing on the ESP, registry, tasks or NVRAM will be changed' }

# --- Secure Boot state -----------------------------------------------------
$secureBoot = $null
try { $secureBoot = Confirm-SecureBootUEFI -ErrorAction Stop } catch { $secureBoot = $null }
if ($null -eq $secureBoot) {
    Write-Host '[i] Secure Boot state could not be read; assuming off for planning, but signed EFI may still be required.'
} else {
    Write-Host "[i] Secure Boot: $secureBoot"
}

# --- Resolve and verify unlocker exe --------------------------------------
$exePath = Find-UnlockerExe $UnlockerExe
$payloadDir = $null
$exeInfo = $null
if (-not $exePath) {
    Write-Warning 'No CMP30HXUnlocker-v1.1.exe found. Pass -UnlockerExe for a complete plan.'
} else {
    $exeHash = (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash
    if ($exeHash -ne $OfficialExeSha -and -not $AllowUnverifiedHash) {
        throw "Unlocker exe SHA-256 mismatch: $exeHash (expected $OfficialExeSha). Pass -AllowUnverifiedHash only if intentional."
    }
    Write-Host "[+] Unlocker exe: $exePath"
    Write-Host "[+] SHA-256: $exeHash"
    $payloadDir = Join-Path $env:TEMP ('cmp30hx-rommel-payload-' + [Guid]::NewGuid().ToString('N'))
    try {
        $extractArgs = @('extract', '--exe', $exePath, '--out', $payloadDir)
        if ($AllowUnverifiedHash) { $extractArgs += '--allow-unverified-hash' }
        $extractJson = Invoke-BridgePy $extractArgs
        $exeInfo = $extractJson | ConvertFrom-Json
        Write-Host ("[+] Verified and extracted {0} payload files (official release)" -f $exeInfo.payload.Count)
        foreach ($p in $exeInfo.payload) {
            Write-Host ("    {0,-28} {1,10} B  {2}" -f $p.name, $p.size, $p.sha256.Substring(0, 16))
        }
        if ($exeInfo.ignored_entries -and $exeInfo.ignored_entries.Count -gt 0) {
            Write-Host ("[i] Ignored non-payload entries (not redistributed): {0}" -f ($exeInfo.ignored_entries -join ', '))
        }
    } catch {
        if ($payloadDir -and (Test-Path -LiteralPath $payloadDir)) {
            Remove-Item -LiteralPath $payloadDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        $payloadDir = $null
        $exeInfo = $null
        if ($PlanOnly) {
            Write-Warning ("Payload verification failed: {0}" -f $_.Exception.Message)
        } else {
            throw
        }
    }
}

# --- Resolve ESP and check display EFI ------------------------------------
$esp = Resolve-EspDrive $EspDrive
$displayEfiFull = ''
$displayEfiSha = ''
if ($esp) {
    $displayEfiFull = Join-Path $esp ($DisplayEfiRel.TrimStart('\'))
    if (Test-Path -LiteralPath $displayEfiFull) {
        $displayEfiSha = (Get-FileHash -LiteralPath $displayEfiFull -Algorithm SHA256).Hash
        Write-Host "[+] Display EFI found: $displayEfiFull"
        Write-Host "[+] Display EFI SHA-256: $displayEfiSha"
    } else {
        $msg = "Display EFI not found: $displayEfiFull. Run the display installer (scripts\install_display.ps1) first."
        if ($PlanOnly) { Write-Warning $msg } else { throw $msg }
    }
    $chainDir = Join-Path $esp 'EFI\CMP30HX'
    Write-Host "[i] ESP: $esp ; Rommel EFI target: $chainDir\CMP30HX.EFI"
} else {
    Write-Host '[i] ESP drive not resolved in plan mode; pass -EspDrive R: to include ESP checks.'
}

# --- Choose Rommel EFI (unsigned payload or local signed copy) ------------
$chosenEfi = $null
$chosenEfiKind = ''
if ($RommelEfi) {
    if (-not (Test-Path -LiteralPath $RommelEfi)) { throw "Rommel EFI not found: $RommelEfi" }
    $info = Get-NormalizedEfiHash $RommelEfi
    if ($info.normalized_sha256.ToUpper() -ne $OfficialEfiNormSha -and -not $AllowCustomEfi) {
        throw ("Rommel EFI normalized PE hash mismatch: {0} (expected {1}). Pass -AllowCustomEfi only if intentional." -f $info.normalized_sha256, $OfficialEfiNormSha)
    }
    $chosenEfi = (Resolve-Path -LiteralPath $RommelEfi).Path
    $chosenEfiKind = 'user-specified'
    Write-Host "[+] Rommel EFI override: $chosenEfi (signed=$($info.signed), normalized=$($info.normalized_sha256))"
} else {
    $signedLocal = Join-Path $env:ProgramData 'CMP30HXUnlocker\payload\BOOTX64.EFI'
    $signedLocalOk = $false
    if (Test-Path -LiteralPath $signedLocal) {
        try {
            $info = Get-NormalizedEfiHash $signedLocal
            if ($info.normalized_sha256.ToUpper() -eq $OfficialEfiNormSha) {
                $signedLocalOk = $true
                Write-Host "[+] Local signed Rommel EFI matches official payload: $signedLocal (raw=$($info.raw_sha256.Substring(0,16))...)"
            }
        } catch { }
    }
    if ($secureBoot -eq $true) {
        if (-not $signedLocalOk) {
            throw 'Secure Boot is ON but no signed Rommel EFI matching the official payload was found. Use Rommel''s self-sign helper and pass -RommelEfi <signed BOOTX64.EFI>, or disable Secure Boot.'
        }
        $chosenEfi = $signedLocal
        $chosenEfiKind = 'local-signed'
    } elseif ($payloadDir -and (Test-Path -LiteralPath (Join-Path $payloadDir 'BOOTX64.EFI'))) {
        $chosenEfi = Join-Path $payloadDir 'BOOTX64.EFI'
        $chosenEfiKind = 'official-unsigned'
    } elseif ($signedLocalOk) {
        $chosenEfi = $signedLocal
        $chosenEfiKind = 'local-signed'
    }
    if ($chosenEfi) {
        Write-Host "[+] Rommel EFI to deploy: $chosenEfi ($chosenEfiKind)"
    } else {
        Write-Warning 'No Rommel EFI source available (pass -UnlockerExe or -RommelEfi).'
    }
}

# --- Registry check --------------------------------------------------------
$regStatus = Get-RegistryProfileStatus
if ($regStatus.Available) {
    if ($regStatus.Ok) {
        $okKeys = @($regStatus.Keys | Where-Object { $_.VbiosLength -eq 327168 -and $_.EnableGpuFirmware -eq 0 -and $_.RmDisableGspLoad -eq 1 } | ForEach-Object { $_.Key })
        Write-Host ("[+] Display registry profile OK under class key(s): {0}" -f ($okKeys -join ', '))
    } else {
        $msg = 'CMP 30HX display registry profile (327168-byte vbios + EnableGpuFirmware=0 + RmDisableGspLoad=1) not found. Run scripts\install_display.ps1 first.'
        if ($PlanOnly) { Write-Warning $msg } else { throw $msg }
    }
} else {
    Write-Host ("[i] Registry check skipped: {0}" -f $regStatus.Error)
}

# --- Plan tx.ini and conflicting marker cleanup ---------------------------
$txIniLines = @(
    '# CMP 30HX Unlocker v1.1 - Rommel -> NOFLR display bridge'
)
if ($EnableRommelLog) {
    $txIniLines += @(
        'output = normal',
        'no_log = false',
        'no_console = false'
    )
} else {
    $txIniLines += @(
        'output = ultrafast',
        'no_log = true',
        'no_console = true'
    )
}
$txIniLines += @(
    'i_know_what_i_am_doing = 0',
    'reconnect = off',
    ('chain_target = ' + $DisplayEfiRel)
)
$txIniText = ($txIniLines -join "`n") + "`n"

$conflictMarkers = @(
    'chain-target.txt',
    'chain-target-disk.txt',
    'tx-no-console.txt',
    'tx-quiet.txt',
    'tx-ultrafast.txt',
    'tx-no-log.txt',
    'tx-no-reconnect.txt',
    'i_know_what_i_am_doing.txt',
    'tx-force-flr.txt',
    'tx-exit-fw.txt',
    'tx-fwsec-only.txt',
    'tx-dry-run.txt'
)

$featureMarkers = @{
    'tu116-gen3.txt'        = @('EnableGen3InEfi',  'CMP30HX_TU116_GEN3_V1=1')
    'tu116-media.txt'       = @('EnableMediaUnlock','CMP30HX_TU116_MEDIA_UNLOCK=1')
    'tu116-rebar.txt'       = @('EnableRebar',      'CMP30HX_TU116_REBAR_8G=1')
    'tu116-tpc-unlock.txt'  = @('EnableTpcUnlock',  'CMP30HX_TU116_TPC_DYNAMIC_24SM=1')
}
$featurePlan = @()
foreach ($fn in $featureMarkers.Keys | Sort-Object) {
    $swName = $featureMarkers[$fn][0]
    $content = $featureMarkers[$fn][1]
    $existing = $false
    if ($esp) { $existing = Test-Path -LiteralPath (Join-Path $esp $fn) }
    if ($PreserveFeatureMarkers) {
        $featurePlan += [pscustomobject]@{ Name = $fn; Action = 'preserve'; Content = $content; Existing = $existing }
    } else {
        $desired = [bool](Get-Variable -Name $swName -ValueOnly)
        $action = if ($desired) { 'write' } else { 'remove' }
        $featurePlan += [pscustomobject]@{ Name = $fn; Action = $action; Content = $content; Existing = $existing }
    }
}

Write-Host ''
Write-Host '--- tx.ini to be written ---'
Write-Host $txIniText.TrimEnd()
Write-Host '--- conflicting markers to remove (backed up first) ---'
foreach ($m in $conflictMarkers) {
    $exists = $false
    if ($esp) { $exists = Test-Path -LiteralPath (Join-Path $esp $m) }
    Write-Host ("  {0,-28} {1}" -f $m, $(if ($exists) { 'present -> remove' } else { 'absent' }))
}
Write-Host '--- Rommel feature markers ---'
foreach ($f in $featurePlan) {
    $ex = if ($f.Existing) { 'present' } else { 'absent' }
    Write-Host ("  {0,-28} {1,-8} (currently {2})" -f $f.Name, $f.Action, $ex)
}
if ($PreserveFeatureMarkers) {
    Write-Host '  [i] -PreserveFeatureMarkers: existing tu116-*.txt markers are left untouched.'
} else {
    Write-Host '  [i] Markers not selected by -Enable* switches are removed (backed up first).'
    Write-Host '      Default leaves Gen3-in-EFI off to avoid a post-Gen3 FLR before the NOFLR display EFI;'
    Write-Host '      the display EFI itself clears NVDEC/NVENC and unlocks healthy TPCs (24 SM).'
}

# --- Task states -----------------------------------------------------------
$taskNames = @('CMP30HX-DisplayBootNext', 'CMP30HX-PCIe-Speed', 'CMP30HX-Gen3Speed')
$taskStates = @{}
foreach ($tn in $taskNames) {
    $taskStates[$tn] = Get-TaskStateSafe $tn
    Write-Host ("[i] Task {0}: {1}" -f $tn, $taskStates[$tn])
}
$tasksToDisable = @()
if ($taskStates['CMP30HX-PCIe-Speed'] -ne 'Absent' -and $taskStates['CMP30HX-PCIe-Speed'] -ne 'Disabled') {
    $tasksToDisable += 'CMP30HX-PCIe-Speed'
}
if ($PersistInBootOrder -and $taskStates['CMP30HX-DisplayBootNext'] -ne 'Absent' -and $taskStates['CMP30HX-DisplayBootNext'] -ne 'Disabled') {
    $tasksToDisable += 'CMP30HX-DisplayBootNext'
}
if ($tasksToDisable.Count -gt 0) {
    Write-Host ("[*] Will disable conflicting task(s): {0}" -f ($tasksToDisable -join ', '))
} else {
    Write-Host '[i] No conflicting task needs to be disabled.'
}
if (-not $PersistInBootOrder) {
    Write-Host '[i] CMP30HX-DisplayBootNext is left unchanged for a one-shot test; use -PersistInBootOrder for the daily chain.'
}

# --- Boot entry preview ----------------------------------------------------
if (-not $NoArm) {
    $bootArgs = @('boot', 'arm-oneshot', '--efi-path', $RommelEfiRel, '--desc', $BridgeDesc, '--dry-run')
    if ($PersistInBootOrder) {
        $bootArgs = @('boot', 'persist', '--efi-path', $RommelEfiRel, '--desc', $BridgeDesc, '--dry-run')
    }
    try {
        $bootPreview = Invoke-BridgePy $bootArgs
        Write-Host '--- boot entry plan ---'
        Write-Host $bootPreview
    } catch {
        Write-Host ("[i] Boot entry preview unavailable: {0}" -f $_.Exception.Message)
    }
} else {
    Write-Host '[i] -NoArm: no boot entry will be created or changed.'
}

# --- PlanOnly stops here ---------------------------------------------------
if ($PlanOnly) {
    if ($payloadDir -and (Test-Path -LiteralPath $payloadDir)) {
        Remove-Item -LiteralPath $payloadDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host ''
    Write-Host '[plan] PlanOnly complete. Nothing was changed.'
    exit 0
}

# --- Real install starts here ---------------------------------------------
if (-not $esp) { throw 'ESP drive not resolved' }
if (-not $payloadDir) { throw 'No verified Rommel payload available' }
if (-not $chosenEfi) { throw 'No Rommel EFI source available' }
if (-not (Test-Path -LiteralPath $displayEfiFull)) { throw "Display EFI not found: $displayEfiFull" }

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backupDir = Join-Path $InstallDir ('rommel-bridge-backup-' + $stamp)
New-Item -ItemType Directory -Force -Path $backupDir | Out-Null

function Backup-EspFile {
    param([string]$RelativePath)
    $src = Join-Path $esp $RelativePath
    if (Test-Path -LiteralPath $src) {
        $dst = Join-Path $backupDir $RelativePath
        $dstParent = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dstParent)) { New-Item -ItemType Directory -Force -Path $dstParent | Out-Null }
        Copy-Item -LiteralPath $src -Destination $dst -Force
    }
}

# Back up the files this script will overwrite or remove.
$backedUp = New-Object System.Collections.Generic.List[string]
foreach ($rel in @('tx.ini') + $conflictMarkers + @($featurePlan | ForEach-Object { $_.Name })) {
    $src = Join-Path $esp $rel
    if (Test-Path -LiteralPath $src) {
        Backup-EspFile $rel
        $backedUp.Add($rel)
    }
}
foreach ($p in $exeInfo.payload) {
    if ($p.name -eq 'BOOTX64.EFI') { continue }
    $src = Join-Path $esp $p.name
    if (Test-Path -LiteralPath $src) {
        Backup-EspFile $p.name
        $backedUp.Add($p.name)
    }
}
foreach ($rel in @('EFI\CMP30HX\CMP30HX.EFI', 'EFI\CMP30HX\CMP30HX.EFI.bak')) {
    $src = Join-Path $esp $rel
    if (Test-Path -LiteralPath $src) {
        Backup-EspFile $rel
        $backedUp.Add($rel)
    }
}
try {
    $bootStatusJson = Invoke-BridgePy @('boot', 'status', '--json')
    Write-Utf8NoBom (Join-Path $backupDir 'boot-status-before.json') ($bootStatusJson + "`n")
} catch { }
$taskBackup = @{}
foreach ($tn in $taskNames) { $taskBackup[$tn] = $taskStates[$tn] }
Write-Utf8NoBom (Join-Path $backupDir 'task-states-before.json') (($taskBackup | ConvertTo-Json) + "`n")
$createdFiles = New-Object System.Collections.Generic.List[string]
if (-not $backedUp.Contains('tx.ini')) { $createdFiles.Add('tx.ini') }
foreach ($f in $featurePlan) {
    if ($f.Action -eq 'write' -and -not $backedUp.Contains($f.Name)) {
        $createdFiles.Add($f.Name)
    }
}
foreach ($p in $exeInfo.payload) {
    if ($p.name -eq 'BOOTX64.EFI') { continue }
    if (-not $backedUp.Contains($p.name)) { $createdFiles.Add($p.name) }
}
if (-not $backedUp.Contains('EFI\CMP30HX\CMP30HX.EFI')) {
    $createdFiles.Add('EFI\CMP30HX\CMP30HX.EFI')
}
$manifest = [ordered]@{
    created_at = (Get-Date).ToString('o')
    esp = $esp
    backed_up_files = @($backedUp)
    created_files = @($createdFiles)
    disabled_tasks = @($tasksToDisable)
    feature_markers = @($featurePlan | ForEach-Object { [ordered]@{ name = $_.Name; action = $_.Action } })
}
Write-Utf8NoBom (Join-Path $backupDir 'install-manifest.json') (($manifest | ConvertTo-Json -Depth 5) + "`n")
Write-Host "[+] Backup: $backupDir"

# Copy root payload bins and the chosen EFI.
foreach ($p in $exeInfo.payload) {
    if ($p.name -eq 'BOOTX64.EFI') { continue }
    Copy-Item -LiteralPath (Join-Path $payloadDir $p.name) -Destination (Join-Path $esp $p.name) -Force
}
New-Item -ItemType Directory -Force -Path (Join-Path $esp 'EFI\CMP30HX') | Out-Null
Copy-Item -LiteralPath $chosenEfi -Destination (Join-Path $esp 'EFI\CMP30HX\CMP30HX.EFI') -Force
$installedSha = (Get-FileHash -LiteralPath (Join-Path $esp 'EFI\CMP30HX\CMP30HX.EFI') -Algorithm SHA256).Hash
Write-Host "[+] Installed Rommel EFI -> $esp\EFI\CMP30HX\CMP30HX.EFI (sha256=$installedSha)"

# Remove conflicting markers, then write tx.ini and feature markers.
foreach ($m in $conflictMarkers) {
    $full = Join-Path $esp $m
    if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Force }
}
Write-Utf8NoBom (Join-Path $esp 'tx.ini') $txIniText
foreach ($f in $featurePlan) {
    $full = Join-Path $esp $f.Name
    if ($f.Action -eq 'write') {
        Write-Utf8NoBom $full ($f.Content + "`n")
    } elseif ($f.Action -eq 'remove') {
        if (Test-Path -LiteralPath $full) { Remove-Item -LiteralPath $full -Force }
    }
}
Write-Host '[+] tx.ini and feature markers applied'

# Disable conflicting scheduled tasks (recorded in backup for rollback).
foreach ($tn in $tasksToDisable) {
    try {
        Disable-ScheduledTask -TaskName $tn -ErrorAction Stop | Out-Null
        Write-Host "[+] Disabled scheduled task: $tn"
    } catch {
        Write-Warning ("Could not disable task {0}: {1}" -f $tn, $_.Exception.Message)
    }
}

# Arm the bridge boot entry.
if (-not $NoArm) {
    $mode = 'arm-oneshot'
    if ($PersistInBootOrder) { $mode = 'persist' }
    $bootOut = Invoke-BridgePy @('boot', $mode, '--efi-path', $RommelEfiRel, '--desc', $BridgeDesc)
    Write-Host '[+] Boot entry:'
    Write-Host $bootOut
} else {
    Write-Host '[i] -NoArm: no boot entry created/changed.'
}

Remove-Item -LiteralPath $payloadDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host 'Install complete.'
Write-Host ("  Boot chain: BootNext -> {0} (Rommel) -> {1} (NOFLR display) -> Windows" -f $RommelEfiRel, $DisplayEfiRel)
Write-Host ("  Backup: {0}" -f $backupDir)
Write-Host '  Reboot to test. If the chain fails, the firmware falls back to the existing BootOrder.'
Write-Host '  After reboot verify with: python community\collect_display_report.py'
