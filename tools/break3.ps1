param(
    [int]$Port = 25599,
    [int]$DelayMs = 300
)

$ErrorActionPreference = "Stop"

function Connect-Bridge([int]$port) {
    foreach ($fam in @([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.AddressFamily]::InterNetworkV6)) {
        $c = New-Object System.Net.Sockets.TcpClient($fam)
        try {
            if ($fam -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                $c.Connect("127.0.0.1", $port)
            } else {
                $c.Connect("::1", $port)
            }
            return $c
        } catch {
            $c.Close()
        }
    }
    return $null
}

$client = Connect-Bridge $Port
if ($null -eq $client) { Write-Host "bridge not listening on $Port"; exit 1 }
$client.NoDelay = $true
$stream = $client.GetStream()
$utf8 = New-Object System.Text.UTF8Encoding($false)
$writer = New-Object System.IO.StreamWriter($stream, $utf8)
$writer.NewLine = "`n"
$writer.AutoFlush = $true
$reader = New-Object System.IO.StreamReader($stream, $utf8)

function Send-Cmd([string]$line) {
    $writer.WriteLine($line)
    return $reader.ReadLine()
}

$cx = 6; $cz = 14
$n = 0
for ($gx = -2; $gx -le 2; $gx++) {
    for ($gz = -2; $gz -le 2; $gz++) {
        $x0 = $cx + $gx * 32
        $z0 = $cz + $gz * 32
        $x1 = $x0 + 31
        $z1 = $z0 + 31
        $r = Send-Cmd "fill $x0 81 $z0 $x1 81 $z1 air"
        $n++
        "[$n] break $x0/$z0 -> $r"
        Start-Sleep -Milliseconds $DelayMs
    }
}
"platform broken: $n cubes"
Send-Cmd "#close" | Out-Null
$client.Close()
