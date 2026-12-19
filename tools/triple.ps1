param(
    [int]$Port = 25599,
    [int]$Sand = 16,
    [int]$Mobs = 800,
    [int]$Radius = 24,
    [string]$Type = "zombie",
    [int]$Rate = 5000
)

# triple.ps1 — тройная атака через мост Destroper БЕЗ перезапуска игры:
# генерирует один файл-залп (редстоун-машина + кубы песка + мобы) и заливает его
# с rate >= числа команд, чтобы всё ушло за один тик — до кика.
#
#   .\triple.ps1 -Sand 16 -Mobs 800

$ErrorActionPreference = "Stop"
$logPath = Join-Path $PSScriptRoot "triple.log"
$tmpFile = Join-Path $env:TEMP "triple_attack.txt"

function Log([string]$s) {
    $line = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $s
    Add-Content -Path $logPath -Value $line -Encoding UTF8
    Write-Host $line
}

function Connect-Bridge([int]$port) {
    foreach ($fam in @([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.AddressFamily]::InterNetworkV6)) {
        $c = New-Object System.Net.Sockets.TcpClient($fam)
        try {
            if ($fam -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { $c.Connect("127.0.0.1", $port) }
            else { $c.Connect("::1", $port) }
            $c.NoDelay = $true
            return $c
        } catch { $c.Close() }
    }
    return $null
}

$client = Connect-Bridge $Port
if ($null -eq $client) {
    Log "мост не слушает порт $Port (игра закрыта?)"
    exit 1
}

$stream = $client.GetStream()
$utf8 = New-Object System.Text.UTF8Encoding($false)
$writer = New-Object System.IO.StreamWriter($stream, $utf8)
$writer.NewLine = "`n"
$writer.AutoFlush = $true
$reader = New-Object System.IO.StreamReader($stream, $utf8)

function Send-Line([string]$line) {
    $writer.WriteLine($line)
    return $reader.ReadLine()
}

try {
    Log "start port=$Port sand=$Sand mobs=$Mobs radius=$Radius type=$Type rate=$Rate"

    $posLine = Send-Line "#pos"
    if ($posLine -notmatch 'pos\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)') {
        Log "нет позиции: $posLine"
        throw "player not in world"
    }
    $cx = [int][double]$Matches[1]
    $cy = [int][double]$Matches[2]
    $cz = [int][double]$Matches[3]
    Log "center = $cx $cy $cz"

    $cmds = New-Object System.Collections.Generic.List[string]

    # ---- 1) редстоун-машина: плита + сетка наблюдателей в петле + поршни
    $y0 = $cy + 3
    $cmds.Add("fill $($cx-8) $y0 $($cz-8) $($cx+8) $y0 $($cz+8) redstone_block")
    for ($x = $cx - 8; $x -le $cx + 7; $x += 2) {
        for ($z = $cz - 8; $z -le $cz + 8; $z += 2) {
            $cmds.Add("setblock $x $($y0+1) $z observer[facing=east]")
            $cmds.Add("setblock $($x+1) $($y0+1) $z observer[facing=west]")
        }
    }
    for ($i = 0; $i -lt 16; $i++) {
        $cmds.Add("setblock $($cx-8+$i) $($y0+1) $($cz-4) piston[facing=up]")
        $cmds.Add("setblock $($cx-8+$i) $($y0+2) $($cz-4) stone")
    }

    # ---- 2) песок: кубы 32x32x32 над игроком, каждый блок падает в пустоту
    for ($i = 0; $i -lt $Sand; $i++) {
        $by = $cy + 20 + $i * 32
        $cmds.Add("fill $($cx-16) $by $($cz-16) $($cx+15) $($by+31) $($cz+15) sand")
    }

    # ---- 3) мобы
    $rng = New-Object System.Random
    for ($i = 0; $i -lt $Mobs; $i++) {
        $x = $cx + $rng.Next(-$Radius, $Radius + 1)
        $z = $cz + $rng.Next(-$Radius, $Radius + 1)
        $y = $cy + 2 + $rng.Next(0, 10)
        $cmds.Add("summon $Type $x $y $z")
    }

    [System.IO.File]::WriteAllLines($tmpFile, $cmds, (New-Object System.Text.UTF8Encoding($false)))
    Log "залп: $($cmds.Count) команд -> $tmpFile"

    Log (Send-Line "#ghost on")
    Log (Send-Line "#rate $Rate")
    Log (Send-Line ("#file " + $tmpFile))
    Log (Send-Line "#wait")
    Log (Send-Line "#status")
} finally {
    try { Send-Line "#close" | Out-Null } catch {}
    $client.Close()
}
