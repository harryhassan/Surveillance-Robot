# Requires Administrator PowerShell.
# Opens TCP ports 9090, 8000, 5050, 5055 in BOTH Windows Defender Firewall AND
# the WSL2 Mirrored-Networking Hyper-V Firewall so browsers/phones on the same
# Wi-Fi can reach http://<laptop-ip>:5055/ without ERR_CONNECTION_TIMED_OUT.

$ErrorActionPreference = "Stop"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $isAdmin) {
    Write-Host "ERROR: Please run this script in PowerShell AS ADMINISTRATOR." -ForegroundColor Red
    Write-Host "Right-click PowerShell -> 'Run as administrator', then run:" -ForegroundColor Yellow
    Write-Host "  .\scripts\enable_lan_firewall.ps1" -ForegroundColor Yellow
    exit 1
}

$ports = 9090, 8000, 5050, 5055
$wslVmCreatorId = "{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}"

Write-Host "1. Configuring Windows Defender Firewall rule..." -ForegroundColor Cyan
Remove-NetFirewallRule -DisplayName "Surveillance Robot Bridge" -ErrorAction SilentlyContinue
New-NetFirewallRule `
    -DisplayName "Surveillance Robot Bridge" `
    -Direction Inbound `
    -Protocol TCP `
    -LocalPort $ports `
    -Action Allow `
    -Profile Any | Out-Null
Write-Host "   Windows Firewall rule enabled for TCP ports: $($ports -join ', ')" -ForegroundColor Green

Write-Host "2. Configuring WSL2 Hyper-V Firewall rule (for mirrored networking)..." -ForegroundColor Cyan
if (Get-Command New-NetFirewallHyperVRule -ErrorAction SilentlyContinue) {
    Remove-NetFirewallHyperVRule -Name "SurveillanceRobotWSL" -ErrorAction SilentlyContinue
    New-NetFirewallHyperVRule `
        -Name "SurveillanceRobotWSL" `
        -DisplayName "Surveillance Robot WSL Bridge" `
        -Direction Inbound `
        -VMCreatorId $wslVmCreatorId `
        -Protocol TCP `
        -LocalPorts $ports `
        -Action Allow | Out-Null
    Write-Host "   Hyper-V (WSL2) Firewall rule enabled for TCP ports: $($ports -join ', ')" -ForegroundColor Green
} else {
    Write-Host "   New-NetFirewallHyperVRule not available on this Windows build (skipped)." -ForegroundColor Yellow
}

$lanIps = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object {
        $_.IPAddress -notlike "127.*" -and
        $_.IPAddress -notlike "169.254.*" -and
        $_.InterfaceAlias -notlike "*WSL*" -and
        $_.InterfaceAlias -notlike "*Loopback*"
    }

Write-Host "`nDone! Open these URLs in Brave / Chrome / Phone:" -ForegroundColor Cyan
Write-Host "  This laptop: http://localhost:5055/" -ForegroundColor Green
foreach ($ip in $lanIps) {
    Write-Host "  Same Wi-Fi ($($ip.InterfaceAlias)): http://$($ip.IPAddress):5055/" -ForegroundColor Green
}
