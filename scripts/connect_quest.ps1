# Forward WebXR (8088) and rosbridge (9090) ports to a USB-connected Meta Quest 2
# so http://localhost:8088/ works as a secure WebXR context in Meta Quest Browser.
# WSL2 uses networkingMode=mirrored, so Windows localhost forwards directly to WSL2.

$ErrorActionPreference = "Continue"

$adb = "C:\platform-tools\adb.exe"
if (-not (Test-Path $adb)) {
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) {
        $adb = $cmd.Source
    } else {
        Write-Host "[ERROR] adb.exe not found in C:\platform-tools\ or PATH." -ForegroundColor Red
        exit 1
    }
}

Write-Host "Using ADB: $adb"
$devicesOut = & $adb devices
Write-Host ($devicesOut | Out-String)

$attached = $devicesOut | Where-Object { $_ -match "\tdevice$" }
$unauth = $devicesOut | Where-Object { $_ -match "\tunauthorized$" }

if ($unauth) {
    Write-Host "[WARN] Headset detected but UNAUTHORIZED." -ForegroundColor Yellow
    Write-Host "       Put on the Meta Quest 2 and click 'Allow USB Debugging' (Always allow)."
}

if (-not $attached) {
    Write-Host "[WARN] No authorized Quest 2 attached via USB." -ForegroundColor Yellow
    Write-Host "       Connect the headset with Developer Mode enabled, then re-run this script."
} else {
    Write-Host "Setting up adb reverse for ports 8088 (WebXR) and 9090 (rosbridge)..."
    & $adb reverse tcp:8088 tcp:8088
    & $adb reverse tcp:9090 tcp:9090
    Write-Host "Active reverse forwards:"
    & $adb reverse --list
}

Write-Host ""
Write-Host "Checking Windows <-> WSL2 localhost reachability..."

try {
    $resp = Invoke-WebRequest -Uri "http://127.0.0.1:8088/health" -TimeoutSec 3 -UseBasicParsing
    Write-Host "[OK] WebXR server (http://127.0.0.1:8088/health) -> HTTP $($resp.StatusCode)" -ForegroundColor Green
} catch {
    Write-Host "[INFO] WebXR server (port 8088) not running yet. Start with: ros2 launch vr_teleop vr_teleop.launch.py" -ForegroundColor Yellow
}

$tcp = New-Object System.Net.Sockets.TcpClient
try {
    $iar = $tcp.BeginConnect("127.0.0.1", 9090, $null, $null)
    if ($iar.AsyncWaitHandle.WaitOne(1500, $false) -and $tcp.Connected) {
        Write-Host "[OK] rosbridge WebSocket (ws://localhost:9090) is reachable." -ForegroundColor Green
    } else {
        Write-Host "[INFO] rosbridge (port 9090) not running yet. Start ROS Bridge in Flutter Launcher or pass rosbridge:=true." -ForegroundColor Yellow
    }
} finally {
    $tcp.Close()
}

Write-Host ""
Write-Host "Open this URL in Meta Quest Browser (or desktop browser preview):" -ForegroundColor Cyan
Write-Host "  http://localhost:8088/" -ForegroundColor White
