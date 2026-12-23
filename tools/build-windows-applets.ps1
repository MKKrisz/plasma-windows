# build-windows-applets.ps1 - build and install the Windows-backed tray items
# (src\applets: Audio Volume, Power and Battery, Networks, Bluetooth, and
# their QML modules org.kde.plasma.private.windows / .windowsnet) into
# CraftRoot, plus trayhost.exe (src\trayhost), which brings the tray icons of
# Windows apps into the Plasma system tray, and plasma-start.exe
# (src\plasmastart), which starts the installed copy (tools\package).
#
# Run from a Craft shell (it provides cmake, ninja and the MSVC compiler):
#   . C:\CraftRoot\craft\craftenv.ps1
#   & "<repo>\tools\build-windows-applets.ps1"
# Then restart the Plasma session; the system tray adds the items itself.
#
# The sources are copied to an ASCII-only build folder under CraftRoot
# first, so an accented user name in the repo path cannot trip up the
# compiler or ninja.
param(
    [string]$CraftRoot = $(if ($env:CRAFT_ROOT) { $env:CRAFT_ROOT } else { 'C:\CraftRoot' }),
    [switch]$Clean,
    # Skip downloading KDE's translations for the two tray items.
    [switch]$SkipTranslations
)

$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repo 'src\applets'
$work = Join-Path $CraftRoot 'build\plasma-windows-applets'
$workSrc = Join-Path $work 'src'
$workBuild = Join-Path $work 'build'

if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
    throw "cl.exe not found. Open a Craft shell first: . $CraftRoot\craft\craftenv.ps1"
}
if (-not (Test-Path (Join-Path $src 'CMakeLists.txt'))) {
    throw "No CMakeLists.txt in $src"
}

if ($Clean -and (Test-Path $work)) {
    Remove-Item -Recurse -Force $work
}

# Fresh copy of the sources (only what the CMake project uses).
if (Test-Path $workSrc) { Remove-Item -Recurse -Force $workSrc }
New-Item -ItemType Directory -Force -Path $workSrc | Out-Null
Copy-Item (Join-Path $src 'CMakeLists.txt') $workSrc
foreach ($dir in 'windowsplugin', 'windows-volume', 'windows-battery', 'windowsnetplugin', 'windows-network', 'windows-bluetooth') {
    Copy-Item -Recurse (Join-Path $src $dir) (Join-Path $workSrc $dir)
}

foreach ($dir in 'trayhost', 'plasmastart') {
    Copy-Item -Recurse (Join-Path $repo "src\$dir") (Join-Path $workSrc $dir)
}

cmake -S $workSrc -B $workBuild -G Ninja `
    -DCMAKE_BUILD_TYPE=RelWithDebInfo `
    "-DCMAKE_PREFIX_PATH=$CraftRoot" `
    "-DCMAKE_INSTALL_PREFIX=$CraftRoot" `
    -DKDE_INSTALL_USE_QT_SYS_PATHS=ON `
    -DBUILD_TESTING=OFF
if ($LASTEXITCODE) { throw "CMake configure failed" }

cmake --build $workBuild
if ($LASTEXITCODE) { throw "Build failed" }

# A running plasmashell keeps the plugin DLLs locked, and trayhost its own
# exe, so stop them first.
$shell = Get-Process plasmashell, trayhost -ErrorAction SilentlyContinue
if ($shell) {
    Write-Host "Stopping plasmashell and trayhost so their files can be replaced..."
    $shell | Stop-Process -Force
    $shell | Wait-Process -Timeout 15 -ErrorAction SilentlyContinue
}

cmake --install $workBuild
if ($LASTEXITCODE) { throw "Install failed" }

# The old volumewin applet (never finished) must not linger beside the new one.
$old = @(
    (Join-Path $CraftRoot 'bin\data\plasma\plasmoids\org.kde.plasma.volumewin'),
    (Join-Path $CraftRoot 'plugins\plasma\applets\org.kde.plasma.volumewin.dll')
)
foreach ($p in $old) {
    if (Test-Path $p) {
        Remove-Item -Recurse -Force $p
        Write-Host "removed old $p"
    }
}

# KDE translations (plasma-pa / powerdevil catalogs). Not fatal: the items
# just stay in English without them.
if (-not $SkipTranslations) {
    try {
        & (Join-Path $PSScriptRoot 'install-kde-translations.ps1') -CraftRoot $CraftRoot
    } catch {
        Write-Warning "Translations not installed: $_"
    }
}

Write-Host ""
Write-Host "Installed. Start the Plasma session again to load the new tray items."
