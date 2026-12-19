param(
    [int]$Port = 25599,
    [int]$Sand = 16,
    [int]$Mobs = 800,
    [int]$Radius = 24,
    [string]$Type = "zombie",
    [int]$Turbo = 100000,
    [int]$Cooldown = 1500
)

# attack.ps1 — тройная атака через мост Destroper (всё одним залпом, чтобы успеть до кика).
#   1) редстоун-машина: плита редстоуна + сетка наблюдателей в петле + поршни
#   2) песок: кубы 32x32x32 над игроком (1 fill = до 32768 падающих блоков)
#   3) мобы
#
#   .\attack.ps1 -Sand 16 -Mobs 800
#   .\attack.ps1 -Sand 32 -Mobs 2000 -Radius 32 -Type zombie

$ErrorActionPreference = "Stop"
$logPath = Join-Path $PSScriptRoot "attack.log"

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
    Log "start port=$Port sand=$Sand mobs=$Mobs radius=$Radius type=$Type turbo=$Turbo"

    Log (Send-Line "#ghost on")
    Log (Send-Line "#cooldown $Cooldown")
    Log (Send-Line "#turbo $Turbo")

    $r = Send-Line "#attack sand=$Sand mobs=$Mobs radius=$Radius type=$Type"
    Log "attack: $r"
    if ($r -match '^err') { throw "attack refused: $r" }

    # залп уходит в пределах тика-двух; ждём немного и смотрим счётчик
    Start-Sleep -Milliseconds 1200
    Log (Send-Line "#status")
    Log (Send-Line "#pos")
} finally {
    try { Send-Line "#close" | Out-Null } catch {}
    $client.Close()
}
