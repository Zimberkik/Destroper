param(
    [ValidateSet("build","spawn","all")][string]$Mode = "all",
    [int]$Port = 25599,
    [string]$Center = "",
    [int]$Size = 24,
    [int]$Count = 100000,
    [ValidateSet("armor_stand","zombie","bat","item","tnt","arrow")][string]$Type = "armor_stand",
    [int]$Rate = 40,
    [int]$Spread = 20,
    [switch]$DryRun,
    [switch]$NoWait,
    [switch]$KeepFiles
)

# lagmachine.ps1 - строит лаг-арену и спавнит пачку сущностей через мост Destroper.
#
#   .\lagmachine.ps1 -DryRun                      # только сгенерировать файлы команд
#   .\lagmachine.ps1 -Mode build                  # только построить арену
#   .\lagmachine.ps1 -Mode spawn -Count 200000    # только спавн
#   .\lagmachine.ps1                             # всё: арена + 100k armor_stand
#   .\lagmachine.ps1 -Type zombie -Count 50000    # 50k зомби (NoAI)
#   .\lagmachine.ps1 -Center "0 100 0"            # без игрока, в заданных координатах
#
# Фоновый запуск:
#   Start-Process powershell -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File "C:\ERA 3.6\Destroper\tools\lagmachine.ps1"' -WindowStyle Hidden
# Стоп: Stop-Process -Id (Get-Content "C:\ERA 3.6\Destroper\tools\lagmachine.pid")

$ErrorActionPreference = "Stop"
$logPath   = Join-Path $PSScriptRoot "lagmachine.log"
$pidPath   = Join-Path $PSScriptRoot "lagmachine.pid"
$buildFile = Join-Path $env:TEMP "lag_build.txt"
$spawnFile = Join-Path $env:TEMP "lag_spawn.txt"

function Log([string]$s) {
    $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $s
    Add-Content -Path $logPath -Value $line -Encoding UTF8
}

# ---------- мост ----------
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

function Get-PosCoords {
    $r = Send-Line "#pos"
    if ($r -match '(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)') {
        return @([int][double]$Matches[1], [int][double]$Matches[2], [int][double]$Matches[3])
    }
    throw "cannot parse #pos: $r"
}

function Send-File([string]$path, [int]$rate) {
    if ($rate -gt 0) { [void](Send-Line "#rate $rate") }
    $r = Send-Line ("#file " + $path)
    Log "file queued: $r"
    if ($r -match '^err') { throw "bridge refused file: $r" }
    return $r
}

function Wait-Drain([int]$timeoutSec = 1800) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $timeoutSec) {
        $s = Send-Line "#status"
        if ($s -match 'в очереди\s+(\d+)') {
            if ([int]$Matches[1] -le 0) { return $true }
        }
        Start-Sleep -Seconds 3
    }
    return $false
}

# ---------- строительство ----------
function New-BuildCommands([int]$cx, [int]$cy, [int]$cz, [int]$size) {
    $cmds = New-Object System.Collections.Generic.List[string]
    $half = [int]($size / 2)
    $x0 = $cx - $half; $x1 = $cx + $half
    $z0 = $cz - $half; $z1 = $cz + $half
    $top = $cy + 6

    # платформа
    $cmds.Add("fill $x0 $cy $z0 $x1 $cy $z1 stone_bricks")
    # стены по периметру
    $cmds.Add("fill $x0 $($cy+1) $z0 $x1 $top $z0 stone_bricks")
    $cmds.Add("fill $x0 $($cy+1) $z1 $x1 $top $z1 stone_bricks")
    $cmds.Add("fill $x0 $($cy+1) $($z0+1) $x0 $top $($z1-1) stone_bricks")
    $cmds.Add("fill $x1 $($cy+1) $($z0+1) $x1 $top $($z1-1) stone_bricks")

    # 4 башни с водопадами и дырками в полу (вода уходит вниз)
    $towers = @(
        @(($x0 + 2), ($z0 + 2)),
        @(($x1 - 2), ($z0 + 2)),
        @(($x0 + 2), ($z1 - 2)),
        @(($x1 - 2), ($z1 - 2))
    )
    foreach ($t in $towers) {
        $tx = $t[0]; $tz = $t[1]
        $cmds.Add("fill $($tx-2) $($cy+1) $($tz-2) $($tx+2) $($cy+18) $($tz+2) stone_bricks")
        $cmds.Add("fill $($tx-1) $($cy+1) $($tz-1) $($tx+1) $($cy+17) $($tz+1) air")
        $cmds.Add("fill $($tx-1) $($cy+8) $($tz-1) $($tx+1) $($cy+17) $($tz+1) water")
        $cmds.Add("fill $($tx-1) $cy $($tz-1) $($tx+1) $cy $($tz+1) air")
    }

    # декор: редстоун-факелы по стенам
    for ($i = $x0 + 2; $i -le $x1 - 2; $i += 4) {
        $cmds.Add("setblock $i $($cy+7) $z0 redstone_torch")
        $cmds.Add("setblock $i $($cy+7) $z1 redstone_torch")
    }
    for ($i = $z0 + 2; $i -le $z1 - 2; $i += 4) {
        $cmds.Add("setblock $x0 $($cy+7) $i redstone_torch")
        $cmds.Add("setblock $x1 $($cy+7) $i redstone_torch")
    }

    # ряд поршней с блоками
    for ($i = 0; $i -lt 6; $i++) {
        $px = $cx - 3 + $i
        $cmds.Add("setblock $px $($cy+1) $($cz-5) piston[facing=south]")
        $cmds.Add("setblock $px $($cy+1) $($cz-4) stone")
    }

    return $cmds
}

