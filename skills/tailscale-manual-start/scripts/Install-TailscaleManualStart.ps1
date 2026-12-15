#Requires -Version 5.1
<#
.SYNOPSIS
Configures Scoop-installed Tailscale on Windows to start on demand from its Start Menu shortcut.

.DESCRIPTION
Must be run from an elevated PowerShell session. The installer stores runtime files under
%ProgramData%\TailscaleManualStart, registers the SYSTEM guard task, applies the manual
service policy, and patches the Scoop Tailscale shortcuts to use the hidden launcher.
#>
[CmdletBinding()]
param(
    [string] $TailscaleDir,
    [string] $InstallDir = (Join-Path $env:ProgramData 'TailscaleManualStart'),
    [string] $TaskName = 'Tailscale-ManualStart-Guard',
    [string] $ServiceName = 'Tailscale'
)

$ErrorActionPreference = 'Stop'

function Assert-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run this installer from an elevated PowerShell session.'
    }
}

function Resolve-TailscaleInstallDir {
    param([string]$Requested)

    if ($Requested) {
        $resolved = (Resolve-Path -LiteralPath $Requested).Path
        if (-not (Test-Path -LiteralPath (Join-Path $resolved 'tailscaled.exe'))) {
            throw "tailscaled.exe was not found under $resolved"
        }
        return $resolved
    }

    $scoop = Get-Command scoop -ErrorAction SilentlyContinue
    if ($scoop) {
        $prefix = @()
        try {
            $prefix = @(& scoop prefix tailscale 2>$null)
        } catch {
        }
        if ($prefix) {
            $candidate = ($prefix | Select-Object -First 1).Trim()
            if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'tailscaled.exe'))) {
                return (Resolve-Path -LiteralPath $candidate).Path
            }
        }
    }

    $candidates = @()
    if ($env:SCOOP) {
        $candidates += (Join-Path $env:SCOOP 'apps\tailscale\current')
    }
    if ($env:SCOOP_GLOBAL) {
        $candidates += (Join-Path $env:SCOOP_GLOBAL 'apps\tailscale\current')
    }
    if ($env:USERPROFILE) {
        $candidates += (Join-Path $env:USERPROFILE 'scoop\apps\tailscale\current')
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'tailscaled.exe'))) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    $command = Get-Command tailscale-ipn.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) {
        $candidate = Split-Path -Parent $command.Source
        if ((Split-Path -Leaf $candidate) -ieq 'current' -and (Test-Path -LiteralPath (Join-Path $candidate 'tailscaled.exe'))) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    throw 'Could not locate the Scoop Tailscale directory. Pass -TailscaleDir with the folder containing tailscaled.exe and tailscale-ipn.exe.'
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

Assert-Administrator

New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
$installRoot = (Resolve-Path -LiteralPath $InstallDir).Path
$tailscaleRoot = Resolve-TailscaleInstallDir -Requested $TailscaleDir
$tailscaled = Join-Path $tailscaleRoot 'tailscaled.exe'
$tailscaleGui = Join-Path $tailscaleRoot 'tailscale-ipn.exe'
if (-not (Test-Path -LiteralPath $tailscaled) -or -not (Test-Path -LiteralPath $tailscaleGui)) {
    throw "Tailscale executables were not found under $tailscaleRoot"
}

$service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if (-not $service) {
    throw "The Windows service '$ServiceName' was not found. Install Tailscale first."
}

$serviceKey = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
$currentStart = (Get-ItemProperty -LiteralPath $serviceKey -Name Start).Start
$currentSddlLine = & sc.exe sdshow $ServiceName | Where-Object { $_ -match '^D:' } | Select-Object -First 1
if (-not $currentSddlLine) {
    throw "Could not read the security descriptor for service '$ServiceName'."
}
$currentSddl = $currentSddlLine.Trim()

$shortcuts = @(Get-TailscaleShortcuts)
if ($shortcuts.Count -eq 0) {
    throw 'No Scoop Tailscale shortcut was found under the Start Menu. Restore the Scoop Tailscale shortcut first.'
}

$statePath = Join-Path $installRoot 'state.json'
$existingState = $null
if (Test-Path -LiteralPath $statePath) {
    try {
        $existingState = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Write-Warning "Could not parse existing state.json; a new state will be written: $statePath"
    }
}

$originalStart = [int]$currentStart
$originalSddl = $currentSddl
if ($existingState) {
    if ($null -ne $existingState.OriginalServiceStart -and [int]$existingState.OriginalServiceStart -in @(0, 1, 2, 3, 4)) {
        $originalStart = [int]$existingState.OriginalServiceStart
    }
    if ($existingState.OriginalServiceSddl) {
        $originalSddl = [string]$existingState.OriginalServiceSddl
    }
}

$wscriptPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
$savedShortcuts = @{}
if ($existingState -and $existingState.Shortcuts) {
    foreach ($saved in @($existingState.Shortcuts)) {
        if ($saved.Path) {
            $savedShortcuts[[IO.Path]::GetFullPath([string]$saved.Path)] = $saved
        }
    }
}

$wsh = New-Object -ComObject WScript.Shell
$shortcutStates = @()
foreach ($shortcut in $shortcuts) {
    $shortcutPath = [IO.Path]::GetFullPath($shortcut.FullName)
    if ($savedShortcuts.ContainsKey($shortcutPath)) {
        $saved = $savedShortcuts[$shortcutPath]
        $shortcutStates += [ordered]@{
            Path = $shortcutPath
            TargetPath = [string]$saved.TargetPath
            Arguments = [string]$saved.Arguments
            WorkingDirectory = [string]$saved.WorkingDirectory
            IconLocation = [string]$saved.IconLocation
            Description = [string]$saved.Description
        }
        continue
    }

    $lnk = $wsh.CreateShortcut($shortcutPath)
    if ($lnk.TargetPath -eq $wscriptPath -and $lnk.Arguments -like '*open-tailscale.vbs*') {
        $shortcutStates += [ordered]@{
            Path = $shortcutPath
            TargetPath = $tailscaleGui
            Arguments = ''
            WorkingDirectory = $tailscaleRoot
            IconLocation = '{0},0' -f $tailscaleGui
            Description = 'Tailscale'
        }
    } else {
        $shortcutStates += [ordered]@{
            Path = $shortcutPath
            TargetPath = $lnk.TargetPath
            Arguments = $lnk.Arguments
            WorkingDirectory = $lnk.WorkingDirectory
            IconLocation = $lnk.IconLocation
            Description = $lnk.Description
        }
    }
}

$state = [ordered]@{
    Version = 1
    InstalledAt = (Get-Date).ToString('o')
    ServiceName = $ServiceName
    TailscaleDir = $tailscaleRoot
    InstallDir = $installRoot
    TaskName = $TaskName
    OriginalServiceStart = [int]$originalStart
    OriginalServiceSddl = $originalSddl
    Shortcuts = @($shortcutStates)
}
$state | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $statePath -Encoding UTF8

$config = [ordered]@{
    Version = 1
    ServiceName = $ServiceName
    TailscaleDir = $tailscaleRoot
    TailscaleGui = $tailscaleGui
    InstallDir = $installRoot
    TaskName = $TaskName
}
$config | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $installRoot 'config.json') -Encoding UTF8

