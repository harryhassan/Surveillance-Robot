param(
    [string]$Distro = "Ubuntu-24.04",
    [string]$Workspace = '$HOME/surveillance_ros_ws',
    [switch]$InstallDeps
)

$ErrorActionPreference = "Stop"

$repoWin = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if ($repoWin -match '^([A-Za-z]):\\(.*)$') {
    $drive = $Matches[1].ToLower()
    $rest = $Matches[2] -replace '\\', '/'
    $wslRepo = "/mnt/$drive/$rest"
} else {
    throw "Unsupported repo path format: $repoWin"
}

$argsList = @(
    "-d", $Distro,
    "--", "bash", "$wslRepo/scripts/connect_wsl.sh",
    "--repo", "$wslRepo/tracker_bot",
    "--workspace", $Workspace
)
if ($InstallDeps) {
    $argsList += "--install-deps"
}

Write-Host "Connecting Tracker-Bot to WSL ($Distro) workspace $Workspace..." -ForegroundColor Cyan
& wsl @argsList
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}
