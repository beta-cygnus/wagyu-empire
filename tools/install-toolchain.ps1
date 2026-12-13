# Installs the Luau toolchain into .tools/ (project-local, git-ignored). Nothing is installed system-wide.
# NOT run until the owner approves the downloads. Every archive is verified against the SHA-256 digest
# published by GitHub for that release asset (pinned below on 2026-12-13) before it is unpacked.
# Each download lands in its own new, empty directory.
#
#   powershell -ExecutionPolicy Bypass -File tools\install-toolchain.ps1
param(
	[string[]]$Only = @()
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
$toolsDir = Join-Path $root '.tools'

$tools = @(
	@{ name = 'lune';     exe = 'lune.exe';     url = 'https://github.com/lune-org/lune/releases/download/v0.11.2/lune-0.11.2-windows-x86_64.zip';       sha256 = '6d57c0becb358e5865abc60a5b8c442f4a48e3882439c6e7c39f24216b623790' },
	@{ name = 'luau-lsp'; exe = 'luau-lsp.exe'; url = 'https://github.com/JohnnyMorganz/luau-lsp/releases/download/1.70.1/luau-lsp-win64.zip';            sha256 = '64225b9738102a30de6ee09fb28e5a3827edc402ecf2a6364af570312468159f' },
	@{ name = 'rojo';     exe = 'rojo.exe';     url = 'https://github.com/rojo-rbx/rojo/releases/download/v7.7.1/rojo-7.7.1-windows-x86_64.zip';         sha256 = 'd4dfa3493a1613a43fc87312d6dac660d7c8bf38e6a99aa5dcd0d26154ba0b82' },
	@{ name = 'selene';   exe = 'selene.exe';   url = 'https://github.com/Kampfkarren/selene/releases/download/0.33.0/selene-0.33.0-windows.zip';        sha256 = '6f8f04a0958bc2a68ba7c2498db38395f31621c871d9a39a34d3d864e6b12795' },
	@{ name = 'stylua';   exe = 'stylua.exe';   url = 'https://github.com/JohnnyMorganz/StyLua/releases/download/v2.7.0/stylua-windows-x86_64.zip';      sha256 = '137708771affeb81cafae6f16fdc34c8c180a9948f7fb1782379bc46edc43c50' }
)

New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null

foreach ($t in $tools) {
	if ($Only.Count -gt 0 -and $Only -notcontains $t.name) { continue }
	$dir = Join-Path $toolsDir $t.name
	$exe = Join-Path $dir $t.exe
	if (Test-Path $exe) { Write-Output ("{0,-9} already installed" -f $t.name); continue }

	# download into its own new, empty directory; unpack into another one
	$dl = Join-Path $toolsDir ("_dl_" + $t.name)
	if (Test-Path $dl) { Remove-Item -Recurse -Force $dl }
	New-Item -ItemType Directory -Force -Path $dl | Out-Null
	$zip = Join-Path $dl 'archive.zip'
	Invoke-WebRequest -Uri $t.url -OutFile $zip -UseBasicParsing -UserAgent 'toolchain-installer'

	$actual = (Get-FileHash -Algorithm SHA256 -Path $zip).Hash.ToLowerInvariant()
	if ($actual -ne $t.sha256) {
		Remove-Item -Recurse -Force $dl
		throw ("{0}: SHA-256 mismatch. expected {1} got {2}. Nothing was unpacked." -f $t.name, $t.sha256, $actual)
	}

	if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
	New-Item -ItemType Directory -Force -Path $dir | Out-Null
	Expand-Archive -Path $zip -DestinationPath $dir -Force
	Remove-Item -Recurse -Force $dl

	if (-not (Test-Path $exe)) {
		# some archives nest the binary one level down
		$found = Get-ChildItem -Path $dir -Recurse -Filter $t.exe | Select-Object -First 1
		if ($found) { Move-Item -Path $found.FullName -Destination $exe } else { throw ("{0}: {1} not found in archive" -f $t.name, $t.exe) }
	}
	$mb = [math]::Round((Get-Item $exe).Length / 1MB, 1)
	Write-Output ("{0,-9} installed  sha256 ok  ({1} MB)" -f $t.name, $mb)
}

# Roblox API type definitions for luau-lsp (plain data, pinned to the same release tag as the binary).
if ($Only.Count -eq 0 -or $Only -contains 'roblox-types') {
	$typesDir = Join-Path $toolsDir 'roblox-types'
	$typesFile = Join-Path $typesDir 'globalTypes.d.luau'
	if (Test-Path $typesFile) {
		Write-Output ("{0,-9} already installed" -f 'types')
	} else {
		New-Item -ItemType Directory -Force -Path $typesDir | Out-Null
		Invoke-WebRequest -Uri 'https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/1.70.1/scripts/globalTypes.d.luau' -OutFile $typesFile -UseBasicParsing -UserAgent 'toolchain-installer'
		$kb = [math]::Round((Get-Item $typesFile).Length / 1KB)
		Write-Output ("{0,-9} installed  ({1} KB, definitions only)" -f 'types', $kb)
	}
}

Write-Output ""
Write-Output "Toolchain directory: .tools/"
Get-ChildItem $toolsDir -Directory | Where-Object { $_.Name -notlike '_dl_*' } | ForEach-Object { "  " + $_.Name }
