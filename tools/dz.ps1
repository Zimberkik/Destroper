param(
    [string]$Cmd,
    [string]$File,
    [int]$Port = 25599,
    [int]$Rate = 0,
    [switch]$Status,
    [switch]$Pos,
    [switch]$Help
)

# dz.ps1 - client for the Destroper command bridge (127.0.0.1 / ::1 on port 25599)
#   .\dz.ps1 -Status
#   .\dz.ps1 -Pos
#   .\dz.ps1 -Cmd "setblock 0 100 0 stone"
#   .\dz.ps1 -File C:\path\cmds.txt -Rate 20

$ErrorActionPreference = "Stop"

if ($Help -or (-not $Cmd -and -not $File -and -not $Status -and -not $Pos)) {
    Write-Host "usage: dz.ps1 [-Status] [-Pos] [-Cmd <command>] [-File <path>] [-Rate <n>] [-Port <n>]"
    exit 0
}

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
if ($null -eq $client) {
    Write-Host "bridge is not listening on port $Port (game closed?)"
    exit 1
}
$client.NoDelay = $true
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

if ($Rate -gt 0) { Write-Host (Send-Line "#rate $Rate") }
if ($Status) { Write-Host (Send-Line "#status") }
if ($Pos) { Write-Host (Send-Line "#pos") }
if ($Cmd) { Write-Host (Send-Line $Cmd) }
if ($File) {
    Write-Host (Send-Line ("#file " + (Resolve-Path $File).Path))
    Write-Host (Send-Line "#wait")
}

Send-Line "#close" | Out-Null
$client.Close()
