<#
.SYNOPSIS
Rollback the Rommel v1.1 -> NOFLR display bridge.

.DESCRIPTION
Removes the bridge UEFI boot entry from BootOrder/BootNext, restores the ESP
files from the newest rommel-bridge-backup-* directory, re-enables scheduled
tasks that the installer disabled, and optionally reverts the Rommel root
payload files if no backup exists.

The display EFI (\EFI\30HX\BOOTX64.EFI) and the GPU registry profile are left
in place; use scripts\uninstall_display.ps1 to remove the display unlock
itself.

.PARAMETER BackupDir
Specific backup directory to restore. Defaults to the newest
rommel-bridge-backup-* under InstallDir.

.PARAMETER KeepRootPayload
Do not remove the Rommel root payload .bin files when no backup exists.

.PARAMETER NoBootEntry
Skip boot-entry removal (useful if NVRAM is unavailable).

.PARAMETER PlanOnly
Show what would be restored/removed without changing anything.
#>
[CmdletBinding()]
param(
    [string]$EspDrive = '',
    [string]$InstallDir = 'C:\ProgramData\cmp-display',
    [string]$BackupDir = '',
    [switch]$KeepRootPayload,
    [switch]$NoBootEntry,
    [switch]$PlanOnly
)

$ErrorActionPreference = 'Stop'
$BridgeDesc = 'CMP30HX Rommel Display Chain'
$RommelEfiRel = '\EFI\CMP30HX\CMP30HX.EFI'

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
        if (-not (Test-Path -LiteralPath ($d + '\'))) { throw "ESP drive is not accessible: $d" }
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
    throw 'ESP drive is not mounted. Pass -EspDrive <letter>:'
}

$esp = Resolve-EspDrive $EspDrive

# --- Locate backup ---------------------------------------------------------
if (-not $BackupDir) {
    $backupRoot = Join-Path $InstallDir 'rommel-bridge-backup-*'
    $dirs = @(Get-ChildItem -Path $backupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    if ($dirs.Count -gt 0) { $BackupDir = $dirs[0].FullName }
}
if ($BackupDir -and -not (Test-Path -LiteralPath $BackupDir)) {
    throw "Backup directory not found: $BackupDir"
}
if ($BackupDir) {
    Write-Host "[+] Restoring from backup: $BackupDir"
} else {
    Write-Host '[i] No rommel-bridge-backup-* found; will only remove bridge files/entry.'
}

# --- Boot entry removal ----------------------------------------------------
if (-not $NoBootEntry) {
    $argsBoot = @('boot', 'remove', '--desc', $BridgeDesc)
    if ($PlanOnly) { $argsBoot += '--dry-run' }
    try {
        $bootOut = Invoke-BridgePy $argsBoot
        Write-Host '[+] Boot entry removal:'
        Write-Host $bootOut
    } catch {
        if ($PlanOnly) {
            Write-Host ("[i] Boot entry preview unavailable: {0}" -f $_.Exception.Message)
        } else {
            Write-Warning ("Boot entry removal failed: {0}" -f $_.Exception.Message)
        }
    }
} else {
    Write-Host '[i] -NoBootEntry: boot entry left unchanged.'
}

if (-not $esp) {
    if ($PlanOnly) {
        Write-Host '[plan] PlanOnly complete (ESP not resolved, no files touched).'
        exit 0
    }
    throw 'ESP drive not resolved'
}

# --- Restore or clean ESP files -------------------------------------------
$rootPayloadNames = @(
    'booter_load_tu11x.bin', 'fwimage_tu11x.bin', 'fwsignature_tu11x.bin',
    'gsp_boot_desc_tu11x.bin', 'gsp_boot_tu11x.bin', 'sec2_bl_tu11x.bin',
    'v67-tu11x-four-plm.bin'
)

function Restore-Relative {
    param([string]$Rel)
    $src = Join-Path $BackupDir $Rel
    $dst = Join-Path $esp $Rel
    if (Test-Path -LiteralPath $src) {
        if ($PlanOnly) {
            Write-Host ("  restore {0}" -f $Rel)
        } else {
            $parent = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
            Copy-Item -LiteralPath $src -Destination $dst -Force
            Write-Host ("  restored {0}" -f $Rel)
        }
        return $true
    }
    return $false
}

function Remove-Relative {
    param([string]$Rel)
    $dst = Join-Path $esp $Rel
    if (Test-Path -LiteralPath $dst) {
        if ($PlanOnly) {
            Write-Host ("  remove {0}" -f $Rel)
        } else {
            Remove-Item -LiteralPath $dst -Force
            Write-Host ("  removed {0}" -f $Rel)
        }
    }
}

if ($BackupDir) {
    $manifest = $null
    $manifestPath = Join-Path $BackupDir 'install-manifest.json'
    if (Test-Path -LiteralPath $manifestPath) {
        try { $manifest = Get-Content -LiteralPath $manifestPath -Encoding UTF8 | ConvertFrom-Json } catch { }
    }

    if ($manifest) {
        foreach ($rel in @($manifest.backed_up_files)) {
            if ($rel) { [void](Restore-Relative $rel) }
        }
        foreach ($rel in @($manifest.created_files)) {
            if (-not $rel) { continue }
            if ($KeepRootPayload -and ($rootPayloadNames -contains $rel)) {
                Write-Host ("  keep {0}" -f $rel)
                continue
            }
            Remove-Relative $rel
        }
        foreach ($taskName in @($manifest.disabled_tasks)) {
            if (-not $taskName) { continue }
            if ($PlanOnly) {
                Write-Host ("  enable task {0}" -f $taskName)
            } else {
                try {
                    Enable-ScheduledTask -TaskName $taskName -ErrorAction Stop | Out-Null
                    Write-Host ("  enabled task {0}" -f $taskName)
                } catch {
                    Write-Warning ("Could not enable task {0}: {1}" -f $taskName, $_.Exception.Message)
                }
            }
        }
    } else {
        # Legacy backup without manifest: restore every backed-up file and
        # remove known bridge files that are not in the backup.
        $backed = @(Get-ChildItem -LiteralPath $BackupDir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notin @('boot-status-before.json', 'task-states-before.json') })
        foreach ($f in $backed) {
            $rel = $f.FullName.Substring((Resolve-Path -LiteralPath $BackupDir).Path.TrimEnd('\').Length + 1)
            [void](Restore-Relative $rel)
        }
        foreach ($rel in @(
            'EFI\CMP30HX\CMP30HX.EFI',
            'tx.ini'
        )) {
            if (-not (Test-Path -LiteralPath (Join-Path $BackupDir $rel))) {
                Remove-Relative $rel
            }
        }
        if (-not $KeepRootPayload) {
            foreach ($n in $rootPayloadNames) {
                if (-not (Test-Path -LiteralPath (Join-Path $BackupDir $n))) {
                    Remove-Relative $n
                }
            }
        }
        $taskFile = Join-Path $BackupDir 'task-states-before.json'
        if (Test-Path -LiteralPath $taskFile) {
            try {
                $states = Get-Content -LiteralPath $taskFile -Encoding UTF8 | ConvertFrom-Json
                foreach ($prop in $states.PSObject.Properties) {
                    if ($prop.Value -eq 'Ready' -or $prop.Value -eq 'Running') {
                        if ($PlanOnly) {
                            Write-Host ("  enable task {0}" -f $prop.Name)
                        } else {
                            try {
                                Enable-ScheduledTask -TaskName $prop.Name -ErrorAction Stop | Out-Null
                                Write-Host ("  enabled task {0}" -f $prop.Name)
                            } catch {
                                Write-Warning ("Could not enable task {0}: {1}" -f $prop.Name, $_.Exception.Message)
                            }
                        }
                    }
                }
            } catch {
                Write-Warning ("Could not parse task backup: {0}" -f $_.Exception.Message)
            }
        }
    }
} else {
    # No backup: remove only the files this bridge owns.
    foreach ($n in $rootPayloadNames) {
        if (-not $KeepRootPayload) { Remove-Relative $n }
    }
    Remove-Relative 'EFI\CMP30HX\CMP30HX.EFI'
    Remove-Relative 'tx.ini'
}

Write-Host ''
if ($PlanOnly) {
    Write-Host '[plan] PlanOnly complete. Nothing was changed.'
} else {
    Write-Host 'Rollback complete. Reboot to return to the previous boot flow.'
    Write-Host 'The display EFI and GPU registry profile were left untouched; run scripts\uninstall_display.ps1 to remove those.'
}
