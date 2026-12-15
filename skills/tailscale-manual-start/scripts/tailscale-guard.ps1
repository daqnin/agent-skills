#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

$configPath = Join-Path $PSScriptRoot 'config.json'
if (-not (Test-Path -LiteralPath $configPath)) {
    throw "Missing Tailscale manual-start config: $configPath"
}

$config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$serviceName = [string]$config.ServiceName
$tailscaleDir = [string]$config.TailscaleDir
$tailscaleGui = [string]$config.TailscaleGui
$logDir = $PSScriptRoot
$logPath = Join-Path $logDir 'tailscale-guard.log'
$launcherPath = Join-Path $PSScriptRoot 'open-tailscale.vbs'
$wscriptPath = Join-Path $env:SystemRoot 'System32\wscript.exe'

function Write-GuardLog {
    param([string]$Message)
    try {
        $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
        Add-Content -LiteralPath $logPath -Encoding UTF8 -Value $line
    } catch {
    }
}

function Add-ServiceAccessRights {
    param(
        [string]$Rights,
        [string[]]$Additional
    )

    $known = @('CC', 'DC', 'LC', 'SW', 'RP', 'WP', 'DT', 'LO', 'CR', 'SD', 'RC', 'WD', 'WO')
    $tokens = @([regex]::Matches($Rights, '[A-Z]{2}') | ForEach-Object { $_.Value })
    if (($tokens -join '') -ne $Rights) {
        return $Rights + ($Additional -join '')
    }

    $list = New-Object System.Collections.Generic.List[string]
    foreach ($token in $tokens) {
        if (-not $list.Contains($token)) {
            $list.Add($token)
        }
    }
    foreach ($token in $Additional) {
        if (-not $list.Contains($token)) {
            $list.Add($token)
        }
    }

    $ordered = @()
    foreach ($token in $known) {
        if ($list.Contains($token)) {
            $ordered += $token
        }
    }
    return ($ordered -join '')
}

function Set-TailscaleServicePolicy {
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    $waitUntil = (Get-Date).AddSeconds(20)
    while (-not $service -and (Get-Date) -lt $waitUntil) {
        Start-Sleep -Milliseconds 250
        $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
    }

    if (-not $service) {
        Write-GuardLog ('Tailscale service not present; no service changes made: {0}' -f $serviceName)
        return
    }

    if ($service.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Stopped) {
        try {
            Stop-Service -Name $serviceName -Force -ErrorAction Stop
            $service.WaitForStatus(
                [System.ServiceProcess.ServiceControllerStatus]::Stopped,
                [TimeSpan]::FromSeconds(15)
            )
            Write-GuardLog 'Stopped the Tailscale service.'
        } catch {
            Write-GuardLog ('Failed to stop the service: {0}' -f $_.Exception.Message)
        }
    }

    $configured = $false
    $configUntil = (Get-Date).AddSeconds(15)
    do {
        & sc.exe config $serviceName start= demand | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $startValue = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$serviceName" -Name Start -ErrorAction SilentlyContinue).Start
            if ($startValue -eq 3) {
                $configured = $true
                break
            }
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $configUntil)

    if (-not $configured) {
        throw 'Could not set the Tailscale service to Manual (Start=3).'
    }
    Write-GuardLog 'Verified Tailscale service Start=3 (manual; no boot auto-start).'

    $sddlLine = & sc.exe sdshow $serviceName | Where-Object { $_ -match '^D:' } | Select-Object -First 1
    if (-not $sddlLine) {
        throw 'Could not read the Tailscale service security descriptor.'
    }
    $sddl = $sddlLine.Trim()
    $updated = $sddl
    foreach ($sid in @('IU', 'SU')) {
        $pattern = '\(A;;([A-Z]+);;;' + $sid + '\)'
        $match = [regex]::Match($updated, $pattern)
        if ($match.Success) {
            $rights = Add-ServiceAccessRights -Rights $match.Groups[1].Value -Additional @('RP', 'WP')
            $replacement = '(A;;' + $rights + ';;;' + $sid + ')'
            $updated = $updated.Substring(0, $match.Index) + $replacement + $updated.Substring($match.Index + $match.Length)
        } else {
            $updated += '(A;;CCLCSWRPWPLOCRRC;;;' + $sid + ')'
        }
    }

    if ($updated -ne $sddl) {
        & sc.exe sdset $serviceName $updated | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw ('sc.exe sdset failed with exit code {0}.' -f $LASTEXITCODE)
        }
        Write-GuardLog 'Granted interactive users start/stop rights on the Tailscale service.'
    } else {
        Write-GuardLog 'Tailscale service rights already allow interactive start/stop.'
    }

    $verifiedLine = & sc.exe sdshow $serviceName | Where-Object { $_ -match '^D:' } | Select-Object -First 1
    if (-not $verifiedLine) {
        throw 'Could not verify the Tailscale service security descriptor.'
    }
    $verifiedSddl = $verifiedLine.Trim()
    foreach ($sid in @('IU', 'SU')) {
        $startPattern = '\(A;;[A-Z]*RP[A-Z]*;;;' + $sid + '\)'
        $stopPattern = '\(A;;[A-Z]*WP[A-Z]*;;;' + $sid + '\)'
        if ($verifiedSddl -notmatch $startPattern -or $verifiedSddl -notmatch $stopPattern) {
            throw ('Interactive start/stop rights were not applied for SID {0}.' -f $sid)
        }
    }
    Write-GuardLog 'Verified interactive users can start and stop the Tailscale service.'
}

