#Requires -Version 5.1
<#
.SYNOPSIS
Removes the Tailscale manual-start guard and restores the original service and shortcuts.
#>
[CmdletBinding()]
param(
    [string] $InstallDir = (Join-Path $env:ProgramData 'TailscaleManualStart')
)

$ErrorActionPreference = 'Stop'

function Assert-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run this uninstaller from an elevated PowerShell session.'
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
$statePath = Join-Path $installRoot 'state.json'
$configPath = Join-Path $installRoot 'config.json'
$state = $null
$config = $null
if (Test-Path -LiteralPath $statePath) {
    try {
        $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Write-Warning "Could not read $statePath"
    }
}
if (Test-Path -LiteralPath $configPath) {
    try {
        $config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Write-Warning "Could not read $configPath"
    }
}

$taskName = 'Tailscale-ManualStart-Guard'
if ($state -and $state.TaskName) {
    $taskName = [string]$state.TaskName
} elseif ($config -and $config.TaskName) {
    $taskName = [string]$config.TaskName
}

$serviceName = 'Tailscale'
if ($state -and $state.ServiceName) {
    $serviceName = [string]$state.ServiceName
} elseif ($config -and $config.ServiceName) {
    $serviceName = [string]$config.ServiceName
}

$task = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
if ($task) {
    Unregister-ScheduledTask -TaskName $taskName -TaskPath '\' -Confirm:$false
    Write-Output "Removed scheduled task: \\$taskName"
} else {
    Write-Output "Scheduled task not found: \\$taskName"
}

$wsh = New-Object -ComObject WScript.Shell
$restoredShortcuts = 0
if ($state -and $state.Shortcuts) {
    foreach ($saved in @($state.Shortcuts)) {
        $path = [string]$saved.Path
        if (-not $path -or -not (Test-Path -LiteralPath $path)) {
            continue
        }
        $lnk = $wsh.CreateShortcut($path)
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
        $restoredShortcuts++
        Write-Output "Restored shortcut: $path"
    }
} elseif ($config -and $config.TailscaleGui) {
    $tailscaleGui = [string]$config.TailscaleGui
    $tailscaleDir = [string]$config.TailscaleDir
    foreach ($shortcut in @(Get-TailscaleShortcuts)) {
        $lnk = $wsh.CreateShortcut($shortcut.FullName)
        $lnk.TargetPath = $tailscaleGui
        $lnk.Arguments = ''
        $lnk.WorkingDirectory = $tailscaleDir
        $lnk.IconLocation = '{0},0' -f $tailscaleGui
        $lnk.Description = 'Tailscale'
        $lnk.Save()
        $restoredShortcuts++
        Write-Output "Restored shortcut: $($shortcut.FullName)"
    }
}
if ($restoredShortcuts -eq 0) {
    Write-Warning 'No saved Tailscale shortcut was restored.'
}

$service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($service) {
    if ($service.Status -ne 'Stopped') {
        try {
            Stop-Service -Name $serviceName -Force -ErrorAction Stop
            $service.WaitForStatus(
                [System.ServiceProcess.ServiceControllerStatus]::Stopped,
                [TimeSpan]::FromSeconds(15)
            )
        } catch {
            Write-Warning "Could not stop $serviceName before restoring its configuration: $($_.Exception.Message)"
        }
    }

    $originalStart = 2
    if ($state -and $null -ne $state.OriginalServiceStart) {
        $originalStart = [int]$state.OriginalServiceStart
    }
    $startOption = switch ($originalStart) {
        0 { 'boot' }
        1 { 'system' }
        2 { 'auto' }
        3 { 'demand' }
        4 { 'disabled' }
        default { 'auto' }
    }
    & sc.exe config $serviceName start= $startOption | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Output "Restored service startup: $startOption (Start=$originalStart)"
    } else {
        Write-Warning "Could not restore $serviceName startup type; sc.exe exited with $LASTEXITCODE"
    }

    if ($state -and $state.OriginalServiceSddl) {
        & sc.exe sdset $serviceName ([string]$state.OriginalServiceSddl) | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Output 'Restored original service security descriptor.'
        } else {
            Write-Warning "Could not restore $serviceName security descriptor; sc.exe exited with $LASTEXITCODE"
        }
    } else {
        Write-Warning 'No saved original service security descriptor was found.'
    }
} else {
    Write-Output "Service not found during uninstall: $serviceName"
}

if (Test-Path -LiteralPath $installRoot) {
    $hasMarker = (Test-Path -LiteralPath (Join-Path $installRoot 'config.json')) -or
                (Test-Path -LiteralPath (Join-Path $installRoot 'state.json')) -or
                (Test-Path -LiteralPath (Join-Path $installRoot 'tailscale-guard.ps1'))
    if ($hasMarker) {
        Remove-Item -LiteralPath $installRoot -Recurse -Force
        Write-Output "Removed install directory: $installRoot"
    } else {
        Write-Warning "Refusing to remove $installRoot because it has no TailscaleManualStart marker files."
    }
}

Write-Output 'RESULT: uninstalled'
