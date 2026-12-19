param(
    [int]$Port = 25599,
    [int]$Count = 10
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

# TCP connect latency
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$client = Connect-Bridge $Port
$sw.Stop()
if ($null -eq $client) { Write-Host "bridge not listening on $Port"; exit 1 }
$tcpMs = $sw.Elapsed.TotalMilliseconds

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

"TCP connect: {0:N2} ms" -f $tcpMs
""
"#   RTT ms   reply"
"--- -------  -----"
$times = @()
for ($i = 1; $i -le $Count; $i++) {
    $t = [System.Diagnostics.Stopwatch]::StartNew()
    $r = Send-Cmd "#status"
    $t.Stop()
    $ms = $t.Elapsed.TotalMilliseconds
    $times += $ms
    "{0,2}  {1,7:N2}  {2}" -f $i, $ms, $r
    Start-Sleep -Milliseconds 150
}

$min  = ($times | Measure-Object -Minimum).Minimum
$max  = ($times | Measure-Object -Maximum).Maximum
$avg  = ($times | Measure-Object -Average).Average
""
"min {0:N2} ms · avg {1:N2} ms · max {2:N2} ms · jitter {3:N2} ms" -f $min, $avg, $max, ($max - $min)

Send-Cmd "#close" | Out-Null
$client.Close()
