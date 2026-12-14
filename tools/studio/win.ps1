# win.ps1 (SR): keeps the Studio windows of ONE run out of the owner's way. Started by tools/studio/run.mjs
# before it launches Studio; never touches a window of a process it was not told about.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/studio/win.ps1 -PidFile <file> -RunnerPid <n>
#        [-Mode min|bottom|show] [-MaxSeconds n]
#
# Protocol: the runner writes the Studio process id into PidFile once Studio started; the helper then watches that
# process (and, every 2 s, its child processes). It exits when the file <PidFile>.quit exists, when the runner
# process is gone, or after MaxSeconds. (Not stdin: Console.In.ReadLineAsync blocks on .NET Framework.) Output lines: "READY fg=<hwnd>", "WATCH pid=<n>", "ACT <min|bottom> hwnd=<h>
# pid=<n> class=<c>", "FOREGROUND back=<ok|failed> ...", "STEAL n=<k>", "EXIT ...".
#
# It remembers the foreground window at start. While running, every visible top-level window of a watched process:
#   min    : is minimised with SW_SHOWMINNOACTIVE (no activation), again whenever it is restored (at most 40 times
#            per window);
#   bottom : is sent to the bottom of the window order with SWP_NOACTIVATE, again whenever it becomes foreground;
#   show   : left alone.
# Whenever a watched window becomes the foreground window, the remembered window gets the foreground back
# (AttachThreadInput + SetForegroundWindow; if that fails in min mode, SW_MINIMIZE, which activates the next window).
param(
	[ValidateSet('min', 'bottom', 'show')][string]$Mode = 'min',
	[int]$MaxSeconds = 1800,
	[Parameter(Mandatory = $true)][string]$PidFile,
	[int]$RunnerPid = 0
)
$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class WeWin {
	public delegate bool EnumProc(IntPtr h, IntPtr l);
	[DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
	[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
	[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
	[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
	[DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
	[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
	[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
	[DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
	[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
	[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
	[DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
	[DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
	[DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint cmd);
	[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);

	public static uint PidOf(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return p; }
	public static uint ThreadOf(IntPtr h) { uint p; return GetWindowThreadProcessId(h, out p); }
	public static string ClassOf(IntPtr h) { var sb = new StringBuilder(128); GetClassName(h, sb, 128); return sb.ToString(); }

	// visible, unowned top-level windows of the given processes
	public static IntPtr[] Windows(uint[] pids) {
		var set = new HashSet<uint>(pids);
		var list = new List<IntPtr>();
		EnumWindows(delegate (IntPtr h, IntPtr l) {
			uint p; GetWindowThreadProcessId(h, out p);
			if (set.Contains(p) && IsWindowVisible(h) && GetWindow(h, 4) == IntPtr.Zero) list.Add(h);
			return true;
		}, IntPtr.Zero);
		return list.ToArray();
	}

	// "<class>:<v|h><i|n><o|u>,..." for every top-level window of the given processes (visible/hidden,
	// iconic/normal, owned/unowned): diagnostics only
	public static string Describe(uint[] pids) {
		var set = new HashSet<uint>(pids);
		var parts = new List<string>();
		EnumWindows(delegate (IntPtr h, IntPtr l) {
			uint p; GetWindowThreadProcessId(h, out p);
			if (set.Contains(p)) parts.Add(ClassOf(h) + ":" + (IsWindowVisible(h) ? "v" : "h") + (IsIconic(h) ? "i" : "n") + (GetWindow(h, 4) == IntPtr.Zero ? "u" : "o"));
			return true;
		}, IntPtr.Zero);
		return parts.Count + "[" + String.Join(",", parts.ToArray()) + "]";
	}

	// gives the foreground to target while the current foreground window belongs to someone else
	public static bool GiveForeground(IntPtr target) {
		if (target == IntPtr.Zero || !IsWindow(target)) return false;
		IntPtr fg = GetForegroundWindow();
		uint me = GetCurrentThreadId();
		uint fgThread = fg == IntPtr.Zero ? 0 : ThreadOf(fg);
		bool attached = fgThread != 0 && fgThread != me && AttachThreadInput(me, fgThread, true);
		try {
			BringWindowToTop(target);
			SetForegroundWindow(target);
		} finally {
			if (attached) AttachThreadInput(me, fgThread, false);
		}
		return GetForegroundWindow() == target;
	}
}
'@

function Say([string]$line) {
	[Console]::Out.WriteLine($line)
	[Console]::Out.Flush()
}

$SW_SHOWMINNOACTIVE = 7
$SW_MINIMIZE = 6
$HWND_BOTTOM = [IntPtr]1
$SWP_FLAGS = [uint32](0x0001 -bor 0x0002 -bor 0x0010) # NOSIZE | NOMOVE | NOACTIVATE

$prev = [WeWin]::GetForegroundWindow()
Say ("READY fg={0} mode={1}" -f [int64]$prev, $Mode)

$pids = New-Object 'System.Collections.Generic.HashSet[uint32]'
$acts = @{}
$steals = 0
$lastScan = [DateTime]::MinValue
$lastScanText = ""
$deadline = (Get-Date).AddSeconds($MaxSeconds)
$quit = $false

while (-not $quit -and (Get-Date) -lt $deadline) {
	if (Test-Path -LiteralPath ($PidFile + '.quit')) { break }
	if ($RunnerPid -gt 0 -and -not (Get-Process -Id $RunnerPid -ErrorAction SilentlyContinue)) { Say 'RUNNER gone'; break }
	if ($pids.Count -eq 0 -and (Test-Path -LiteralPath $PidFile)) {
		$text = (Get-Content -LiteralPath $PidFile -Raw -ErrorAction SilentlyContinue)
		if ($text -match '(\d+)') { [void]$pids.Add([uint32]$Matches[1]); Say ('WATCH pid={0}' -f $Matches[1]) }
	}
	if ($pids.Count -gt 0 -and $Mode -ne 'show') {
		# child processes of watched processes (multiplayer tests start more Studio processes)
		if (((Get-Date) - $lastScan).TotalSeconds -ge 2) {
			$lastScan = Get-Date
			$allArr = New-Object 'uint32[]' $pids.Count
			$pids.CopyTo($allArr)
			$scan = "SCAN windows={0} fgOurs={1}" -f [WeWin]::Describe($allArr), $pids.Contains([WeWin]::PidOf([WeWin]::GetForegroundWindow()))
			if ($scan -ne $lastScanText) { Say $scan; $lastScanText = $scan }
			foreach ($p in @($pids)) {
				try {
					foreach ($c in @(Get-CimInstance Win32_Process -Filter ("ParentProcessId={0}" -f $p) -ErrorAction Stop)) {
						if ($pids.Add([uint32]$c.ProcessId)) { Say ("WATCH pid={0} parent={1}" -f $c.ProcessId, $p) }
					}
				} catch {}
			}
		}
		$arr = New-Object 'uint32[]' $pids.Count
		$pids.CopyTo($arr)
		$fg = [WeWin]::GetForegroundWindow()
		$stolen = $fg -ne [IntPtr]::Zero -and $pids.Contains([WeWin]::PidOf($fg))
		if ($stolen) {
			$steals++
			$back = [WeWin]::GiveForeground($prev)
			Say ("STEAL n={0} back={1}" -f $steals, $(if ($back) { 'ok' } else { 'failed' }))
		}
		foreach ($h in [WeWin]::Windows($arr)) {
			$key = [int64]$h
			$n = 0
			if ($acts.ContainsKey($key)) { $n = $acts[$key] }
			if ($Mode -eq 'min') {
				if (-not [WeWin]::IsIconic($h) -and $n -lt 40) {
					[void][WeWin]::ShowWindow($h, $SW_SHOWMINNOACTIVE)
					$acts[$key] = $n + 1
					Say ("ACT min hwnd={0} pid={1} class={2} n={3}" -f $key, [WeWin]::PidOf($h), [WeWin]::ClassOf($h), ($n + 1))
				}
			} elseif ($Mode -eq 'bottom') {
				if (($n -eq 0 -or ($stolen -and $h -eq $fg)) -and $n -lt 40) {
					[void][WeWin]::SetWindowPos($h, $HWND_BOTTOM, 0, 0, 0, 0, $SWP_FLAGS)
					$acts[$key] = $n + 1
					Say ("ACT bottom hwnd={0} pid={1} class={2} n={3}" -f $key, [WeWin]::PidOf($h), [WeWin]::ClassOf($h), ($n + 1))
				}
			}
		}
		if ($stolen) {
			$fg2 = [WeWin]::GetForegroundWindow()
			if ($fg2 -ne [IntPtr]::Zero -and $pids.Contains([WeWin]::PidOf($fg2)) -and $Mode -eq 'min') {
				# last resort: a real minimise hands activation to the next window
				[void][WeWin]::ShowWindow($fg2, $SW_MINIMIZE)
				Say ("FOREGROUND fallback=SW_MINIMIZE hwnd={0}" -f [int64]$fg2)
			}
			$now = [WeWin]::GetForegroundWindow()
			Say ("FOREGROUND back={0}" -f $(if ($now -eq $prev) { 'ok' } elseif ($pids.Contains([WeWin]::PidOf($now))) { 'studio' } else { 'other' }))
		}
	}
	Start-Sleep -Milliseconds 120
}
Say ("EXIT steals={0} windows={1}" -f $steals, $acts.Count)
