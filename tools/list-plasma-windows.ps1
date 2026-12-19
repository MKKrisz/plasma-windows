# list-plasma-windows.ps1 - diagnostic: list plasmashell's top-level windows
# with position, size, visibility and z-order flags. Output goes to the
# console and to %LOCALAPPDATA%\plasma-win-session\plasma-windows.txt.
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class PW {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
}
"@
$procs = @(Get-Process plasmashell -ErrorAction SilentlyContinue | ForEach-Object { [uint32]$_.Id })
if (-not $procs) { "plasmashell is not running"; exit 1 }
$out = New-Object System.Collections.Generic.List[string]
$out.Add("plasmashell PIDs: $($procs -join ', ')")
Add-Type -AssemblyName System.Windows.Forms
foreach ($s in [System.Windows.Forms.Screen]::AllScreens) { $out.Add("screen $($s.DeviceName) bounds=$($s.Bounds) work=$($s.WorkingArea) primary=$($s.Primary)") }
$cb = [PW+EnumProc]{
  param($h, $l)
  $pid2 = [uint32]0
  [void][PW]::GetWindowThreadProcessId($h, [ref]$pid2)
  if ($procs -contains $pid2) {
    $t = New-Object System.Text.StringBuilder 256; [void][PW]::GetWindowText($h, $t, 256)
    $c = New-Object System.Text.StringBuilder 256; [void][PW]::GetClassName($h, $c, 256)
    $r = New-Object PW+RECT; [void][PW]::GetWindowRect($h, [ref]$r)
    $ex = [PW]::GetWindowLong($h, -20)
    $out.Add(("hwnd={0} visible={1} min={2} rect=({3},{4})-({5},{6}) size={7}x{8} topmost={9} class='{10}' title='{11}'" -f $h, [PW]::IsWindowVisible($h), [PW]::IsIconic($h), $r.L, $r.T, $r.R, $r.B, ($r.R-$r.L), ($r.B-$r.T), (($ex -band 0x8) -ne 0), $c, $t))
  }
  return $true
}
[void][PW]::EnumWindows($cb, [IntPtr]::Zero)
$dir = Join-Path $env:LOCALAPPDATA "plasma-win-session"
if (-not (Test-Path $dir)) { New-Item -ItemType Directory $dir | Out-Null }
$out | Tee-Object -FilePath (Join-Path $dir "plasma-windows.txt")
