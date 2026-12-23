# install.ps1 - install or update Plasma in C:\PlasmaWin for the current user.
#
# Run it through Install.cmd. It needs no admin rights and does not change the
# Windows shell. What it does:
#   - copies payload\ to C:\PlasmaWin (writable only by this user and admins)
#   - adds "Start Plasma" and "Stop Plasma" to the Start menu
#   - starts Plasma at sign-in, see autostart.ps1 (not with -NoAutostart)
#   - lists Plasma under Windows Settings > Apps, where it can be uninstalled
# An update replaces the files as a whole and keeps settings and the choice of
# starting at sign-in. If something fails, the old version stays in place.
param([switch]$NoAutostart)

$ErrorActionPreference = 'Stop'
# Fixed: this path is written into the programs, see make-package.py.
$Root = 'C:\PlasmaWin'
$payload = Join-Path $PSScriptRoot 'payload'
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PlasmaWin'
$swapped = $false
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

function Read-Yes([string]$Question) { (Read-Host "$Question [Y/n]") -notmatch '^\s*n' }

function Invoke-Session([string]$Dir, [string]$Action) {
    & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Dir 'tools\plasma-session.ps1') -Action $Action
}

# Throws unless the folder holds exactly the files the package was made with.
function Test-Files([string]$Dir) {
    $sum = Get-ChildItem -LiteralPath $Dir -Recurse -File -Force |
        Where-Object { $_.FullName -ne (Join-Path $Dir 'package.json') } | Measure-Object -Property Length -Sum
    if ($sum.Count -ne $package.files -or $sum.Sum -ne $package.bytes) {
        throw "$Dir is not complete: $($sum.Count) of $($package.files) files, $($sum.Sum) of $($package.bytes) bytes. Security software may have removed some."
    }
}

