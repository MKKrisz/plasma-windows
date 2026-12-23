# uninstall.ps1 - remove the Plasma installed by install.ps1.
#
# Started from Windows Settings > Apps. Closes Plasma, which brings the Windows
# taskbar and its auto-hide setting back, then removes C:\PlasmaWin, the
# shortcuts and the data Plasma copied to %LOCALAPPDATA%. Personal settings
# (panels, themes, shortcuts) are only removed after asking. A Craft build in
# C:\CraftRoot is not touched.
param([string]$FromTemp)

$ErrorActionPreference = 'Stop'
$Root = 'C:\PlasmaWin'
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$local = $env:LOCALAPPDATA

# This file lies in the folder to be deleted: go on from a copy.
if (-not $FromTemp) {
    $copy = Join-Path ([IO.Path]::GetTempPath()) 'PlasmaWin-uninstall.ps1'
    Copy-Item -Force -LiteralPath $PSCommandPath $copy
    Start-Process $powershell -WorkingDirectory $env:SystemRoot -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$copy`" -FromTemp yes"
    exit 0
}

function Remove-Quietly([string]$Path) {
    if (Test-Path -LiteralPath $Path) { Remove-Item -Recurse -Force -LiteralPath $Path -ErrorAction SilentlyContinue }
}
function Remove-IfEmpty([string]$Path) {
    if ((Test-Path -LiteralPath $Path) -and -not (Get-ChildItem -Force -LiteralPath $Path)) { Remove-Item -LiteralPath $Path }
}

# Settings Plasma keeps directly in %LOCALAPPDATA%, by exact name.
$settingFiles = @(
    'plasma-org.kde.plasma.desktop-appletsrc', 'plasmashellrc', 'plasmashellstaterc', 'plasmarc',
    'plasmanotifyrc', 'plasma-localerc', 'kdeglobals', 'kglobalshortcutsrc', 'krunnerrc',
    'krunnerstaterc', 'klipperrc', 'kactivitymanagerdrc', 'kactivitymanagerd-statsrc',
    'kactivitymanagerd-pluginsrc', 'kactivitymanagerd-switcher', 'kded6rc', 'ksmserverrc',
    'ksplashrc', 'systemsettingsrc', 'systemsettingsstaterc', 'kcminputrc', 'breezerc', 'kwinrc',
    'knighttimerc', 'ksecretdrc', 'kwalletrc'
)
$settingFolders = @('plasma', 'kactivitymanagerd', 'klipper', 'knewstuff3', 'color-schemes', 'icons')

try {
    if (-not $local) { throw 'LOCALAPPDATA is not set.' }
    if ((Test-Path -LiteralPath $Root) -and -not (Test-Path -LiteralPath "$Root\package.json")) {
        throw "$Root is not an installed Plasma."
    }
    if ((Read-Host 'Uninstall KDE Plasma from this PC? [y/N]') -notmatch '^\s*y') { Write-Host 'Cancelled.'; exit 0 }

    if (Test-Path -LiteralPath $Root) {
        . "$Root\tools\plasma-processes.ps1"
        . "$Root\tools\autostart.ps1"
        if (@(Get-PlasmaProcess | Where-Object { $_.Root -ne $Root -and $_.Name -eq 'plasmashell' }).Count) {
            throw 'Another copy of Plasma (the development build) is running and shares its data with this one. Close it first.'
        }
        Write-Host 'Closing Plasma and restoring the Windows taskbar...'
        & $powershell -NoProfile -ExecutionPolicy Bypass -File "$Root\tools\plasma-session.ps1" -Action Stop

        Disable-PlasmaAutostart

        # What :pc_mirror_data copies at every start. Only names that exist in
        # this installation, so downloaded themes stay.
        foreach ($kind in 'plasmoids', 'shells', 'wallpapers', 'layout-templates', 'desktoptheme', 'look-and-feel') {
            foreach ($dir in @(Get-ChildItem -Directory -ErrorAction SilentlyContinue "$Root\bin\data\plasma\$kind")) {
                Remove-Quietly "$local\plasma\$kind\$($dir.Name)"
            }
            Remove-IfEmpty "$local\plasma\$kind"
        }
        foreach ($pair in @('applications', '*.desktop'), @('knsrcfiles', '*.knsrc')) {
            foreach ($file in @(Get-ChildItem -File -ErrorAction SilentlyContinue "$Root\bin\data\$($pair[0])\$($pair[1])")) {
                Remove-Quietly "$local\$($pair[0])\$($file.Name)"
            }
        }
    }
    Get-ChildItem -File -ErrorAction SilentlyContinue "$local\applications\windows-startmenu-*.desktop" | Remove-Item -Force -ErrorAction SilentlyContinue
    Remove-Quietly "$local\menus\applications.menu"
    foreach ($dir in 'applications', 'knsrcfiles', 'menus') { Remove-IfEmpty "$local\$dir" }
    foreach ($dir in 'plasma\startmenu-icons', 'plasma\toast-icons', 'plasma-win-session') { Remove-Quietly "$local\$dir" }
    foreach ($pattern in 'ksycoca6*', 'icon-cache.kcache', 'plasma_theme_*.kcache', 'plasma-svgelements*', 'ksvg-elements*') {
        Get-ChildItem -File -ErrorAction SilentlyContinue "$local\cache\$pattern" | Remove-Item -Force -ErrorAction SilentlyContinue
    }

    Remove-Quietly (Join-Path ([Environment]::GetFolderPath('Startup')) 'KDE Plasma.lnk')
    Remove-Quietly (Join-Path ([Environment]::GetFolderPath('Programs')) 'KDE Plasma')

    Write-Host "Deleting $Root..."
    foreach ($dir in $Root, "$Root.old", "$Root.new") {
        for ($i = 0; $i -lt 5 -and (Test-Path -LiteralPath $dir); $i++) {
            if ($i) { Start-Sleep -Seconds 1 }
            Remove-Quietly $dir
        }
    }

    $settings = @(foreach ($name in $settingFiles) { if (Test-Path -LiteralPath "$local\$name" -PathType Leaf) { "$local\$name" } })
    $settings += @(foreach ($name in $settingFolders) { if (Test-Path -LiteralPath "$local\$name" -PathType Container) { "$local\$name" } })
    if ($settings.Count) {
        Write-Host ''
        Write-Host 'Your personal Plasma settings and downloaded themes are still here:'
        $settings | ForEach-Object { Write-Host "  $_" }
        Write-Host 'A Plasma development build and other KDE programs on this PC use them too.'
        if ((Read-Host 'Delete them for good? [y/N]') -match '^\s*y') {
            $settings | ForEach-Object { Remove-Quietly $_ }
            Write-Host 'Settings deleted.'
        } else {
            Write-Host 'Settings kept.'
        }
    }

    Write-Host ''
    if (Test-Path -LiteralPath $Root) {
        # Keep the entry in Settings > Apps, so that it can be tried again.
        Write-Host "Some files in $Root are in use. Restart Windows and delete that folder by hand." -ForegroundColor Yellow
        if (-not (Test-Path -LiteralPath "$Root\tools\uninstall.ps1")) {
            Remove-Quietly 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PlasmaWin'
        }
    } else {
        Remove-Quietly 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PlasmaWin'
        Write-Host 'Plasma is uninstalled.' -ForegroundColor Green
        Write-Host 'If you turned on Do Not Disturb in Windows for Plasma, you can turn it off again.'
    }
} catch {
    Write-Host "Uninstalling stopped: $($_.Exception.Message)" -ForegroundColor Red
}
[void](Read-Host 'Press Enter to close')
Remove-Item -Force -LiteralPath $PSCommandPath -ErrorAction SilentlyContinue
