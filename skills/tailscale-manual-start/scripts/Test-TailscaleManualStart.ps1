#Requires -Version 5.1
<#
.SYNOPSIS
Verifies the Tailscale manual-start policy, scheduled task, service DACL, and shortcuts.

.DESCRIPTION
Run from an elevated PowerShell session. Use -SimulateServiceReinstall to uninstall and
reinstall the Tailscale Windows service through tailscaled, reproducing the Scoop update
flow and verifying that the scheduled task restores the policy.
#>
[CmdletBinding()]
param(
    [string] $InstallDir = (Join-Path $env:ProgramData 'TailscaleManualStart'),
    [switch] $SimulateServiceReinstall
)

$ErrorActionPreference = 'Stop'
$script:Passed = 0
$script:Failed = 0

function Add-Check {
    param(
        [bool]$Condition,
        [string]$Name,
        [string]$Detail = ''
    )
    if ($Condition) {
        $script:Passed++
        Write-Output "PASS  $Name"
    } else {
        $script:Failed++
        if ($Detail) {
            Write-Output "FAIL  $Name :: $Detail"
        } else {
            Write-Output "FAIL  $Name"
        }
    }
}

function Assert-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run this verifier from an elevated PowerShell session.'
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

Assert-Administrator

$installRoot = [IO.Path]::GetFullPath($InstallDir)
if (Test-Path -LiteralPath $installRoot) {
    $installRoot = (Resolve-Path -LiteralPath $installRoot).Path
}
$configPath = Join-Path $installRoot 'config.json'
if (-not (Test-Path -LiteralPath $configPath)) {
    Write-Output "FAIL  Config exists :: $configPath"
    Write-Output 'RESULT: 0 passed, 1 failed'
    exit 1
}

$config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$serviceName = [string]$config.ServiceName
$tailscaleDir = [string]$config.TailscaleDir
$tailscaleGui = [string]$config.TailscaleGui
$taskName = [string]$config.TaskName
$wscriptPath = Join-Path $env:SystemRoot 'System32\wscript.exe'

foreach ($file in @('config.json', 'tailscale-guard.ps1', 'open-tailscale.ps1', 'open-tailscale.vbs')) {
    $path = Join-Path $installRoot $file
    Add-Check (Test-Path -LiteralPath $path) "Installed file exists: $file" $path
}

$service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
Add-Check ($null -ne $service) "Service exists: $serviceName"
$startValue = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$serviceName" -Name Start -ErrorAction SilentlyContinue).Start
Add-Check ($startValue -eq 3) 'Service startup is Manual (Start=3)' "Start=$startValue"
if ($service) {
    Write-Output "INFO  Service status: $($service.Status); StartType=$($service.StartType)"
}

$sddlLine = & sc.exe sdshow $serviceName | Where-Object { $_ -match '^D:' } | Select-Object -First 1
Add-Check ([bool]$sddlLine) 'Service security descriptor is readable'
if ($sddlLine) {
    $sddl = $sddlLine.Trim()
    foreach ($sid in @('IU', 'SU')) {
        Add-Check ($sddl -match ('\(A;;[A-Z]*RP[A-Z]*;;;' + $sid + '\)')) "Service DACL grants start to $sid"
        Add-Check ($sddl -match ('\(A;;[A-Z]*WP[A-Z]*;;;' + $sid + '\)')) "Service DACL grants stop to $sid"
    }
}

$task = $null
try {
    $task = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction Stop
} catch {
}
Add-Check ($null -ne $task) "Scheduled task exists: \\$taskName"
if ($task) {
    $triggerClasses = @($task.Triggers | ForEach-Object { $_.CimClass.CimClassName })
    Add-Check ($triggerClasses -contains 'MSFT_TaskBootTrigger') 'Scheduled task has an AtStartup trigger'
    Add-Check ($triggerClasses -contains 'MSFT_TaskEventTrigger') 'Scheduled task has an event trigger'

    $eventTrigger = $task.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskEventTrigger' } | Select-Object -First 1
    $subscription = if ($eventTrigger) { [string]$eventTrigger.Subscription } else { '' }
    Add-Check ($subscription -match 'EventID=7045' -and $subscription -like "*$serviceName*") `
        'Event trigger watches Service Control Manager 7045 for Tailscale'

    $actionsText = ($task.Actions | ForEach-Object { '{0} {1}' -f $_.Execute, $_.Arguments }) -join ' '
    $guardPath = Join-Path $installRoot 'tailscale-guard.ps1'
    Add-Check ($actionsText -like "*$guardPath*" -and $actionsText -like '*powershell.exe*') `
        'Scheduled task runs the installed guard script'
    Add-Check ($task.Principal.UserId -match '(^|\\)SYSTEM$' -and $task.Principal.RunLevel -eq 'Highest') `
        'Scheduled task runs as SYSTEM with highest privileges' `
        "UserId=$($task.Principal.UserId); RunLevel=$($task.Principal.RunLevel)"
}

