param(
    [int]$Cx = -6,
    [int]$Cz = -1,
    [int]$From = 6,
    [int]$To = 34,
    [int]$Port = 25599
)

# probe2.ps1 - finds the loaded chunk rectangle around a chunk.
# Uses /execute if loaded + tellraw markers, then greps the chat log.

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

$cmds = New-Object System.Collections.Generic.List[string]
for ($r = $From; $r -le $To; $r++) {
    $x = ($Cx + $r) * 16 + 8; $z = $Cz * 16 + 8
    $cmds.Add("execute if loaded $x 200 $z run tellraw @s {`"text`":`"PE$r`"}")
    $cmds.Add("execute if loaded $x 200 $z run tellraw @s {`"text`":`"PW$r`"}")
    $x2 = ($Cx - $r) * 16 + 8
    $cmds.Add("execute if loaded $x2 200 $z run tellraw @s {`"text`":`"PWE$r`"}")
    $x3 = $Cx * 16 + 8; $z3 = ($Cz + $r) * 16 + 8
    $cmds.Add("execute if loaded $x3 200 $z3 run tellraw @s {`"text`":`"PS$r`"}")
    $z4 = ($Cz - $r) * 16 + 8
    $cmds.Add("execute if loaded $x3 200 $z4 run tellraw @s {`"text`":`"PN$r`"}")
}

$before = (Get-Content $logPath).Count

$client = Connect-Bridge $Port
if ($null -eq $client) { Write-Host "bridge down"; exit 1 }
$stream = $client.GetStream()
$utf8 = New-Object System.Text.UTF8Encoding($false)
$w = New-Object System.IO.StreamWriter($stream, $utf8)
$w.NewLine = "`n"; $w.AutoFlush = $true
$rd = New-Object System.IO.StreamReader($stream, $utf8)
$w.WriteLine("#rate 40"); $null = $rd.ReadLine()
$w.WriteLine("#clear");   $null = $rd.ReadLine()
foreach ($c in $cmds) { $w.WriteLine($c); $null = $rd.ReadLine() }
$w.WriteLine("#wait"); $null = $rd.ReadLine()
$w.WriteLine("#close")
$client.Close()

Start-Sleep -Milliseconds 1500

$new = Get-Content $logPath | Select-Object -Skip $before
$found = @{}
foreach ($l in $new) {
    foreach ($m in [regex]::Matches($l, '\[CHAT\] (P[A-Z]+)(\d+)')) {
        $found[$m.Groups[1].Value + $m.Groups[2].Value] = $true
    }
}

$dirs = @('PE', 'PWE', 'PS', 'PN')
foreach ($d in $dirs) {
    $max = -1
    for ($r = $From; $r -le $To; $r++) { if ($found.ContainsKey("$d$r")) { $max = $r } }
    $first = -1
    for ($r = $From; $r -le $To; $r++) { if ($found.ContainsKey("$d$r")) { $first = $r; break } }
    "$d : first=$first max=$max"
}
"markers found: " + $found.Count + " / " + ($cmds.Count)
