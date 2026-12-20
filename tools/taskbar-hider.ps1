# taskbar-hider.ps1 - keep the Windows taskbar hidden while Plasma runs.
#
# The Plasma panel replaces the taskbar, but Explorer keeps its own taskbar
# (Shell_TrayWnd, plus Shell_SecondaryTrayWnd on other monitors). Even when
# set to auto-hide it slides back in when the mouse touches the screen edge
# under the Plasma panel or when an app flashes. This script hides those
# windows (ShowWindow SW_HIDE) and re-hides them whenever Explorer shows them
# again (Start menu, Explorer restart). Explorer itself keeps running.
#
# Keep the taskbar's "Automatically hide the taskbar" setting ON: a hidden
# but not auto-hiding taskbar still reserves its strip of the screen.
#
# Stops and shows the taskbar again when plasmashell exits.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\taskbar-hider.ps1
# Bring the taskbar back by hand (e.g. after a crash):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\taskbar-hider.ps1 -Restore
# Log: %LOCALAPPDATA%\plasma-win-session\taskbar-hider.log
param(
    [switch]$Restore,
    [int]$PollMs = 250,
    [int]$StartupWaitSeconds = 120
)

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class TaskbarHider
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);

    static List<IntPtr> Trays()
    {
        var list = new List<IntPtr>();
        foreach (var cls in new[] { "Shell_TrayWnd", "Shell_SecondaryTrayWnd" }) {
            IntPtr h = IntPtr.Zero;
            while ((h = FindWindowExW(IntPtr.Zero, h, cls, null)) != IntPtr.Zero) {
                list.Add(h);
            }
        }
        return list;
    }

    // Returns how many taskbar windows were visible and got hidden.
    public static int HideAll()
    {
        int n = 0;
        foreach (var h in Trays()) {
            if (IsWindowVisible(h)) { ShowWindow(h, 0 /* SW_HIDE */); n++; }
        }
        return n;
    }

    public static void ShowAll()
    {
        foreach (var h in Trays()) { ShowWindow(h, 5 /* SW_SHOW */); }
    }
}
'@

if ($Restore) { [TaskbarHider]::ShowAll(); exit 0 }

$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\PlasmaTaskbarHider', [ref]$created)
if (-not $created) { Write-Host 'taskbar-hider is already running.'; exit 0 }

$logDir = Join-Path $env:LOCALAPPDATA 'plasma-win-session'
if (-not (Test-Path $logDir)) { $null = New-Item -ItemType Directory $logDir }
$logFile = Join-Path $logDir 'taskbar-hider.log'
function Log([string]$s) {
    $line = "$(Get-Date -Format s) $s"
    try { $line | Add-Content -Encoding UTF8 $logFile } catch { }
    Write-Host $line
}

function PlasmaRunning { [bool](Get-Process plasmashell -ErrorAction SilentlyContinue) }

# The session script starts us before plasmashell: wait for it.
$deadline = (Get-Date).AddSeconds($StartupWaitSeconds)
while (-not (PlasmaRunning)) {
    if ((Get-Date) -gt $deadline) { Log 'plasmashell did not start, exiting'; exit 0 }
    Start-Sleep -Seconds 1
}
Log 'plasmashell found, hiding the Windows taskbar'

try {
    $tick = 0
    while ($true) {
        $n = [TaskbarHider]::HideAll()
        if ($n -gt 0) { Log "re-hid $n taskbar window(s)" }
        Start-Sleep -Milliseconds $PollMs
        # Checking for the process is the costly part: do it every ~2s.
        $tick++
        if ($tick % [Math]::Max(1, [int](2000 / $PollMs)) -eq 0 -and -not (PlasmaRunning)) {
            Log 'plasmashell exited'
            break
        }
    }
} finally {
    [TaskbarHider]::ShowAll()
    Log 'taskbar shown again, exiting'
    $mutex.ReleaseMutex()
}
