$ErrorActionPreference = "Stop"

$root = "C:\ERA 3.6\Destroper"
$ver  = "2.0.0"
$game = "C:\Users\NAVI\AppData\Roaming\.tlauncher\legacy\Minecraft\game"
$javac  = "$root\tools\jdk25\bin\javac.exe"
$jarTool = "$root\tools\jdk25\bin\jar.exe"

# --- classpath: MC 26.3 + Forge 26.3 ---
$jars = New-Object System.Collections.Generic.List[string]
$jars.Add("$game\versions\26.3\26.3.jar")
$jars.Add("$game\libraries\net\minecraftforge\forge\26.3-66.1.12\forge-26.3-66.1.12-universal.jar")
$skip = '1\.16\.5|1\.8\.9|b1\.7\.3|sponge-mixin\\0\.17\.2|mixin\\0\.8\.4|eventbus\\4\.0\.0|unsafe\\0\.2\.0|accesstransformers\\3\.0\.1|forgespi\\3\.2\.0|modlauncher\\8|bootstrap\\2\.1\.7|fmlloader\\1\.16|fmlcore\\1\.16|javafmllanguage\\1\.16|fabric'
Get-ChildItem "$game\libraries" -Recurse -Filter "*.jar" | Where-Object { $_.FullName -notmatch $skip -and $_.Name -notmatch 'natives' } | ForEach-Object { $jars.Add($_.FullName) }
foreach ($extra in @(
    "$game\libraries\net\minecraftforge\eventbus\7.0.6\eventbus-7.0.6.jar",
    "$game\libraries\net\minecraftforge\fmlloader\26.3-66.1.12\fmlloader-26.3-66.1.12.jar",
    "$game\libraries\net\minecraftforge\fmlcore\26.3-66.1.12\fmlcore-26.3-66.1.12.jar"
)) { if (Test-Path $extra) { $jars.Add($extra) } }
$mixinJars = Get-ChildItem "$game\libraries\org\spongepowered\mixin" -Recurse -Filter "mixin-*.jar" -ErrorAction SilentlyContinue | Sort-Object Name -Descending
if ($mixinJars) { $jars.Add($mixinJars[0].FullName) }

$cp = ($jars | Select-Object -Unique) -join ";"

$out = "$root\build\classes"
$res = "$root\build\res"
if (Test-Path "$root\build") { Remove-Item "$root\build" -Recurse -Force }
New-Item -ItemType Directory -Force $out | Out-Null
New-Item -ItemType Directory -Force $res | Out-Null

$sources = Get-ChildItem "$root\src" -Recurse -Filter "*.java" | ForEach-Object { $_.FullName }
$argsFile = "$root\build\javac.args"
$cpF = $cp -replace '\\', '/'
$lines = @("-cp", "`"$cpF`"", "-d", "`"$($out -replace '\\','/')`"", "--release", "25", "-encoding", "UTF-8", "-Xlint:none")
foreach ($s in $sources) { $lines += "`"$($s -replace '\\','/')`"" }
Set-Content -Path $argsFile -Value $lines -Encoding ASCII

& $javac "@$argsFile"
if ($LASTEXITCODE -ne 0) { throw "javac failed" }

Copy-Item "$root\src\resources\*" $res -Recurse -Force
Copy-Item "$out\*" $res -Recurse -Force

$manifest = @(
    "Manifest-Version: 1.0",
    "MixinConfigs: destroper.mixins.json"
)
Set-Content -Path "$res\META-INF\MANIFEST.MF" -Value $manifest -Encoding ASCII

$outJar = "$root\build\destroper-$ver.jar"
& $jarTool --create --file $outJar --manifest "$res\META-INF\MANIFEST.MF" -C $res .
if ($LASTEXITCODE -ne 0) { throw "jar failed" }

# --- deploy to mods ---
Get-ChildItem "$game\mods" -Filter "destroper-*.jar" -ErrorAction SilentlyContinue | Remove-Item -Force
Copy-Item $outJar "$game\mods\destroper-$ver.jar" -Force

"SIZE: " + (Get-Item $outJar).Length
"JAR : " + $outJar
"MODS: " + "$game\mods\destroper-$ver.jar"
