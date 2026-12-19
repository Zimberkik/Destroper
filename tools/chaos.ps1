param(
    [int]$Port = 25599,
    [int]$Radius = 32,
    [int]$Batch = 6,
    [int]$Seed = 0,
    [switch]$NoClearBottom
)

# chaos.ps1 - заполняет чанки вокруг игрока случайным хаосом:
#   чистка дна от бедрока, лава-столбы (лавакасты), вода,
#   обломки из бедрока с незераком, редстоун-факелы в воздухе.
#
# Фоновый запуск:
#   Start-Process powershell -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File "C:\ERA 3.6\Destroper\tools\chaos.ps1"' -WindowStyle Hidden
# Стоп: Stop-Process -Id (Get-Content "C:\ERA 3.6\Destroper\tools\chaos.pid")

$ErrorActionPreference = "Stop"
$logPath = Join-Path $PSScriptRoot "chaos.log"
$pidPath = Join-Path $PSScriptRoot "chaos.pid"

function Log([string]$s) {
    $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $s
    Add-Content -Path $logPath -Value $line -Encoding UTF8
}

$rng = if ($Seed -ne 0) { New-Object System.Random($Seed) } else { New-Object System.Random }
$done = New-Object 'System.Collections.Generic.HashSet[string]'
$total = 0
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

function SendBatch([string[]]$lines) {
    foreach ($l in $lines) { $script:writer.WriteLine($l) }
    $n = $lines.Count
    for ($i = 0; $i -lt $n; $i++) {
        $task = $script:reader.ReadLineAsync()
        if (-not $task.Wait(5000)) { throw "timeout waiting reply $i/$n" }
        if ($null -eq $task.Result) { throw "connection closed at reply $i/$n" }
    }
}

function New-ChunkChaos([int]$cx, [int]$cz) {
    $cmds = New-Object System.Collections.Generic.List[string]
    $x0 = $cx * 16
    $z0 = $cz * 16
    $x1 = $x0 + 15
    $z1 = $z0 + 15

    # 0. чистка дна от бедрока
    if (-not $NoClearBottom) {
        $cmds.Add("fill $x0 -64 $z0 $x1 -60 $z1 air")
    }

    # 1. lava casts - столбы лавы
    if ($rng.NextDouble() -lt 0.55) {
        $n = $rng.Next(1, 4)
        for ($i = 0; $i -lt $n; $i++) {
            $x = $x0 + $rng.Next(0, 16)
            $z = $z0 + $rng.Next(0, 16)
            $top = $rng.Next(60, 140)
            $cmds.Add("fill $x -60 $z $x $top $z lava")
        }
    }

    # 2. water
    if ($rng.NextDouble() -lt 0.5) {
        $n = $rng.Next(1, 3)
        for ($i = 0; $i -lt $n; $i++) {
            $x = $x0 + $rng.Next(0, 16)
            $z = $z0 + $rng.Next(0, 16)
            $top = $rng.Next(40, 120)
            $cmds.Add("fill $x -60 $z $x $top $z water")
        }
    }

    # 3. bedrock + netherrack chunk stubs
    if ($rng.NextDouble() -lt 0.6) {
        $w = $rng.Next(4, 11)
        $d = $rng.Next(4, 11)
        $h = $rng.Next(3, 9)
        $sx = $x0 + $rng.Next(0, 16 - $w + 1)
        $sz = $z0 + $rng.Next(0, 16 - $d + 1)
        $sy = $rng.Next(20, 100)
        $ex = $sx + $w - 1
        $ey = $sy + $h - 1
        $ez = $sz + $d - 1
        $cmds.Add("fill $sx $sy $sz $ex $ey $ez bedrock")
        $nn = $rng.Next(6, 22)
        for ($i = 0; $i -lt $nn; $i++) {
            $px = $sx + $rng.Next(0, $w)
            $py = $sy + $rng.Next(0, $h)
            $pz = $sz + $rng.Next(0, $d)
            $cmds.Add("setblock $px $py $pz netherrack")
        }
    }

    # 4. redstone torches in air
    if ($rng.NextDouble() -lt 0.7) {
        $n = $rng.Next(3, 9)
        for ($i = 0; $i -lt $n; $i++) {
            $x = $x0 + $rng.Next(0, 16)
            $z = $z0 + $rng.Next(0, 16)
            $y = $rng.Next(10, 130)
            $cmds.Add("setblock $x $y $z redstone_torch")
        }
    }

    return $cmds
}

Set-Content -Path $pidPath -Value $PID -Encoding ASCII
Log "start pid=$PID radius=$Radius batch=$Batch clearBottom=$(-not $NoClearBottom)"
$wasOffline = $false

try {
    while ($true) {
        if (-not (Ensure-Connection)) {
            if (-not $wasOffline) { Log "bridge offline, waiting..."; $wasOffline = $true }
            Start-Sleep -Milliseconds 500
            continue
        }
        if ($wasOffline) { Log "bridge reconnected"; $wasOffline = $false }

        $pos = $null
        try {
            $script:writer.WriteLine("#pos")
            $pos = $script:reader.ReadLine()
        } catch {
            Log "pos fail: $_"
            try { $script:client.Close() } catch {}
            $script:client = $null
            Start-Sleep -Milliseconds 300
            continue
        }

        if ($pos -match 'chunk=(-?\d+) (-?\d+)') {
            $pcx = [int]$matches[1]
            $pcz = [int]$matches[2]

            $todo = New-Object System.Collections.ArrayList
            for ($dx = -$Radius; $dx -le $Radius; $dx++) {
                for ($dz = -$Radius; $dz -le $Radius; $dz++) {
                    $cx = $pcx + $dx
                    $cz = $pcz + $dz
                    $key = "$cx,$cz"
                    if (-not $done.Contains($key)) {
                        [void]$todo.Add(@($cx, $cz, ($dx * $dx + $dz * $dz)))
                    }
                }
            }

            if ($todo.Count -eq 0) {
                Start-Sleep -Milliseconds 500
                continue
            }

            $sorted = $todo | Sort-Object { $_[2] }
            $take = [Math]::Min($Batch, $sorted.Count)

            for ($i = 0; $i -lt $take; $i++) {
                $cx = $sorted[$i][0]
                $cz = $sorted[$i][1]
                $x1 = $cx * 16
                $z1 = $cz * 16
                $cmds = New-ChunkChaos $cx $cz
                $payload = New-Object System.Collections.Generic.List[string]
                $payload.Add("forceload add $x1 $z1")
                foreach ($c in $cmds) { $payload.Add($c) }
                $payload.Add("forceload remove $x1 $z1")
                try {
                    SendBatch $payload.ToArray()
                } catch {
                    Log "cmd fail chunk $cx $cz : $_"
                    try { $script:client.Close() } catch {}
                    $script:client = $null
                    break
                }
                [void]$done.Add("$cx,$cz")
                $total++
                if ($total % 20 -eq 0) { Log "done $total chunks (last $cx $cz, queued $($sorted.Count - $i - 1))" }
            }
        }

        Start-Sleep -Milliseconds 50
    }
} finally {
    Log "stop pid=$PID total=$total"
    if ($null -ne $client) { try { $client.Close() } catch {} }
    Remove-Item $pidPath -ErrorAction SilentlyContinue
}
