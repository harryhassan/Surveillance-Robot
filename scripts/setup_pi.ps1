param(
    [string]$PiIp = "10.227.101.108",
    [string]$PiUser = "pi"
)

$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$mainPy = Join-Path $repoRoot "tracker_bot\pi_worker\main.py"
$wsProto = Join-Path $repoRoot "tracker_bot\pi_worker\ws_proto.py"

if (-not (Test-Path $mainPy) -or -not (Test-Path $wsProto)) {
    throw "Missing pi_worker files under $repoRoot\tracker_bot\pi_worker\"
}

Write-Host "Deploying WebSocket PIL worker to $PiUser@$PiIp ..." -ForegroundColor Cyan
Write-Host "(You will be prompted for your SSH password.)" -ForegroundColor DarkGray

scp $mainPy $wsProto "${PiUser}@${PiIp}:/home/${PiUser}/path_planning/"

$remoteScript = @'
set -e
sudo tee /etc/systemd/system/surveillance-dht11.service >/dev/null <<'EOF'
[Unit]
Description=Surveillance Robot DHT11 WebSocket Server (port 8765)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=pi
WorkingDirectory=/home/pi/dht11_pi
ExecStart=/home/pi/dht11_pi/venv/bin/python /home/pi/dht11_pi/dht11_ws_server.py
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

sudo tee /etc/systemd/system/surveillance-pil.service >/dev/null <<'EOF'
[Unit]
Description=Surveillance Robot Path Planning WebSocket Server (port 8766)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=pi
WorkingDirectory=/home/pi/path_planning
ExecStart=/usr/bin/python3 /home/pi/path_planning/main.py --ws-listen --ws-host 0.0.0.0 --ws-port 8766
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now surveillance-dht11.service surveillance-pil.service
systemctl is-active surveillance-dht11.service surveillance-pil.service
'@

$remoteScript = $remoteScript -replace "`r`n", "`n"
ssh "${PiUser}@${PiIp}" $remoteScript

Write-Host "`nDone! Services enabled and running on ${PiIp}:" -ForegroundColor Green
Write-Host "  DHT11 Sensor WS:    ws://${PiIp}:8765" -ForegroundColor Green
Write-Host "  Path Planner (PIL): ws://${PiIp}:8766" -ForegroundColor Green
