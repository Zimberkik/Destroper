param(
    [int]$Cx = -6,
    [int]$Cz = -1,
    [int]$From = 8,
    [int]$To = 26,
    [int]$Port = 25599
)

# probe.ps1 - finds how far chunks are actually loaded around a chunk coords.
# Sends setblock probes along +X/-X/+Z/-Z and parses the chat log.

$ErrorActionPreference = "Stop"
$logPath = "C:\Users\NAVI\AppData\Roaming\.tlauncher\legacy\Minecraft\game\logs\latest.log"

function Connect-Bridge([int]$port) {
    foreach ($fam in @([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.AddressFamily]::InterNetworkV6)) {
        $c = New-Object System.Net.Sockets.TcpClient($fam)
        try {
            if ($fam -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { $c.Connect("127.0.0.1", $port) }
            else { $c.Connect("::1", $port) }
            return $c
        } catch { $c.Close() }
    }
    return $null
}

$lines = New-Object System.Collections.Generic.List[string]
$meta = New-Object System.Collections.Generic.List[string]
for ($r = $From; $r -le $To; $r++) {
    $x = ($Cx + $r) * 16 + 8; $z = $Cz * 16 + 8
    $lines.Add("setblock $x 200 $z stone"); $meta.Add("+X r=$r")
}
for ($r = $From; $r -le $To; $r++) {
    $x = ($Cx - $r) * 16 + 8; $z = $Cz * 16 + 8
    $lines.Add("setblock $x 200 $z stone"); $meta.Add("-X r=$r")
}
for ($r = $From; $r -le $To; $r++) {
    $x = $Cx * 16 + 8; $z = ($Cz + $r) * 16 + 8
    $lines.Add("setblock $x 200 $z stone"); $meta.Add("+Z r=$r")
}
for ($r = $From; $r -le $To; $r++) {
    $x = $Cx * 16 + 8; $z = ($Cz - $r) * 16 + 8
    $lines.Add("setblock $x 200 $z stone"); $meta.Add("-Z r=$r")
}

$before = (Get-Content $logPath).Count

$client = Connect-Bridge $Port
if ($null -eq $client) { Write-Host "bridge down"; exit 1 }
$stream = $client.GetStream()
$utf8 = New-Object System.Text.UTF8Encoding($false)
$w = New-Object System.IO.StreamWriter($stream, $utf8)
$w.NewLine = "`n"; $w.AutoFlush = $true
$rd = New-Object System.IO.StreamReader($stream, $utf8)
$w.WriteLine("#rate 20"); $null = $rd.ReadLine()
$w.WriteLine("#clear");   $null = $rd.ReadLine()
foreach ($l in $lines) { $w.WriteLine($l); $null = $rd.ReadLine() }
$w.WriteLine("#wait"); $null = $rd.ReadLine()
$w.WriteLine("#close")
$client.Close()

Start-Sleep -Milliseconds 1200

$new = Get-Content $logPath | Select-Object -Skip $before
$answers = @()
foreach ($l in $new) {
    if ($l -match 'Changed the block at (-?\d+), (-?\d+), (-?\d+)') { $answers += "OK" }
    elseif ($l -match 'That position is not loaded') { $answers += "NO" }
}

"probes: " + $lines.Count + "  answers: " + $answers.Count
$i = 0
$out = @()
foreach ($a in $answers) {
    if ($i -lt $meta.Count) { $out += ($meta[$i] + "=" + $a) }
    $i++
}
$out -join "  "
