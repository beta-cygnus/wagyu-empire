# One command that produces the evidence: unit specs, syntax compile of every Luau file, type analysis, lint,
# place build. Each stage is skipped (and reported as SKIPPED, never as passed) when its tool is not installed.
# Runs at below-normal priority so it never competes with other work on this machine.
#
#   powershell -ExecutionPolicy Bypass -File tools\check.ps1 [-Filter Herd] [-Stage tests,compile,types,lint,build]
param(
	[string]$Filter = '',
	[string[]]$Stage = @('tests', 'compile', 'types', 'lint', 'build')
)

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
try { (Get-Process -Id $PID).PriorityClass = 'BelowNormal' } catch {}

$lune = Join-Path $root '.tools\lune\lune.exe'
$lsp = Join-Path $root '.tools\luau-lsp\luau-lsp.exe'
$rojo = Join-Path $root '.tools\rojo\rojo.exe'
$selene = Join-Path $root '.tools\selene\selene.exe'
$results = [ordered]@{}

function Invoke-Stage([string]$name, [scriptblock]$body) {
	$sw = [System.Diagnostics.Stopwatch]::StartNew()
	Write-Output ""
	Write-Output ("=== {0} ===" -f $name)
	$status = & $body
	$sw.Stop()
	$results[$name] = ("{0}  ({1:N1}s)" -f $status, $sw.Elapsed.TotalSeconds)
}

if ($Stage -contains 'tests') {
	Invoke-Stage 'tests' {
		if (-not (Test-Path $lune)) { Write-Host "lune not installed"; return 'SKIPPED' }
		if ($Filter) { & $lune run tests/run.luau -- $Filter | Out-Host } else { & $lune run tests/run.luau | Out-Host }
		if ($LASTEXITCODE -eq 0) { 'PASS' } else { 'FAIL' }
	}
}

if ($Stage -contains 'compile') {
	Invoke-Stage 'compile' {
		if (-not (Test-Path $lune)) { Write-Host "lune not installed"; return 'SKIPPED' }
		if (-not (Test-Path 'tools\compile-all.luau')) { Write-Host "tools/compile-all.luau missing"; return 'SKIPPED' }
		& $lune run tools/compile-all.luau | Out-Host
		if ($LASTEXITCODE -eq 0) { 'PASS' } else { 'FAIL' }
	}
}

if ($Stage -contains 'types') {
	Invoke-Stage 'types' {
		if (-not (Test-Path $lsp)) { Write-Host "luau-lsp not installed"; return 'SKIPPED' }
		$defs = Join-Path $root '.tools\roblox-types\globalTypes.d.luau'
		$sourcemap = Join-Path $root 'sourcemap.json'
		if ((Test-Path $rojo)) { & $rojo sourcemap default.project.json --output sourcemap.json | Out-Null }
		$lspArgs = @('analyze', '--no-strict-dm-types', '--ignore=tests/**', '--ignore=tools/**', '--ignore=marketing/**')
		if (Test-Path $defs) { $lspArgs += "--definitions=$defs" }
		if (Test-Path $sourcemap) { $lspArgs += "--sourcemap=$sourcemap" }
		$lspArgs += 'src'
		& $lsp @lspArgs 2>&1 | Tee-Object -FilePath (Join-Path $root 'build\types.log') | Select-Object -Last 60 | Out-Host
		if ($LASTEXITCODE -eq 0) { 'PASS' } else { 'FAIL' }
	}
}

if ($Stage -contains 'lint') {
	Invoke-Stage 'lint' {
		if (-not (Test-Path $selene)) { Write-Host "selene not installed"; return 'SKIPPED' }
		& $selene src 2>&1 | Select-Object -Last 40 | Out-Host
		if ($LASTEXITCODE -eq 0) { 'PASS' } else { 'FAIL' }
	}
}

if ($Stage -contains 'build') {
	Invoke-Stage 'build' {
		if (-not (Test-Path $rojo)) { Write-Host "rojo not installed"; return 'SKIPPED' }
		New-Item -ItemType Directory -Force -Path build | Out-Null
		& $rojo build default.project.json --output build\WagyuEmpire.rbxl | Out-Host
		if ($LASTEXITCODE -eq 0 -and (Test-Path 'build\WagyuEmpire.rbxl')) {
			"PASS  ({0:N0} bytes)" -f (Get-Item 'build\WagyuEmpire.rbxl').Length
		} else { 'FAIL' }
	}
}

Write-Output ""
Write-Output "=== SUMMARY ==="
foreach ($k in $results.Keys) { Write-Output ("{0,-8} {1}" -f $k, $results[$k]) }
if (($results.Values | Where-Object { $_ -like 'FAIL*' }).Count -gt 0) { exit 1 } else { exit 0 }
