param(
    [int]$Port = 25599,
    [double]$Interval = 0.35,
    [int]$MinY = -63,
    [int]$MaxY = 319,
    [int]$Seconds = 0
)

# cutfollow.ps1 - следит за игроком и вырезает чанк прямо под ним, пока он летает.
# Запуск в фоне:
#   Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','cutfollow.ps1' -WindowStyle Hidden

$ErrorActionPreference = "Stop"
$logPath = Join-Path $PSScriptRoot "cutfollow.log"
$pidPath = Join-Path $PSScriptRoot "cutfollow.pid"

function Log([string]$s) {
    $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $s
    Add-Content -Path $logPath -Value $line -Encoding UTF8
}

$done = New-Object 'System.Collections.Generic.HashSet[string]'
$cutCount = 0
$client = $null
$writer = $null
$reader = $null

function Connect-Bridge {
    foreach ($fam in @([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.AddressFamily]::InterNetworkV6)) {
        $c = New-Object System.Net.Sockets.TcpClient($fam)
        try {
            if ($fam -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { $c.Connect("127.0.0.1", $Port) }
            else { $c.Connect("::1", $Port) }
            $c.NoDelay = $true
            return $c
        } catch { $c.Close() }
    }
    return $null
}

function Ensure-Connection {
    if ($null -ne $script:client) {
        try { if ($script:client.Connected) { return $true } } catch {}
        try { $script:client.Close() } catch {}
        $script:client = $null
    }
    $c = Connect-Bridge
    if ($null -eq $c) { return $false }
    $script:client = $c
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $stream = $c.GetStream()
    $script:writer = New-Object System.IO.StreamWriter($stream, $utf8)
    $script:writer.NewLine = "`n"
    $script:writer.AutoFlush = $true
    $script:reader = New-Object System.IO.StreamReader($stream, $utf8)
    return $true
}

function Send([string]$line) {
    $script:writer.WriteLine($line)
    return $script:reader.ReadLine()
}

Set-Content -Path $pidPath -Value $PID -Encoding ASCII
Log "start pid=$PID port=$Port interval=$Interval"
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$wasOffline = $false

try {
    while ($true) {
        if ($Seconds -gt 0 -and $sw.Elapsed.TotalSeconds -ge $Seconds) { break }

        if (-not (Ensure-Connection)) {
            if (-not $wasOffline) { Log "bridge offline, waiting..."; $wasOffline = $true }
            Start-Sleep -Milliseconds 500
            continue
        }
        if ($wasOffline) { Log "bridge reconnected"; $wasOffline = $false }

        $pos = $null
        try { $pos = Send "#pos" } catch { Log "send fail: $_"; try { $script:client.Close() } catch {}; $script:client = $null; Start-Sleep -Milliseconds 300; continue }

        if ($pos -match 'chunk=(-?\d+) (-?\d+)') {
            $cx = [int]$matches[1]
            $cz = [int]$matches[2]
            $key = "$cx,$cz"
            if (-not $done.Contains($key)) {
                $x1 = $cx * 16; $z1 = $cz * 16
                $x2 = $x1 + 15; $z2 = $z1 + 15
                try {
                    Send "forceload add $x1 $z1" | Out-Null
                    for ($y = $MinY; $y -le $MaxY; $y += 128) {
                        $y2 = [Math]::Min($y + 127, $MaxY)
                        Send "fill $x1 $y $z1 $x2 $y2 $z2 air" | Out-Null
                    }
                    Send "forceload remove $x1 $z1" | Out-Null
                } catch { Log "cmd fail chunk $cx $cz : $_"; try { $script:client.Close() } catch {}; $script:client = $null; continue }
                [void]$done.Add($key)
                $cutCount++
                Log "cut chunk $cx $cz (total $cutCount)"
            }
        }

        Start-Sleep -Milliseconds ([int]($Interval * 1000))
    }
} finally {
    Log "stop pid=$PID cut=$cutCount"
    if ($null -ne $client) { try { $client.Close() } catch {} }
    Remove-Item $pidPath -ErrorAction SilentlyContinue
}
