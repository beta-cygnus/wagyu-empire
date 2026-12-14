# Orchestrator probe: runs tools/studio/probes/datastore-probe.luau N times in real Studio (scripted play test,
# no mouse or keyboard) against the owner's PRIVATE place, whose ids are read from tools/studio/published.local.json.
# The caller must hold build/run/studio.lock. Stops only the Studio process it started. Prints masked log lines.
param([int]$Runs = 2, [string]$Place = "build\publish\WagyuEmpire.rbxlx", [int]$TimeoutS = 170)

$root = (Get-Location).Path
$enc = New-Object System.Text.UTF8Encoding($false)
$ids = Get-Content (Join-Path $root "tools\studio\published.local.json") -Raw | ConvertFrom-Json
$dir = Join-Path $root "build\run\dsprobe"
New-Item -ItemType Directory -Force $dir | Out-Null
Copy-Item (Join-Path $root $Place) (Join-Path $dir "place.rbxlx") -Force
$src = [IO.File]::ReadAllText((Join-Path $root "tools\studio\probes\datastore-probe.luau"))
$src = $src.Replace("__PLACE_ID__", [string]$ids.placeId).Replace("__UNIVERSE_ID__", [string]$ids.universeId)
if ($src.Length -gt 0 -and [int]$src[0] -eq 0xFEFF) { $src = $src.Substring(1) }
$driver = Join-Path $dir "driver.luau"
[IO.File]::WriteAllText($driver, $src, $enc)
$studio = Join-Path $env:LOCALAPPDATA "Roblox\Versions\version-1c723b482cbb4ba4\RobloxStudioBeta.exe"
$logDir = Join-Path $env:LOCALAPPDATA "Roblox\logs"

for ($n = 1; $n -le $Runs; $n++) {
    $lockText = ""
    try { $lockText = Get-Content (Join-Path $root "build\run\studio.lock") -Raw } catch {}
    if ($lockText -notlike "*OWNER-*") { "the Studio lock is not held by the orchestrator: not starting run $n"; break }
    $out = Join-Path $dir ("out" + $n + ".log")
    $t0 = Get-Date
    $p = Start-Process -FilePath $studio -ArgumentList @("-task", "RunScript", "-localPlaceFile", (Join-Path $dir "place.rbxlx"), "-runScriptFile", $driver, "-outputFile", $out, "-quitAfterExecution") -PassThru
    $exited = $p.WaitForExit($TimeoutS * 1000)
    if (-not $exited) { Stop-Process -Id $p.Id -Force; Start-Sleep -Seconds 2 }
    $how = "exited by itself"
    if (-not $exited) { $how = "STOPPED by the watchdog at $TimeoutS s" }
    "=== run ${n}: pid=$($p.Id) $how after $([math]::Round(((Get-Date) - $t0).TotalSeconds)) s"
    $log = $null
    foreach ($c in (Get-ChildItem $logDir -Filter "*_Studio_*_last.log" | Where-Object { $_.CreationTime -ge $t0.AddSeconds(-2) })) {
        $head = (Get-Content $c.FullName -TotalCount 12) -join "`n"
        if ($head -like "*build\run\dsprobe\place.rbxlx*") { $log = $c }
    }
    if (-not $log) { "  no log found for this run"; continue }
    $keep = "DATAPROBE|PROBE |\[DataService\]|\[LeaderboardService\]|\[Main\]|\[GameService\]|FLog::Error\]|FLog::Warning\]"
    Get-Content $log.FullName | Where-Object { $_ -match $keep } | Where-Object { $_ -notmatch "HttpTrace|PluginLoading|PluginFileRead|VersionHistory" } | Select-Object -First 45 | ForEach-Object {
        $s = $_ -replace "^[^\[]*", ""
        $s = $s.Replace([string]$ids.placeId, "<place>").Replace([string]$ids.universeId, "<universe>")
        $s = [regex]::Replace($s, "[0-9]{7,}", "<id>")
        $s = [regex]::Replace($s, "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F-]{20,}", "<guid>")
        if ($s.Length -gt 340) { $s = $s.Substring(0, 340) + " ..." }
        "  " + $s
    }
}
