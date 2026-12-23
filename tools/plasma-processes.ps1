# plasma-processes.ps1 - find and stop the programs of a Plasma copy.
#
# Two copies of Plasma can live on one PC: the Craft build (C:\CraftRoot) and
# the installed package (C:\PlasmaWin). They share the D-Bus port and the
# settings, so only one may run at a time. Otherwise a new session would talk
# to the bus of the other copy, which starts the other copy's programs.
#
# Dot-source it for the functions, or run it before starting a session:
#   powershell -NoProfile -ExecutionPolicy Bypass -File plasma-processes.ps1 -TakeOver -CopyRoot C:\CraftRoot
# Exit code 0: nothing of another copy runs any more (its left-over background
# programs were stopped). 1: another copy's desktop is running; not touched.
# (Not called $Root: dot-sourcing would overwrite the caller's variable.)
param(
    [string]$CopyRoot,
    [switch]$TakeOver
)

# Every running program that belongs to a Plasma copy, with that copy's root.
# A copy is recognised by plasmashell.exe in its bin folder.
function Get-PlasmaProcess {
    $known = @{}
    foreach ($p in Get-Process) {
        $path = $null
        try { $path = $p.Path } catch { }
        if (-not $path) { continue }
        $dir = Split-Path -Parent $path
        if (-not $dir) { continue }
        if ((Split-Path -Leaf $dir) -eq 'kpackagehandlers') { $dir = Split-Path -Parent $dir }
        if (-not $known.ContainsKey($dir)) {
            $known[$dir] = Test-Path -LiteralPath (Join-Path $dir 'plasmashell.exe')
        }
        if ($known[$dir]) {
            [pscustomobject]@{ Name = $p.ProcessName; Id = $p.Id; Root = (Split-Path -Parent $dir); Process = $p }
        }
    }
}

# The helper scripts of a session (toast-mirror.ps1, taskbar-hider.ps1), which
# run inside powershell.exe.
function Get-PlasmaHelper([string]$Script) {
    Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and
            $_.CommandLine.IndexOf($Script, [StringComparison]::OrdinalIgnoreCase) -ge 0 }
}

function Stop-PlasmaProcess($Items) {
    foreach ($item in $Items) {
        Stop-Process -Id $item.Id -Force -ErrorAction SilentlyContinue
    }
    foreach ($item in $Items) {
        try { [void]$item.Process.WaitForExit(5000) } catch { }
    }
}

# Make room for the copy in $Own: stop the background programs of other copies.
# Returns the root of another copy whose desktop is running, if there is one;
# then nothing is stopped.
function Stop-OtherPlasma([string]$Own) {
    $others = @(Get-PlasmaProcess | Where-Object { $_.Root -ne $Own })
    $desktop = @($others | Where-Object { $_.Name -eq 'plasmashell' })
    if ($desktop.Count) { return $desktop[0].Root }
    if ($others.Count) {
        Write-Host "Stopping background programs left over from $($others[0].Root)..."
        Stop-PlasmaProcess $others
        foreach ($h in @(Get-PlasmaHelper 'toast-mirror.ps1')) {
            if ($h.CommandLine.IndexOf($PSScriptRoot, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
                Stop-Process -Id $h.ProcessId -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

if ($TakeOver) {
    if (-not $CopyRoot) { Write-Host 'plasma-processes: -CopyRoot is missing.'; exit 1 }
    $running = Stop-OtherPlasma $CopyRoot.TrimEnd('\')
    if ($running) {
        Write-Host "Plasma from $running is running. Close it first, then start this one."
        exit 1
    }
    exit 0
}
