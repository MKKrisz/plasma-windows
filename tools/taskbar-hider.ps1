# taskbar-hider.ps1 - keep the Windows taskbar hidden while Plasma runs.
#
# The Plasma panel replaces the taskbar, but Explorer keeps its own taskbar
# (Shell_TrayWnd, plus Shell_SecondaryTrayWnd on other monitors). Even when
# set to auto-hide it slides back in when the mouse touches the screen edge
# under the Plasma panel or when an app flashes. This script hides those
# windows (ShowWindow SW_HIDE) and re-hides them whenever Explorer shows them
# again (Start menu, Explorer restart). Explorer itself keeps running.
#
# A hidden taskbar that is NOT set to auto-hide still reserves its strip of
# the screen (maximized windows stopped above it, leaving a gap over the
# Plasma panel). So while Plasma runs this script also switches the taskbar
# to auto-hide (SHAppBarMessage ABM_SETSTATE, the same setting as in Windows
# Settings) and puts the original setting back when plasmashell exits. The
# original setting is kept in %LOCALAPPDATA%\plasma-win-session\
# taskbar-autohide-original.txt until then, so -Restore can undo it after a
# crash.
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
    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    struct APPBARDATA
    {
        public int cbSize;
        public IntPtr hWnd;
        public uint uCallbackMessage;
        public uint uEdge;
        public RECT rc;
        public IntPtr lParam;
    }

    [DllImport("shell32.dll")] static extern UIntPtr SHAppBarMessage(uint msg, ref APPBARDATA data);
    const uint ABM_GETSTATE = 4, ABM_SETSTATE = 10;
    public const int ABS_AUTOHIDE = 1;

    // ABS_* flags of the primary taskbar (auto-hide applies to all of them).
    // trayhost.exe hides the auto-hide state from apps, so that maximized
    // windows reach the panel; the property asks it for the real one.
    public static int GetState()
    {
        var abd = new APPBARDATA();
        abd.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
        IntPtr host = TrayHost();
        if (host != IntPtr.Zero) SetPropW(host, "PlasmaRealAppBarState", (IntPtr)1);
        try {
            return (int)SHAppBarMessage(ABM_GETSTATE, ref abd).ToUInt32();
        } finally {
            if (host != IntPtr.Zero) RemovePropW(host, "PlasmaRealAppBarState");
        }
    }

    public static void SetState(int state)
    {
        var abd = new APPBARDATA();
        abd.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
        abd.hWnd = NextTray(IntPtr.Zero, "Shell_TrayWnd");
        if (abd.hWnd == IntPtr.Zero) return;
        abd.lParam = (IntPtr)state;
        SHAppBarMessage(ABM_SETSTATE, ref abd);
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr GetPropW(IntPtr h, string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool SetPropW(IntPtr h, string name, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr RemovePropW(IntPtr h, string name);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);

    // Next taskbar window of that class. trayhost.exe owns an invisible
    // Shell_TrayWnd too (to receive the tray icons); it marks it with a
    // window property and it must stay hidden, so skip it.
    static IntPtr NextTray(IntPtr after, string cls)
    {
        IntPtr h = after;
        do {
            h = FindWindowExW(IntPtr.Zero, h, cls, null);
        } while (h != IntPtr.Zero && GetPropW(h, "PlasmaTrayHost") != IntPtr.Zero);
        return h;
    }

    // trayhost.exe's own Shell_TrayWnd, zero when it is not running
    static IntPtr TrayHost()
    {
        IntPtr h = IntPtr.Zero;
        do {
            h = FindWindowExW(IntPtr.Zero, h, "Shell_TrayWnd", null);
        } while (h != IntPtr.Zero && GetPropW(h, "PlasmaTrayHost") == IntPtr.Zero);
        return h;
    }

    static List<IntPtr> Trays()
    {
        var list = new List<IntPtr>();
        foreach (var cls in new[] { "Shell_TrayWnd", "Shell_SecondaryTrayWnd" }) {
            IntPtr h = IntPtr.Zero;
            while ((h = NextTray(h, cls)) != IntPtr.Zero) {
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

$stateFile = Join-Path $env:LOCALAPPDATA 'plasma-win-session\taskbar-autohide-original.txt'

# Turn auto-hide on, remembering the user's own setting (only the first
# time: after a crash the file still holds the real original).
function Enable-AutoHide {
    $state = [TaskbarHider]::GetState()
    if (($state -band [TaskbarHider]::ABS_AUTOHIDE) -ne 0) { return $false }
    if (-not (Test-Path $stateFile)) {
        try { "$state" | Set-Content -Encoding ASCII $stateFile } catch { }
    }
    [TaskbarHider]::SetState($state -bor [TaskbarHider]::ABS_AUTOHIDE)
    return $true
}

# Put back the setting saved by Enable-AutoHide, if any.
function Restore-AutoHide {
    if (-not (Test-Path $stateFile)) { return }
    $saved = 0
    if ([int]::TryParse((Get-Content $stateFile -TotalCount 1), [ref]$saved)) {
        [TaskbarHider]::SetState($saved)
    }
    Remove-Item $stateFile -ErrorAction SilentlyContinue
}

if ($Restore) { Restore-AutoHide; [TaskbarHider]::ShowAll(); exit 0 }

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
if (Enable-AutoHide) { Log 'taskbar switched to auto-hide (was not), so it reserves no space' }

try {
    $tick = 0
    while ($true) {
        $n = [TaskbarHider]::HideAll()
        if ($n -gt 0) { Log "re-hid $n taskbar window(s)" }
        Start-Sleep -Milliseconds $PollMs
        # Checking for the process is the costly part: do it every ~2s.
        $tick++
        if ($tick % [Math]::Max(1, [int](2000 / $PollMs)) -eq 0) {
            if (-not (PlasmaRunning)) {
                Log 'plasmashell exited'
                break
            }
            # turned off in Windows Settings meanwhile, or Explorer restarted
            if (Enable-AutoHide) { Log 'taskbar switched back to auto-hide' }
        }
    }
} finally {
    Restore-AutoHide
    [TaskbarHider]::ShowAll()
    Log 'taskbar shown again, exiting'
    $mutex.ReleaseMutex()
}
