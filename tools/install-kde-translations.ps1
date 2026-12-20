# install-kde-translations.ps1 - install KDE's translations for the Windows
# volume, battery, network and Bluetooth tray items.
#
# The tray items use the same strings and translation domains as KDE's own
# applets (plasma-pa: plasma_applet_org.kde.plasma.volume, powerdevil:
# plasma_applet_org.kde.plasma.battery). Neither package is built on
# Windows, so this downloads their release tarballs from download.kde.org,
# compiles the .po files of the chosen languages and installs the catalogs
# into CraftRoot\bin\data\locale.
#
#   & "<repo>\tools\install-kde-translations.ps1"              # Windows display language
#   & "<repo>\tools\install-kde-translations.ps1" -Languages hu,de
param(
    [string[]]$Languages = @((Get-UICulture).TwoLetterISOLanguageName),
    [string]$CraftRoot = $(if ($env:CRAFT_ROOT) { $env:CRAFT_ROOT } else { 'C:\CraftRoot' }),
    [string]$PlasmaVersion = '6.7.4'
)

$ErrorActionPreference = 'Stop'

$packages = @(
    @{ Name = 'plasma-pa'; Domain = 'plasma_applet_org.kde.plasma.volume' },
    @{ Name = 'powerdevil'; Domain = 'plasma_applet_org.kde.plasma.battery' },
    @{ Name = 'plasma-nm'; Domain = 'plasma_applet_org.kde.plasma.networkmanagement' },
    @{ Name = 'bluedevil'; Domain = 'plasma_applet_org.kde.plasma.bluetooth' }
)

$work = Join-Path $CraftRoot 'build\plasma-windows-translations'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$po2mo = Join-Path $PSScriptRoot 'po2mo.py'

$python = Get-Command python.exe -ErrorAction SilentlyContinue
if (-not $python) { $python = Get-Command python3.exe -ErrorAction SilentlyContinue }
if (-not $python) { throw "Python not found. Run this from a Craft shell: . $CraftRoot\craft\craftenv.ps1" }

foreach ($pkg in $packages) {
    $tarball = Join-Path $work "$($pkg.Name)-$PlasmaVersion.tar.xz"
    $src = Join-Path $work "$($pkg.Name)-$PlasmaVersion"
    if (-not (Test-Path $src)) {
        if (-not (Test-Path $tarball)) {
            $url = "https://download.kde.org/stable/plasma/$PlasmaVersion/$($pkg.Name)-$PlasmaVersion.tar.xz"
            Write-Host "Downloading $url"
            Invoke-WebRequest -Uri $url -OutFile $tarball -UseBasicParsing
        }
        tar -xf $tarball -C $work
        if ($LASTEXITCODE) { throw "Could not unpack $tarball" }
    }

    foreach ($lang in $Languages) {
        $po = Join-Path $src "po\$lang\$($pkg.Domain).po"
        if (-not (Test-Path $po)) {
            Write-Host "No $lang translation for $($pkg.Name)"
            continue
        }
        $destDir = Join-Path $CraftRoot "bin\data\locale\$lang\LC_MESSAGES"
        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
        $mo = Join-Path $destDir "$($pkg.Domain).mo"
        & $python.Source -I $po2mo $po $mo
        if ($LASTEXITCODE) { throw "Could not compile $po" }
        Write-Host "installed $mo"
    }
}
