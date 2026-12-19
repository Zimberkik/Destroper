param(
    [int]$Port = 25599,
    [int]$Count = 170000,
    [int]$Batch = 2000,
    [int]$Rate = 20,
    [int]$PauseSec = 3,
    [int]$Spread = 20,
    [ValidateSet("zombie","armor_stand","bat","item","tnt","arrow")][string]$Type = "zombie",
    [string]$Center = "",
    [switch]$Ghost
)

# spawn_safe.ps1 - аккуратный спавн сущностей через мост Destroper.
# Пачки по $Batch команд, rate $Rate/тик, пауза $PauseSec между пачками.
# Прогресс считается по счётчику "отправлено" моста, поэтому кик не ломает учёт:
# потерянная при кике пачка будет доспавнена после возврата в мир.

$ErrorActionPreference = "Stop"
$logPath = Join-Path $PSScriptRoot "spawn_safe.log"
$pidPath = Join-Path $PSScriptRoot "spawn_safe.pid"
$tmpFile = Join-Path $env:TEMP "spawn_safe_batch.txt"

function Log([string]$s) {
    $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $s
    Add-Content -Path $logPath -Value $line -Encoding UTF8
}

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

function Send-Line([string]$line) {
    $script:writer.WriteLine($line)
    return $script:reader.ReadLine()
}

function Get-Sent {
    $r = Send-Line "#status"
    if ($r -match 'отправлено\s+(\d+)') { return [long]$Matches[1] }
    throw "cannot parse status: $r"
}

function Get-Pos {
    $r = Send-Line "#pos"
    if ($r -match '(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)') {
        return @([int][double]$Matches[1], [int][double]$Matches[2], [int][double]$Matches[3])
    }
    return $null
}

function New-BatchFile([string]$path, [int]$n, [int]$cx, [int]$cy, [int]$cz, [int]$spread, [string]$type) {
    $rng = New-Object System.Random
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $n; $i++) {
        $x = $cx + $rng.Next(-$spread, $spread + 1)
        $y = $cy + 2 + $rng.Next(0, 12)
        $z = $cz + $rng.Next(-$spread, $spread + 1)
        $line = switch ($type) {
            "zombie"      { "summon zombie $x $y $z {NoAI:1b}" }
            "armor_stand" { "summon armor_stand $x $y $z {NoGravity:1b,Invisible:1b}" }
            "bat"         { "summon bat $x $y $z" }
            "item"        { "summon item $x $y $z {Item:{id:""minecraft:stone"",Count:1b}}" }
            "tnt"         { "summon tnt $x $y $z {fuse:100s}" }
            "arrow"       { "summon arrow $x $y $z" }
        }
        [void]$sb.AppendLine($line)
    }
    [System.IO.File]::WriteAllText($path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
}

Set-Content -Path $pidPath -Value $PID -Encoding ASCII
Log "start pid=$PID count=$Count batch=$Batch rate=$Rate pause=$PauseSec spread=$Spread type=$Type center='$Center'"

$centerSet = $false
$cx = 0; $cy = 100; $cz = 0
$sentStart = -1
$added = 0
$kicks = 0
$offlineLogged = $false

try {
    while ($true) {
        if (-not (Ensure-Connection)) {
            if (-not $offlineLogged) { Log "bridge offline, waiting..."; $offlineLogged = $true }
            Start-Sleep -Seconds 2
            continue
        }

        if ($Center -and -not $centerSet) {
            $p = $Center.Trim() -split '\s+'
            if ($p.Count -ge 3) { $cx = [int][double]$p[0]; $cy = [int][double]$p[1]; $cz = [int][double]$p[2] }
            $centerSet = $true
        } elseif (-not $centerSet) {
            try { $pos = Get-Pos } catch { $pos = $null }
            if ($null -eq $pos) { Start-Sleep -Seconds 2; continue }
            $cx = $pos[0]; $cy = $pos[1]; $cz = $pos[2]
            $centerSet = $true
            Log "center = $cx $cy $cz"
        }

        try { $sentNow = Get-Sent } catch { $script:client = $null; continue }
        if ($sentStart -lt 0) {
            $sentStart = $sentNow
            Log "sent baseline = $sentStart"
            if ($Ghost) {
                $g = Send-Line "#ghost on"
                Log "ghost: $g"
            }
        }
        $added = $sentNow - $sentStart

        if ($added -ge $Count) { Log "target reached: added=$added"; break }

        $n = [Math]::Min($Batch, $Count - $added)
        New-BatchFile $tmpFile $n $cx $cy $cz $Spread $Type

        try {
            [void](Send-Line "#rate $Rate")
            $r = Send-Line ("#file " + $tmpFile)
            if ($r -match '^err') {
                Log "file refused: $r (offline? waiting)"
                Start-Sleep -Seconds 3
                continue
            }
            [void](Send-Line "#wait")
        } catch {
            Log "send fail: $_"
            try { $script:client.Close() } catch {}
            $script:client = $null
            Start-Sleep -Seconds 2
            continue
        }

        Start-Sleep -Seconds $PauseSec

        try { $sentAfter = Get-Sent } catch { $script:client = $null; continue }
        $delta = $sentAfter - $sentNow
        if ($delta -lt $n) {
            $kicks++
            Log "short: sent $delta/$n (kick #$kicks?), total added=$($sentAfter - $sentStart)"
            Start-Sleep -Seconds 6
        } else {
            Log "batch ok: +$delta, total added=$($sentAfter - $sentStart)/$Count"
        }
    }
    Log "done: added=$added kicks=$kicks"
} finally {
    if ($null -ne $client) { try { $client.Close() } catch {} }
    Remove-Item $pidPath -ErrorAction SilentlyContinue
}
