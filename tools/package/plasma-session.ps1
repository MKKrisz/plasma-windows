# plasma-session.ps1 - run or stop the installed Plasma (C:\PlasmaWin).
#
#   plasma-session.ps1                start Plasma and stay until it exits
#   plasma-session.ps1 -Action Stop   close it and all of its programs
#
# Started through bin\plasma-start.exe, by the sign-in task (autostart.ps1) and
# by "Start Plasma" in the Start menu. Explorer stays the Windows shell; Plasma runs beside it. When
# plasmashell exits, everything started here is stopped again and the Windows
# taskbar comes back (taskbar-hider.ps1).
#
# The Craft build uses tools\start-plasma-session.cmd instead. The steps are
# the same and shared through plasma-common.cmd; this one opens no console
# windows and cleans up after itself.
#
# Log: %LOCALAPPDATA%\plasma-win-session\session.log
param(
    [ValidateSet('Start', 'Stop')]
    [string]$Action = 'Start'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Bin = Join-Path $Root 'bin'
$Common = Join-Path $PSScriptRoot 'plasma-common.cmd'
$BusPort = 12443
. (Join-Path $PSScriptRoot 'plasma-processes.ps1')

$logDir = Join-Path $env:LOCALAPPDATA 'plasma-win-session'
[void](New-Item -ItemType Directory -Force -Path $logDir)
$logFile = Join-Path $logDir 'session.log'

function Log([string]$Text) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff') $Text"
    try { $line | Add-Content -Encoding UTF8 -LiteralPath $logFile } catch { }
    Write-Host $line
}

# This script normally has no window, so problems need a message box.
function Show-Problem([string]$Text) {
    Log $Text
    [void](New-Object -ComObject WScript.Shell).Popup($Text, 0, 'Plasma', 48)
}

# Start a program without a console window. (Start-Process -WindowStyle Hidden
# would also hide the first real window of the program.)
function Start-Quiet([string]$File, [string]$Arguments = '') {
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $File
    $info.Arguments = $Arguments
    $info.WorkingDirectory = $env:USERPROFILE
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    [System.Diagnostics.Process]::Start($info)
}