function Stop-TailscaleServiceProcesses {
    $names = @('tailscaled', 'tailscale-ipn')
    $processes = @(Get-Process -Name $names -ErrorAction SilentlyContinue)
    if ($processes.Count -gt 0) {
        $details = ($processes | ForEach-Object { '{0}({1})' -f $_.ProcessName, $_.Id }) -join ', '
        $processes | Stop-Process -Force -ErrorAction SilentlyContinue
        Write-GuardLog ('Stopped lingering process(es): {0}' -f $details)
    } else {
        Write-GuardLog 'No lingering Tailscale service processes.'
    }
}

function Get-TailscaleShortcuts {
    $patterns = @(
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Scoop Apps\Tailscale.lnk'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Scoop Apps\Tailscale.lnk'),
        (Join-Path $env:SystemDrive 'Users\*\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Scoop Apps\Tailscale.lnk')
    )

    $items = @()
    foreach ($pattern in $patterns) {
        $items += @(Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue)
    }
    return @($items | Sort-Object FullName -Unique)
}

function Set-TailscaleShortcut {
    if (-not (Test-Path -LiteralPath $launcherPath)) {
        throw ('Tailscale launcher not found: {0}' -f $launcherPath)
    }

    $shortcuts = @(Get-TailscaleShortcuts)
    if ($shortcuts.Count -eq 0) {
        Write-GuardLog 'No Scoop Tailscale shortcut found under the Start Menu; skipping shortcut patch.'
        return
    }

    $wsh = New-Object -ComObject WScript.Shell
    $desiredArgs = '"{0}"' -f $launcherPath
    foreach ($item in $shortcuts) {
        $lnk = $wsh.CreateShortcut($item.FullName)
        if ($lnk.TargetPath -ne $wscriptPath -or $lnk.Arguments -ne $desiredArgs) {
            $lnk.TargetPath = $wscriptPath
            $lnk.Arguments = $desiredArgs
            $lnk.WorkingDirectory = $tailscaleDir
            $lnk.IconLocation = '{0},0' -f $tailscaleGui
            $lnk.Description = 'Start Tailscale service on demand and open Tailscale'
            $lnk.Save()
            Write-GuardLog ('Patched Tailscale shortcut: {0}' -f $item.FullName)
        } else {
            Write-GuardLog ('Tailscale shortcut already uses the on-demand launcher: {0}' -f $item.FullName)
        }
    }
}

try {
    Set-TailscaleServicePolicy
    Stop-TailscaleServiceProcesses
    Set-TailscaleShortcut
} catch {
    Write-GuardLog ('Guard error: {0}' -f $_.Exception.Message)
    exit 1
}
