param(
    [int]$Port = 5055,
    [int]$StandalonePort = 0
)

$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$webDir = Join-Path $repoRoot "frontend\build\web"

function Find-Brave {
    $candidates = @(
        $env:CHROME_EXECUTABLE,
        "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\Application\brave.exe",
        "$env:ProgramFiles\BraveSoftware\Brave-Browser\Application\brave.exe",
        "${env:ProgramFiles(x86)}\BraveSoftware\Brave-Browser\Application\brave.exe"
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    return $null
}

$lanIps = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object {
        $_.IPAddress -notlike "127.*" -and
        $_.IPAddress -notlike "169.254.*" -and
        $_.InterfaceAlias -notlike "*WSL*" -and
        $_.InterfaceAlias -notlike "*Loopback*"
    }

$url = "http://localhost:$Port/"
$listening = $false
try {
    $tcp = Test-NetConnection -ComputerName "127.0.0.1" -Port $Port -WarningAction SilentlyContinue
    $listening = $tcp.TcpTestSucceeded
} catch {
    $listening = $false
}

if (-not $listening -and $StandalonePort -gt 0) {
    if (-not (Test-Path (Join-Path $webDir "index.html"))) {
        throw "Web build not found at $webDir. Run 'flutter build web --release' in frontend\ first."
    }
    $url = "http://localhost:$StandalonePort/"
    Write-Host "Bridge on port $Port is not running; serving $webDir on $url ..." -ForegroundColor Yellow
    Start-Process -FilePath "python" -ArgumentList "-m", "http.server", "$StandalonePort", "--directory", "`"$webDir`"" -WindowStyle Minimized
    Start-Sleep -Seconds 1
} elseif (-not $listening) {
    Write-Host "WARNING: Port $Port is not listening yet." -ForegroundColor Yellow
    Write-Host "Start the Desktop app -> Launcher -> 'Start All' (or 'Web & Mobile Bridge')," -ForegroundColor Yellow
    Write-Host "or re-run with: .\scripts\open_web_dashboard.ps1 -StandalonePort 8080" -ForegroundColor Yellow
}

Write-Host "`nParallel Web Dashboard URLs:" -ForegroundColor Cyan
Write-Host "  This laptop: $url" -ForegroundColor Green
if ($lanIps) {
    foreach ($ip in $lanIps) {
        $p = if ($StandalonePort -gt 0 -and -not $listening) { $StandalonePort } else { $Port }
        Write-Host "  Same Wi-Fi ($($ip.InterfaceAlias)): http://$($ip.IPAddress):$p/" -ForegroundColor Green
    }
}
Write-Host "`nIf blocked on another laptop/phone, run PowerShell as Administrator:" -ForegroundColor DarkGray
Write-Host '  New-NetFirewallRule -DisplayName "Surveillance Robot Bridge" -Direction Inbound -Protocol TCP -LocalPort 9090,8000,5050,5055 -Action Allow' -ForegroundColor DarkGray

$brave = Find-Brave
if ($brave) {
    Write-Host "`nOpening Brave: $url" -ForegroundColor Cyan
    Start-Process -FilePath $brave -ArgumentList $url
} else {
    Write-Host "`nOpening default browser: $url" -ForegroundColor Cyan
    Start-Process $url
}
