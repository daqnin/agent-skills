#Requires -Version 5.1

$configPath = Join-Path $PSScriptRoot 'config.json'
if (-not (Test-Path -LiteralPath $configPath)) {
    exit 1
}

$config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$serviceName = [string]$config.ServiceName
$tailscaleDir = [string]$config.TailscaleDir
$tailscaleGui = [string]$config.TailscaleGui

try {
    Add-Type -AssemblyName System.ServiceProcess
    $service = Get-Service -Name $serviceName -ErrorAction Stop
    if ($service.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Running) {
        $service.Start()
        $service.WaitForStatus(
            [System.ServiceProcess.ServiceControllerStatus]::Running,
            [TimeSpan]::FromSeconds(15)
        )
    }
} catch {
}

if (Test-Path -LiteralPath $tailscaleGui) {
    Start-Process -FilePath $tailscaleGui -WorkingDirectory $tailscaleDir
}
