param(
    [switch]$Install
)

$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$apkPath = Join-Path $repoRoot "frontend\build\app\outputs\flutter-apk\app-release.apk"

$adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
if (-not $adb -and (Test-Path "C:\platform-tools\adb.exe")) {
    $adb = "C:\platform-tools\adb.exe"
}

if ($adb) {
    $devices = (& $adb devices | Select-String -Pattern "\tdevice$")
    if ($devices) {
        Write-Host "Connected Android device detected via USB:" -ForegroundColor Green
        $devices | ForEach-Object { Write-Host "  $_" }

        if ($Install) {
            if (-not (Test-Path $apkPath)) {
                throw "APK not found at $apkPath. Run 'flutter build apk --release' in frontend\ first."
            }
            Write-Host "Installing APK: $apkPath" -ForegroundColor Cyan
            & $adb install -r $apkPath
        }

        Write-Host "Setting up USB port forwarding (adb reverse) for parallel dashboard access..." -ForegroundColor Cyan
        foreach ($port in 9090, 8000, 5050, 5055) {
            & $adb reverse "tcp:$port" "tcp:$port" | Out-Null
            Write-Host "  Forwarded phone localhost:$port -> laptop localhost:$port"
        }
        Write-Host "USB ready! In the Android app: Settings -> 'Use USB (localhost)'." -ForegroundColor Green
    } else {
        Write-Host "No USB Android device detected (plug in with USB debugging enabled for USB mode)." -ForegroundColor Yellow
    }
} else {
    Write-Host "adb not found in PATH." -ForegroundColor Yellow
}

$lanIps = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object {
        $_.IPAddress -notlike "127.*" -and
        $_.IPAddress -notlike "169.254.*" -and
        $_.InterfaceAlias -notlike "*WSL*" -and
        $_.InterfaceAlias -notlike "*Loopback*"
    }

Write-Host "`nWi-Fi / Same-Network Connection:" -ForegroundColor Cyan
if ($lanIps) {
    foreach ($ip in $lanIps) {
        Write-Host "  $($ip.InterfaceAlias): $($ip.IPAddress)  (Web Dashboard: http://$($ip.IPAddress):5055/)"
    }
    Write-Host "In the Android app: Settings -> Laptop IP -> 'Connect Wi-Fi'." -ForegroundColor Green
    Write-Host "In Brave / any browser on Wi-Fi: open http://<laptop-ip>:5055/" -ForegroundColor Green
} else {
    Write-Host "  No active LAN IPv4 address found (check Wi-Fi connection)."
}

Write-Host "`nIf Wi-Fi is blocked by Windows Firewall, run PowerShell as Administrator:" -ForegroundColor DarkGray
Write-Host '  New-NetFirewallRule -DisplayName "Surveillance Robot Bridge" -Direction Inbound -Protocol TCP -LocalPort 9090,8000,5050,5055 -Action Allow' -ForegroundColor DarkGray