function Start-HelperScript([string]$Name, [string]$Arguments = '') {
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    [void](Start-Quiet $powershell ("-NoProfile -ExecutionPolicy Bypass -File `"{0}`" {1}" -f (Join-Path $PSScriptRoot $Name), $Arguments))
}

function Test-BusPort {
    $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    [bool]($listeners | Where-Object { $_.Port -eq $BusPort })
}

function Get-OwnProcess { Get-PlasmaProcess | Where-Object { $_.Root -eq $Root } }
function Get-OwnShell { Get-OwnProcess | Where-Object { $_.Name -eq 'plasmashell' } | Select-Object -First 1 }

function Stop-OwnToastMirror {
    foreach ($h in @(Get-PlasmaHelper (Join-Path $PSScriptRoot 'toast-mirror.ps1'))) {
        Stop-Process -Id $h.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

# Run a part of plasma-common.cmd. CRAFT_ROOT is only set meanwhile: every
# program started from the desktop would inherit it, and the build scripts
# would then build into this copy.
function Invoke-Common([string]$Label) {
    $env:CRAFT_ROOT = $Root
    try { & $env:ComSpec /d /c "call $Common $Label" } finally { Remove-Item env:CRAFT_ROOT }
}

# The variables :pc_setup_env sets, so they are defined in one place only.
# PATH is set here instead: its accented folders might not survive cmd's
# output.
function Set-SessionEnvironment {
    foreach ($line in @(Invoke-Common ':pc_setup_env && set')) {
        $name, $value = $line -split '=', 2
        if ($name -match '^(QT_|QML_|DBUS_|XDG_|KDE_)' -and $value) {
            Set-Item -LiteralPath "env:$name" -Value $value
        }
    }
    if (-not $env:DBUS_SESSION_BUS_ADDRESS) { throw 'plasma-common.cmd did not set up the environment.' }
    # Set by a Craft shell, for the development build.
    Remove-Item env:QML2_IMPORT_PATH -ErrorAction SilentlyContinue
    $env:PATH = "$Bin;$env:PATH"
}

# ---------------------------------------------------------------------------
if ($Action -eq 'Stop') {
    if (Get-OwnShell) {
        Log 'stopping Plasma'
        # Ask plasmashell to quit, so that it saves its settings.
        Set-SessionEnvironment
        $quit = Start-Quiet (Join-Path $Bin 'kquitapp6.exe') 'plasmashell'
        [void]$quit.WaitForExit(5000)
        for ($i = 0; $i -lt 20 -and (Get-OwnShell); $i++) { Start-Sleep -Milliseconds 500 }
        if (Get-OwnShell) { Log 'plasmashell did not quit by itself' }
    }
    Stop-PlasmaProcess @(Get-OwnProcess)
    Stop-OwnToastMirror
    # The session script and the taskbar helper notice this and finish.
    for ($i = 0; $i -lt 20 -and @(Get-PlasmaHelper $PSScriptRoot | Where-Object {
                $_.CommandLine -match 'taskbar-hider\.ps1' -or $_.CommandLine -match 'plasma-session\.ps1(?!.*Stop)' }).Count; $i++) {
        Start-Sleep -Milliseconds 500
    }
    # Only does something if the taskbar helper was killed or crashed.
    & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'taskbar-hider.ps1') -Restore
    Log 'stopped'
    exit 0
}

# ---------------------------------------------------------------------------
$mutex = New-Object System.Threading.Mutex($false, 'Local\PlasmaWinSession')
$mine = $false
try { $mine = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $mine = $true }
if (-not $mine) { Write-Host 'Plasma is already running or starting.'; exit 0 }

try {
    if ((Test-Path -LiteralPath $logFile) -and (Get-Item -LiteralPath $logFile).Length -gt 1MB) {
        Move-Item -Force -LiteralPath $logFile "$logFile.old"
    }
    # Explorer's age shows how long Windows took to get to us after the login.
    $explorer = Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq (Get-Process -Id $PID).SessionId } |
        Sort-Object StartTime | Select-Object -First 1
    $age = if ($explorer) { [int]((Get-Date) - $explorer.StartTime).TotalSeconds } else { '?' }
    Log "starting Plasma from $Root, $age s after Explorer"

    if (Stop-OtherPlasma $Root) {
        Show-Problem 'Another copy of Plasma (the development build) is running. Close it first, then start Plasma again.'
        exit 1
    }
    # Left over from a session that did not end properly.
    Stop-PlasmaProcess @(Get-OwnProcess)
    Stop-OwnToastMirror

    Set-SessionEnvironment

    # plasmashell appends to this log forever.
    $shellLog = Join-Path $env:TEMP 'plasmashell-debug.log'
    if ((Test-Path -LiteralPath $shellLog) -and (Get-Item -LiteralPath $shellLog).Length -gt 5MB) {
        Move-Item -Force -LiteralPath $shellLog "$shellLog.old" -ErrorAction SilentlyContinue
    }

    if (Test-BusPort) {
        Show-Problem "Plasma cannot start: another program uses port $BusPort on this PC."
        exit 1
    }
    # The slow steps overlap: Windows is busy enough right after the login.
    # In a process of its own: its settings and errors must not end this script.
    $scan = Start-Quiet $env:ComSpec "/d /c `"powershell -NoProfile -ExecutionPolicy Bypass -File $PSScriptRoot\build-startmenu-desktops.ps1 > `"$logDir\startmenu-desktops.log`" 2>&1`""
    [void](Start-Quiet (Join-Path $Bin 'dbus-daemon.exe') "--config-file=$PSScriptRoot\session-plasma.conf --nofork")
    Invoke-Common ':pc_mirror_data'
    Invoke-Common ':pc_write_menu'
    for ($i = 0; $i -lt 50 -and -not (Test-BusPort); $i++) { Start-Sleep -Milliseconds 200 }
    if (-not (Test-BusPort)) {
        Show-Problem 'Plasma cannot start: its message bus (dbus-daemon.exe) did not come up. Security software may have blocked it.'
        exit 1
    }

    Log 'data and message bus ready'
    [void]$scan.WaitForExit(60000)
    # Before the services: they keep the program list open.
    Invoke-Common ':pc_rebuild_ksycoca'
    Log 'program list ready'

    # Same programs and order as :pc_start_services.
    foreach ($name in 'kactivitymanagerd', 'kglobalacceld', 'kded6', 'trayhost') {
        [void](Start-Quiet (Join-Path $Bin "$name.exe"))
    }
    Start-HelperScript 'taskbar-hider.ps1'
    # plasmashell expects these on the bus. Normally well under a second.
    foreach ($name in 'org.kde.ActivityManager', 'org.kde.kglobalaccel', 'org.kde.kded6') {
        $wait = Start-Quiet (Join-Path $Bin 'gdbus.exe') "wait --session --timeout 3 $name"
        if (-not $wait.WaitForExit(4000) -or $wait.ExitCode) { Log "$name is not on the bus yet" }
    }
    Log 'services ready'

    $env:QT_LOGGING_RULES = 'kf.*.debug=false;qt.*.debug=false'
    if ($env:PLASMA_LOG_RULES) { $env:QT_LOGGING_RULES += ";$env:PLASMA_LOG_RULES" }
    $shell = Start-Quiet (Join-Path $Bin 'plasmashell.exe')
    Log 'plasmashell started'
    Start-HelperScript 'toast-mirror.ps1' "-CraftRoot $Root"
    $exits = @()
    while ($shell) {
        $shell.WaitForExit()
        Log "plasmashell exited with code $($shell.ExitCode)"
        # plasmashell starts itself again after a crash. Stay with the new
        # one, but do not let it crash over and over.
        $exits = @($exits | Where-Object { $_ -gt (Get-Date).AddMinutes(-1) }) + (Get-Date)
        Start-Sleep -Seconds 3
        $next = Get-OwnShell
        $shell = if ($next) { $next.Process } else { $null }
        if ($shell) { try { [void]$shell.Handle } catch { } }  # keeps its exit code readable
        if ($shell -and $exits.Count -ge 4) {
            Stop-PlasmaProcess @(Get-OwnProcess | Where-Object { $_.Name -eq 'plasmashell' })
            Show-Problem "Plasma keeps crashing, so it was closed. Details: $shellLog"
            $shell = $null
        }
    }
} catch {
    Show-Problem "Plasma could not start: $($_.Exception.Message)"
    exit 1
} finally {
    # The settings window may still be open; leave it to the user.
    Stop-PlasmaProcess @(Get-OwnProcess | Where-Object { $_.Name -notin 'systemsettings', 'kcmshell6' })
    Stop-OwnToastMirror
    Log 'session ended'
    $mutex.ReleaseMutex()
}
