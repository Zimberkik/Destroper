param(
    [ValidateSet("machine","sand","mobs")][string]$Phase = "machine",
    [int]$Port = 25599,
    [int]$Rate = 10,
    [int]$SandLayers = 8,
    [int]$Mobs = 600,
    [int]$Radius = 20,
    [string]$Type = "zombie"
)

# attack3.ps1 — гармоничная атака по фазам, без залпа.
#   .\attack3.ps1 -Phase machine -Rate 10
#   .\attack3.ps1 -Phase sand    -Rate 3 -SandLayers 8
#   .\attack3.ps1 -Phase mobs    -Rate 10 -Mobs 600

$ErrorActionPreference = "Stop"
$logPath = Join-Path $PSScriptRoot "attack3.log"
$tmpFile = Join-Path $env:TEMP ("a3_" + $Phase + ".txt")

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
if ($null -eq $client) { Log "мост не слушает $Port"; exit 1 }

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

function Get-Pos {
    $r = Send-Line "#pos"
    if ($r -match 'pos\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)') {
        return @([int][double]$Matches[1], [int][double]$Matches[2], [int][double]$Matches[3])
    }
    throw "cannot parse pos: $r"
}

function Wait-Drain([int]$timeoutSec = 600) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $timeoutSec) {
        $s = Send-Line "#status"
        if ($s -match 'в очереди\s+(\d+)') {
            if ([int]$Matches[1] -le 0) { return $s }
        }
        Start-Sleep -Seconds 2
    }
    return "timeout"
}

try {
    Log "phase=$Phase rate=$Rate"
    $p = Get-Pos
    $cx = $p[0]; $cy = $p[1]; $cz = $p[2]
    Log "center = $cx $cy $cz"

    $cmds = New-Object System.Collections.Generic.List[string]

    switch ($Phase) {
        "machine" {
            # площадка под машиной, чтобы блоки не висели в воздухе
            $y0 = $cy + 3
            $cmds.Add("fill $($cx-9) $($y0-1) $($cz-9) $($cx+9) $($y0-1) $($cz+9) stone")
            # сетка наблюдателей парами друг на друга -> бесконечная петля
            for ($x = $cx - 8; $x -le $cx + 7; $x += 2) {
                for ($z = $cz - 8; $z -le $cz + 8; $z += 2) {
                    $cmds.Add("setblock $x $y0 $z observer[facing=east]")
                    $cmds.Add("setblock $($x+1) $y0 $z observer[facing=west]")
                }
            }
            # поршни, двигающие блоки -> ещё поток обновлений
            for ($i = 0; $i -lt 16; $i++) {
                $cmds.Add("setblock $($cx-8+$i) $y0 $($cz-5) piston[facing=up]")
                $cmds.Add("setblock $($cx-8+$i) $($y0+1) $($cz-5) stone")
            }
        }
        "sand" {
            # срезы 16x16x2 = 512 блоков за команду, от cy+20 вверх
            $y = $cy + 20
            for ($i = 0; $i -lt $SandLayers; $i++) {
                $cmds.Add("fill $($cx-8) $y $($cz-8) $($cx+7) $($y+1) $($cz+7) sand")
                $y += 2
            }
        }
        "mobs" {
            $rng = New-Object System.Random
            for ($i = 0; $i -lt $Mobs; $i++) {
                $x = $cx + $rng.Next(-$Radius, $Radius + 1)
                $z = $cz + $rng.Next(-$Radius, $Radius + 1)
                $y = $cy + 2 + $rng.Next(0, 8)
                $cmds.Add("summon $Type $x $y $z {NoAI:1b}")
            }
        }
    }

    [System.IO.File]::WriteAllLines($tmpFile, $cmds, (New-Object System.Text.UTF8Encoding($false)))
    Log "команд: $($cmds.Count) -> $tmpFile"

    Log (Send-Line "#ghost on")
    Log (Send-Line "#rate $Rate")
    Log (Send-Line ("#file " + $tmpFile))
    Log (Send-Line "#wait")
    Log ("status: " + (Wait-Drain 600))
    Log (Send-Line "#pos")
} finally {
    try { Send-Line "#close" | Out-Null } catch {}
    $client.Close()
}