$shortcuts = @(Get-TailscaleShortcuts)
Add-Check ($shortcuts.Count -gt 0) 'Scoop Tailscale shortcut exists'
$expectedArgs = '"{0}"' -f (Join-Path $installRoot 'open-tailscale.vbs')
$wsh = New-Object -ComObject WScript.Shell
foreach ($shortcut in $shortcuts) {
    $lnk = $wsh.CreateShortcut($shortcut.FullName)
    Add-Check ($lnk.TargetPath -eq $wscriptPath -and $lnk.Arguments -eq $expectedArgs) `
        "Shortcut uses the on-demand launcher: $($shortcut.Name)" `
        "Target=$($lnk.TargetPath); Arguments=$($lnk.Arguments)"
}

if ($SimulateServiceReinstall) {
    Write-Output 'INFO  Simulating Scoop update with tailscaled uninstall-system-daemon / install-system-daemon.'
    $tailscaled = Join-Path $tailscaleDir 'tailscaled.exe'
    Add-Check (Test-Path -LiteralPath $tailscaled) 'tailscaled.exe exists for the reinstall simulation' $tailscaled

    $statePath = Join-Path $installRoot 'state.json'
    if (Test-Path -LiteralPath $statePath) {
        $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($saved in @($state.Shortcuts)) {
            if (-not $saved.Path -or -not (Test-Path -LiteralPath ([string]$saved.Path))) {
                continue
            }
            $lnk = $wsh.CreateShortcut([string]$saved.Path)
            if ($saved.TargetPath) {
                $lnk.TargetPath = [string]$saved.TargetPath
            }
            $lnk.Arguments = [string]$saved.Arguments
            $lnk.WorkingDirectory = [string]$saved.WorkingDirectory
            if ($saved.IconLocation) {
                $lnk.IconLocation = [string]$saved.IconLocation
            }
            if ($null -ne $saved.Description) {
                $lnk.Description = [string]$saved.Description
            }
            $lnk.Save()
        }
        Write-Output 'INFO  Reset shortcuts to their original targets for the update simulation.'
    }

    if (Test-Path -LiteralPath $tailscaled) {
        Get-Process -Name 'tailscale-ipn' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        if (Get-Service -Name $serviceName -ErrorAction SilentlyContinue) {
            & $tailscaled uninstall-system-daemon | Out-Null
            Add-Check ($LASTEXITCODE -eq 0) 'Simulated update: service removed' "ExitCode=$LASTEXITCODE"
        }

        $deleteUntil = (Get-Date).AddSeconds(20)
        while ((Get-Service -Name $serviceName -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deleteUntil) {
            Start-Sleep -Milliseconds 300
        }
        Add-Check (-not (Get-Service -Name $serviceName -ErrorAction SilentlyContinue)) 'Simulated update: old service is gone'

        & $tailscaled install-system-daemon | Out-Null
        Add-Check ($LASTEXITCODE -eq 0) 'Simulated update: service re-created' "ExitCode=$LASTEXITCODE"

        $verifyUntil = (Get-Date).AddSeconds(30)
        $restored = $false
        do {
            Start-Sleep -Milliseconds 500
            $currentStart = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$serviceName" -Name Start -ErrorAction SilentlyContinue).Start
            $currentSddl = (& sc.exe sdshow $serviceName 2>$null | Where-Object { $_ -match '^D:' } | Select-Object -First 1)
            $shortcutsOk = $true
            foreach ($shortcut in $shortcuts) {
                $lnk = $wsh.CreateShortcut($shortcut.FullName)
                if ($lnk.TargetPath -ne $wscriptPath -or $lnk.Arguments -ne $expectedArgs) {
                    $shortcutsOk = $false
                    break
                }
            }
            if ($currentStart -eq 3 -and $currentSddl -and
                $currentSddl -match '\(A;;[A-Z]*RP[A-Z]*;;;IU\)' -and
                $currentSddl -match '\(A;;[A-Z]*WP[A-Z]*;;;IU\)' -and
                $currentSddl -match '\(A;;[A-Z]*RP[A-Z]*;;;SU\)' -and
                $currentSddl -match '\(A;;[A-Z]*WP[A-Z]*;;;SU\)' -and
                $shortcutsOk) {
                $restored = $true
                break
            }
        } while ((Get-Date) -lt $verifyUntil)

        Add-Check $restored 'Guard task restored Manual, DACL, and shortcut after service reinstall'
        Start-Sleep -Milliseconds 1000
        $afterService = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
        Add-Check ($afterService -and $afterService.Status -eq 'Stopped') 'Service is stopped after the guard run'
        $leftovers = @(Get-Process -Name 'tailscaled', 'tailscale-ipn' -ErrorAction SilentlyContinue)
        Add-Check ($leftovers.Count -eq 0) 'No Tailscale service processes remain after the guard run'
        try {
            $taskInfo = Get-ScheduledTaskInfo -TaskName $taskName -TaskPath '\'
            Add-Check ($taskInfo.LastTaskResult -eq 0) 'Guard task LastTaskResult is 0' "LastTaskResult=$($taskInfo.LastTaskResult)"
        } catch {
            Add-Check $false 'Guard task result is readable' $_.Exception.Message
        }
    }
}

Write-Output ''
Write-Output "RESULT: $($script:Passed) passed, $($script:Failed) failed"
if ($script:Failed -gt 0) {
    exit 1
}

Write-Output 'Next: from a non-elevated session, launch the Tailscale Start Menu shortcut and run "tailscale status".'