$runtimeFiles = @('tailscale-guard.ps1', 'open-tailscale.ps1', 'open-tailscale.vbs')
foreach ($file in $runtimeFiles) {
    $source = Join-Path $PSScriptRoot $file
    if (-not (Test-Path -LiteralPath $source)) {
        throw "Runtime file not found: $source"
    }
    Copy-Item -LiteralPath $source -Destination (Join-Path $installRoot $file) -Force
}

$subscription = '<QueryList><Query Id="0" Path="System"><Select Path="System">*[System[Provider[@Name="Service Control Manager"] and EventID=7045]] and *[EventData[Data[@Name="ServiceName"]="{0}"]]</Select></Query></QueryList>' -f $ServiceName
$eventClass = Get-CimClass -Namespace 'root/Microsoft/Windows/TaskScheduler' -ClassName 'MSFT_TaskEventTrigger'
$eventTrigger = New-CimInstance -CimClass $eventClass -ClientOnly -Property @{
    Enabled = $true
    Subscription = $subscription
}
$bootTrigger = New-ScheduledTaskTrigger -AtStartup
$guardPath = Join-Path $installRoot 'tailscale-guard.ps1'
$action = New-ScheduledTaskAction `
    -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
    -Argument ('-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f $guardPath)
$principal = New-ScheduledTaskPrincipal `
    -UserId 'NT AUTHORITY\SYSTEM' `
    -LogonType ServiceAccount `
    -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 2) `
    -MultipleInstances IgnoreNew `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -Hidden

Register-ScheduledTask `
    -TaskName $TaskName `
    -TaskPath '\' `
    -Trigger @($eventTrigger, $bootTrigger) `
    -Action $action `
    -Principal $principal `
    -Settings $settings `
    -Description 'Keeps the Tailscale service manual and stopped at boot while allowing on-demand launch from the Scoop shortcut.' `
    -Force | Out-Null

& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
    -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $guardPath
if ($LASTEXITCODE -ne 0) {
    throw "The Tailscale guard failed with exit code $LASTEXITCODE"
}

$finalService = Get-Service -Name $ServiceName
$finalStart = (Get-ItemProperty -LiteralPath $serviceKey -Name Start).Start
$finalSddl = (& sc.exe sdshow $ServiceName | Where-Object { $_ -match '^D:' } | Select-Object -First 1).Trim()
if ($finalStart -ne 3 -or $finalService.Status -ne 'Stopped') {
    throw "Tailscale service verification failed: Status=$($finalService.Status), Start=$finalStart"
}
foreach ($sid in @('IU', 'SU')) {
    if ($finalSddl -notmatch ('\(A;;[A-Z]*RP[A-Z]*;;;' + $sid + '\)') -or
        $finalSddl -notmatch ('\(A;;[A-Z]*WP[A-Z]*;;;' + $sid + '\)')) {
        throw "Tailscale service DACL verification failed for SID $sid"
    }
}

$expectedArgs = '"{0}"' -f (Join-Path $installRoot 'open-tailscale.vbs')
foreach ($shortcut in $shortcuts) {
    $lnk = $wsh.CreateShortcut($shortcut.FullName)
    if ($lnk.TargetPath -ne $wscriptPath -or $lnk.Arguments -ne $expectedArgs) {
        throw "Tailscale shortcut verification failed: $($shortcut.FullName)"
    }
}

Write-Output "Installed Tailscale manual-start guard in: $installRoot"
Write-Output "Registered scheduled task: \\$TaskName"
Write-Output "Tailscale directory: $tailscaleRoot"
Write-Output "Service: $ServiceName | Status=$($finalService.Status) | Start=$finalStart (Manual)"
Write-Output 'Shortcut(s) patched:'
foreach ($shortcut in $shortcuts) {
    Write-Output "  $($shortcut.FullName)"
}
Write-Output 'RESULT: installed and verified'
