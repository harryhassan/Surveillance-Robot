$ErrorActionPreference = 'Stop'
$macPrefix = 'b8-27-eb'

function Convert-IPv4ToNumber([string]$address) {
    $bytes = [System.Net.IPAddress]::Parse($address).GetAddressBytes()
    return ([uint64]$bytes[0] * 16777216) + ([uint64]$bytes[1] * 65536) + ([uint64]$bytes[2] * 256) + [uint64]$bytes[3]
}

function Convert-NumberToIPv4([uint64]$number) {
    $bytes = [byte[]]@(
        [byte](($number -shr 24) -band 255),
        [byte](($number -shr 16) -band 255),
        [byte](($number -shr 8) -band 255),
        [byte]($number -band 255)
    )
    return ([System.Net.IPAddress]::new($bytes)).ToString()
}

$addresses = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object {
    $_.AddressState -eq 'Preferred' -and
    $_.PrefixLength -ge 16 -and $_.PrefixLength -le 30 -and
    $_.IPAddress -notmatch '^(127\.|169\.254\.)' -and
    ($_.IPAddress -match '^10\.' -or $_.IPAddress -match '^192\.168\.' -or $_.IPAddress -match '^172\.(1[6-9]|2[0-9]|3[01])\.')
}

$networks = foreach ($entry in $addresses) {
    $hostNumber = Convert-IPv4ToNumber $entry.IPAddress
    $hostCount = [uint64][math]::Pow(2, 32 - $entry.PrefixLength)
    if ($hostCount -gt 1024) { continue }
    $mask = [uint64]([math]::Pow(2, 32) - $hostCount)
    $networkNumber = $hostNumber -band $mask
    [pscustomobject]@{
        InterfaceIndex = $entry.InterfaceIndex
        InterfaceAlias = $entry.InterfaceAlias
        NetworkNumber = $networkNumber
        HostCount = $hostCount
        Subnet = "$(Convert-NumberToIPv4 $networkNumber)/$($entry.PrefixLength)"
        Priority = if ($entry.InterfaceAlias -match '(?i)hotspot|local area connection') { 0 } else { 1 }
    }
}

$networks = @($networks | Sort-Object Priority, InterfaceIndex, NetworkNumber -Unique)
$searchedSubnets = @()

foreach ($network in $networks) {
    $searchedSubnets += $network.Subnet
    $pings = [System.Collections.Generic.List[object]]::new()
    $tasks = [System.Collections.Generic.List[System.Threading.Tasks.Task]]::new()

    for ($offset = 1; $offset -lt ($network.HostCount - 1); $offset++) {
        $target = Convert-NumberToIPv4 ($network.NetworkNumber + [uint64]$offset)
        $ping = [System.Net.NetworkInformation.Ping]::new()
        try {
            $task = $ping.SendPingAsync($target, 450)
            $pings.Add($ping)
            $tasks.Add($task)
        } catch {
            $ping.Dispose()
        }
    }

    if ($tasks.Count -gt 0) {
        try {
            [void][System.Threading.Tasks.Task]::WaitAll($tasks.ToArray(), 2500)
        } catch {
            # Individual ping failures are expected; neighbor lookup below is authoritative.
        }
    }
    foreach ($ping in $pings) { $ping.Dispose() }

    $minimumAddress = $network.NetworkNumber + 1
    $maximumAddress = $network.NetworkNumber + $network.HostCount - 2
    $matches = Get-NetNeighbor -InterfaceIndex $network.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object {
            $_.State -ne 'Unreachable' -and
            $_.LinkLayerAddress -and
            (Convert-IPv4ToNumber $_.IPAddress) -ge $minimumAddress -and
            (Convert-IPv4ToNumber $_.IPAddress) -le $maximumAddress -and
            $_.LinkLayerAddress.Replace(':', '-').ToLowerInvariant().StartsWith($macPrefix)
        } | Sort-Object IPAddress

    if ($matches) {
        $match = $matches | Select-Object -First 1
        [pscustomobject]@{
            ip = $match.IPAddress
            mac = $match.LinkLayerAddress
            interface = $network.InterfaceAlias
            subnet = $network.Subnet
            subnets = $searchedSubnets
        } | ConvertTo-Json -Compress
        exit 0
    }
}

[pscustomobject]@{ ip = $null; subnets = $searchedSubnets } | ConvertTo-Json -Compress