try {
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($admin) { throw 'Run Install.cmd normally, not as administrator. Plasma is installed for one user.' }
    if (-not (Test-Path -LiteralPath (Join-Path $payload 'package.json'))) {
        throw 'The payload folder is missing. Extract the whole zip first.'
    }
    $package = Get-Content -Raw -LiteralPath (Join-Path $payload 'package.json') | ConvertFrom-Json

    $update = Test-Path -LiteralPath $Root
    if ($update) {
        if (-not (Test-Path -LiteralPath "$Root\package.json")) {
            throw "$Root exists but is not an installed Plasma. Move it away first."
        }
        $old = (Get-Content -Raw -LiteralPath "$Root\package.json" | ConvertFrom-Json).version
        Write-Host "Updating Plasma in $Root from $old to $($package.version)."
    } else {
        Write-Host "Installing Plasma $($package.version) in $Root."
    }

    # 1. Copy beside the old version, which can go on running meanwhile.
    foreach ($left in "$Root.new", "$Root.old") {
        if (Test-Path -LiteralPath $left) { Remove-Item -Recurse -Force -LiteralPath $left }
    }
    Write-Host 'Checking the package...'
    Test-Files $payload
    [void](New-Item -ItemType Directory -Path "$Root.new")
    # Folders directly under C:\ are writable for every user of the PC. These
    # programs run at login, so let only this user and administrators in.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    & "$env:SystemRoot\System32\icacls.exe" "$Root.new" /inheritance:r /grant:r "*${sid}:(OI)(CI)F" '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /Q | Out-Null
    if ($LASTEXITCODE) { throw "Could not set the permissions of $Root.new." }
    Write-Host 'Copying files (about a minute)...'
    & "$env:SystemRoot\System32\robocopy.exe" $payload "$Root.new" /E /COPY:DT /DCOPY:T /MT:16 /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copying failed (robocopy code $LASTEXITCODE). Is there enough free space?" }
    Test-Files "$Root.new"

    # 2. Swap.
    $wasRunning = $false
    if ($update) {
        . "$Root\tools\plasma-processes.ps1"
        $wasRunning = @(Get-PlasmaProcess | Where-Object { $_.Root -eq $Root -and $_.Name -eq 'plasmashell' }).Count -gt 0
        if ($wasRunning -and -not (Read-Yes 'Plasma is running and has to be closed for the update. Go on?')) {
            throw 'Cancelled. Nothing was changed.'
        }
        Write-Host 'Closing the old version...'
        Invoke-Session $Root 'Stop'
        try {
            Rename-Item -LiteralPath $Root -NewName (Split-Path -Leaf "$Root.old")
        } catch {
            throw "The old version is still in use, so it was left as it is. Close programs that use $Root and try again. ($($_.Exception.Message))"
        }
    }
    try {
        Rename-Item -LiteralPath "$Root.new" -NewName (Split-Path -Leaf $Root)
    } catch {
        if ($update) { Rename-Item -LiteralPath "$Root.old" -NewName (Split-Path -Leaf $Root) }
        throw
    }
    $swapped = $true

    # 3. Shortcuts and the entry in Settings > Apps.
    . "$Root\tools\autostart.ps1"
    $menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'KDE Plasma'
    [void](New-Item -ItemType Directory -Force -Path $menu)
    New-PlasmaShortcut (Join-Path $menu 'Start Plasma.lnk') 'Start' 'Start the KDE Plasma desktop'
    New-PlasmaShortcut (Join-Path $menu 'Stop Plasma.lnk') 'Stop' 'Close KDE Plasma and bring the Windows taskbar back'

    # Registered means an earlier install got to the end: keep its choice.
    $autostart = if (Test-Path $key) { (Test-PlasmaAutostart) -and -not $NoAutostart } else { -not $NoAutostart }
    if ($autostart) {
        [void](Enable-PlasmaAutostart)
    } elseif ($NoAutostart) {
        Disable-PlasmaAutostart
    }

    [void](New-Item -Force -Path $key)
    $values = @{
        DisplayName = 'KDE Plasma for Windows (unofficial)'
        DisplayVersion = $package.version
        DisplayIcon = "$Root\bin\plasmashell.exe,0"
        Publisher = 'plasma-windows'
        InstallLocation = $Root
        UninstallString = "`"$powershell`" -NoProfile -ExecutionPolicy Bypass -File $Root\tools\uninstall.ps1"
    }
    foreach ($name in $values.Keys) { [void](New-ItemProperty -Path $key -Name $name -Value $values[$name]) }
    foreach ($name in 'NoModify', 'NoRepair') { [void](New-ItemProperty -Path $key -Name $name -Value 1 -PropertyType DWord) }
    [void](New-ItemProperty -Path $key -Name EstimatedSize -Value ([int]($package.bytes / 1KB)) -PropertyType DWord)

    if (Test-Path -LiteralPath "$Root.old") {
        Remove-Item -Recurse -Force -LiteralPath "$Root.old" -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath "$Root.old") { Write-Host "Could not delete all of $Root.old; the next update will." }
    }

    Write-Host ''
    Write-Host 'Installed.' -ForegroundColor Green
    if ($autostart) {
        Write-Host 'Plasma starts at sign-in. To turn that off:'
        Write-Host "  powershell -ExecutionPolicy Bypass -File $Root\tools\autostart.ps1 -Set Off"
    }
    Write-Host 'Uninstall: Windows Settings > Apps > Installed apps > KDE Plasma for Windows.'
    if ($wasRunning -or (Read-Yes 'Start Plasma now?')) {
        & "$Root\bin\plasma-start.exe" Start
    }
} catch {
    Write-Host ''
    if ($swapped) {
        Write-Host "The files are in $Root, but setting up shortcuts failed: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host 'Run Install.cmd again.'
    } else {
        Write-Host "Not installed: $($_.Exception.Message)" -ForegroundColor Red
    }
    if (Test-Path -LiteralPath "$Root.new") { Remove-Item -Recurse -Force -LiteralPath "$Root.new" -ErrorAction SilentlyContinue }
    exit 1
}