# ---------- спавн ----------
function New-SpawnFile([string]$path, [int]$cx, [int]$cy, [int]$cz, [int]$count, [int]$spread, [string]$type) {
    $rng = New-Object System.Random
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $count; $i++) {
        $x = $cx + $rng.Next(-$spread, $spread + 1)
        $y = $cy + 2 + $rng.Next(0, 12)
        $z = $cz + $rng.Next(-$spread, $spread + 1)
        $line = switch ($type) {
            "armor_stand" { "summon armor_stand $x $y $z {NoGravity:1b,Invisible:1b}" }
            "zombie"      { "summon zombie $x $y $z {NoAI:1b}" }
            "bat"         { "summon bat $x $y $z" }
            "item"        { "summon item $x $y $z {Item:{id:""minecraft:stone"",Count:1b}}" }
            "tnt"         { "summon tnt $x $y $z {fuse:100s}" }
            "arrow"       { "summon arrow $x $y $z" }
        }
        [void]$sb.AppendLine($line)
    }
    [System.IO.File]::WriteAllText($path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    return $count
}

# ---------- main ----------
Set-Content -Path $pidPath -Value $PID -Encoding ASCII
Log "start pid=$PID mode=$Mode size=$Size count=$Count type=$Type rate=$Rate spread=$Spread dry=$DryRun"

try {
    # координаты
    $cx = 0; $cy = 100; $cz = 0
    if ($Center) {
        $p = $Center.Trim() -split '\s+'
        if ($p.Count -lt 3) { throw "Center must be 'x y z'" }
        $cx = [int][double]$p[0]; $cy = [int][double]$p[1]; $cz = [int][double]$p[2]
        Log "center = $cx $cy $cz"
    } elseif (-not $DryRun) {
        if (-not (Ensure-Connection)) { throw "bridge offline (game closed?)" }
        $c = Get-PosCoords
        $cx = $c[0]; $cy = $c[1]; $cz = $c[2]
        Log "pos = $cx $cy $cz"
    }

    # строительство
    if ($Mode -eq "build" -or $Mode -eq "all") {
        $cmds = New-BuildCommands $cx $cy $cz $Size
        [System.IO.File]::WriteAllLines($buildFile, $cmds, (New-Object System.Text.UTF8Encoding($false)))
        Log "build: $($cmds.Count) commands -> $buildFile"
        if (-not $DryRun) {
            if (-not (Ensure-Connection)) { throw "bridge offline" }
            [void](Send-File $buildFile $Rate)
            if (-not $NoWait) {
                $ok = Wait-Drain 300
                Log "build drain done=$ok"
            }
        }
    }

    # спавн
    if ($Mode -eq "spawn" -or $Mode -eq "all") {
        $n = New-SpawnFile $spawnFile $cx $cy $cz $Count $Spread $Type
        Log "spawn: $n commands -> $spawnFile"
        if (-not $DryRun) {
            if (-not (Ensure-Connection)) { throw "bridge offline" }
            [void](Send-File $spawnFile $Rate)
            if (-not $NoWait) {
                $ok = Wait-Drain 1800
                Log "spawn drain done=$ok"
            }
        }
    }

    if (-not $DryRun -and -not $KeepFiles) {
        Remove-Item $buildFile -ErrorAction SilentlyContinue
        Remove-Item $spawnFile -ErrorAction SilentlyContinue
    }
    Log "done"
} finally {
    if ($null -ne $client) { try { $client.Close() } catch {} }
    Remove-Item $pidPath -ErrorAction SilentlyContinue
}
