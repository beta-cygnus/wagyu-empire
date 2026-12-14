<#
  Wagyu Empire marketing pipeline: narration with the built-in Windows voices (System.Speech, offline).
  Writes one 16-bit mono WAV per line. The director calls it once per render with a jobs file and caches
  the results by text hash, so unchanged lines are never re-synthesized.

  Single line:
    powershell -NoProfile -File tts.ps1 -Text "I started with one cow." -Voice zira -Rate 1.0 -Out line.wav
  Batch (what the director uses):
    powershell -NoProfile -File tts.ps1 -Jobs jobs.json
    jobs.json = [ { "text": "...", "voice": "david|zira", "rate": 1.0, "out": "C:\\...\\a.wav" }, ... ]
  List voices:
    powershell -NoProfile -File tts.ps1 -List

  Rate is a speed multiplier (1.0 = normal); it is mapped onto the SAPI -10..10 scale (10 is about 3x).
  Output lines: "ok <path>" per job; exit code 1 on any failure.
#>
param(
  [string]$Jobs,
  [string]$Text,
  [string]$Voice = 'zira',
  [double]$Rate = 1.0,
  [string]$Out,
  [int]$SampleRate = 48000,
  [switch]$List
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Speech

$voiceNames = @{ 'david' = 'Microsoft David Desktop'; 'zira' = 'Microsoft Zira Desktop' }

function Get-SapiRate([double]$r) {
  if ($r -le 0) { $r = 1.0 }
  $v = [math]::Round(10.0 * [math]::Log($r) / [math]::Log(3.0))
  return [int][math]::Max(-10, [math]::Min(10, $v))
}

$synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
try {
  if ($List) {
    $synth.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name }
    exit 0
  }
  $format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo($SampleRate,
    [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen, [System.Speech.AudioFormat.AudioChannel]::Mono)

  $jobList = @()
  if ($Jobs) {
    $raw = [System.IO.File]::ReadAllText($Jobs, [System.Text.Encoding]::UTF8)
    # Windows PowerShell 5.1 emits a JSON array as ONE object: unroll it explicitly.
    $jobList = @(($raw | ConvertFrom-Json) | ForEach-Object { $_ })
  } elseif ($Text -and $Out) {
    $jobList = @([pscustomobject]@{ text = $Text; voice = $Voice; rate = $Rate; out = $Out })
  } else {
    Write-Error 'usage: tts.ps1 -Jobs jobs.json | -Text "..." -Out file.wav [-Voice david|zira] [-Rate 1.0] | -List'
  }

  $installed = @($synth.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name })
  foreach ($job in $jobList) {
    $key = ([string]$job.voice).ToLower()
    $name = $voiceNames[$key]
    if (-not $name) { $name = [string]$job.voice }
    if ($installed -notcontains $name) { throw "voice not installed: $name (installed: $($installed -join ', '))" }
    $synth.SelectVoice($name)
    $r = 1.0
    if ($job.rate) { $r = [double]$job.rate }
    $synth.Rate = Get-SapiRate $r
    $synth.Volume = 100
    $dir = Split-Path -Parent $job.out
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $tmp = "$($job.out).part"
    $synth.SetOutputToWaveFile($tmp, $format)
    $synth.Speak([string]$job.text)
    $synth.SetOutputToNull()
    Move-Item -LiteralPath $tmp -Destination $job.out -Force
    Write-Output "ok $($job.out)"
  }
  exit 0
} catch {
  [Console]::Error.WriteLine("tts.ps1: $($_.Exception.Message)")
  exit 1
} finally {
  $synth.Dispose()
}
