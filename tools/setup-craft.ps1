# ============================================================================
# setup-craft.ps1 - prepare a fresh KDE Craft install for the plasma-windows build
#
# Run this once after installing Craft (see docs/building-windows11.md). It:
#   1. checks Visual Studio 2022 Build Tools, Git and Python,
#   2. updates Craft and its blueprints to current master, so Qt, Python and
#      the other libraries come prebuilt from KDE's package cache,
#   3. turns off Craft's daily blueprint updates so the overlay holds,
#   4. writes the per-package build options to etc\BlueprintSettings.ini,
#   5. runs tools\craft-overlay.py, which pins KDE Frameworks to 6.28.0 and
#      Plasma to 6.7.4 (built from source with the port's patches).
#
# Pinning Craft itself to August 2026 was tried and dropped: the matching
# package cache is gone, so Craft compiled everything (Python included)
# from source and failed.
#
# Safe to re-run. It changes files under -CraftRoot only.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tools\setup-craft.ps1
#   powershell -ExecutionPolicy Bypass -File tools\setup-craft.ps1 -CraftRoot D:\CraftRoot
# ============================================================================

param(
    [string]$CraftRoot = $(if ($env:CRAFT_ROOT) { $env:CRAFT_ROOT } else { "C:\CraftRoot" }),
    # Branch or commit of KDE/craft and KDE/craft-blueprints-kde to use.
    [string]$CraftCommit = "master",
    [string]$BlueprintsCommit = "master",
    [switch]$NoPin
)

$ErrorActionPreference = "Stop"
$repo = Resolve-Path "$PSScriptRoot\.."
$failed = $false

function Step($text) { Write-Host "`n== $text" -ForegroundColor Cyan }

# --- 1. prerequisites ---------------------------------------------------------
Step "prerequisites"
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = $null
if (Test-Path $vswhere) {
    $vs = & $vswhere -products * -version "[17.0,18.0)" -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
}
if ($vs) { Write-Host "  Visual Studio 2022 (MSVC v143): $vs" }
else {
    Write-Host "  Visual Studio 2022 Build Tools with 'Desktop development with C++': MISSING" -ForegroundColor Red
    $failed = $true
}
foreach ($tool in @("git", "python")) {
    # Skip the Microsoft Store stubs in WindowsApps: they are not a real Python.
    $cmd = Get-Command $tool -All -ErrorAction SilentlyContinue | Where-Object { $_.Source -notmatch "\\WindowsApps\\" } | Select-Object -First 1
    $stub = Get-Command $tool -All -ErrorAction SilentlyContinue | Where-Object { $_.Source -match "\\WindowsApps\\" } | Select-Object -First 1
    if ($cmd) { Write-Host "  ${tool}: $($cmd.Source)" }
    else { Write-Host "  ${tool}: MISSING" -ForegroundColor Red; $failed = $true }
    if ($stub) {
        Write-Host "  ${tool}: Microsoft Store alias found at $($stub.Source)" -ForegroundColor Red
        Write-Host "    Turn it off: Settings > Apps > Advanced app settings > App execution aliases (python.exe, python3.exe)"
        $failed = $true
    }
}

$craftDir = Join-Path $CraftRoot "craft"
$bpDir = Join-Path $CraftRoot "etc\blueprints\locations\craft-blueprints-kde"
if (-not (Test-Path "$craftDir\craftenv.ps1")) {
    Write-Host "  Craft: not found in $CraftRoot" -ForegroundColor Red
    Write-Host "  Install it first (choose $CraftRoot, Windows, MSVC 2022, x86_64):"
    Write-Host "    iex ((New-Object System.Net.WebClient).DownloadString('https://raw.githubusercontent.com/KDE/craft/master/setup/install_craft.ps1'))"
    $failed = $true
}
if ($failed) {
    Write-Host "`nFix the items above, then run this script again." -ForegroundColor Red
    exit 1
}

# --- 2. pin Craft and blueprints ---------------------------------------------
Step "update Craft and blueprints"
if ($NoPin) {
    Write-Host "  skipped (-NoPin)"
} else {
    foreach ($pin in @(@{ Dir = $craftDir; Commit = $CraftCommit }, @{ Dir = $bpDir; Commit = $BlueprintsCommit })) {
        if (-not (Test-Path "$($pin.Dir)\.git")) { Write-Error "$($pin.Dir) is not a git checkout" }
        $dirty = git -C $pin.Dir status --porcelain --untracked-files=no
        if ($dirty -and $pin.Dir -eq $craftDir) { Write-Error "$($pin.Dir) has local changes; commit or discard them first" }
        # Blueprint edits come from the overlay, so a reset there is safe.
        if ($pin.Dir -eq $bpDir) { git -C $pin.Dir checkout -- . | Out-Null }
        git -C $pin.Dir fetch --quiet origin
        git -C $pin.Dir -c advice.detachedHead=false checkout --quiet $pin.Commit
        if ($LASTEXITCODE -ne 0) { Write-Error "could not check out $($pin.Commit) in $($pin.Dir)" }
        if ((git -C $pin.Dir symbolic-ref -q HEAD)) { git -C $pin.Dir merge --quiet --ff-only "origin/$($pin.Commit)" }
        Write-Host "  $($pin.Dir) -> $(git -C $pin.Dir log -1 --format='%h %cs %s')"
    }
}

# --- 3. CraftSettings.ini -----------------------------------------------------
Step "CraftSettings.ini"
$settings = Join-Path $CraftRoot "etc\CraftSettings.ini"
$text = [IO.File]::ReadAllText($settings)
$text = [regex]::Replace($text, "(?m)^\s*#?\s*EnableDailyUpdates\s*=.*$", "EnableDailyUpdates = False")
# qtbase needs a short build path; the original port used a W: mapping.
if ($text -notmatch "(?m)^\s*DriveLetter\s*=") {
    $text = [regex]::Replace($text, "(?m)^\[ShortPath\]\s*$", "[ShortPath]`r`nDriveLetter = W:/")
}
# Let Craft pick the package cache that matches its own version.
$text = [regex]::Replace($text, "(?m)^\s*CacheVersion\s*=.*\r?\n?", "")
[IO.File]::WriteAllText($settings, $text, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "  EnableDailyUpdates = False, [ShortPath] DriveLetter set, CacheVersion override removed"

# --- 4. BlueprintSettings.ini -------------------------------------------------
Step "BlueprintSettings.ini"
$bs = Join-Path $CraftRoot "etc\BlueprintSettings.ini"
$begin = "; >>> plasma-windows (managed by tools\setup-craft.ps1)"
$end = "; <<< plasma-windows"
$block = @"
$begin
[kde/frameworks/tier2/kauth]
args = -DKF_IGNORE_PLATFORM_CHECK=ON
buildTests = False

[kde/frameworks/tier3/kded]
args = -DKF_IGNORE_PLATFORM_CHECK=ON
buildTests = False

[kde/frameworks/tier3/krunner]
args = -DKF_IGNORE_PLATFORM_CHECK=ON
buildTests = False

[kde/frameworks/tier3/kglobalaccel]
args = -DKF_IGNORE_PLATFORM_CHECK=ON -DWITH_X11=OFF
buildTests = False

[kde/plasma/libplasma]
buildTests = False

[kde/plasma/plasma-activities-stats]
buildTests = False

[kde/plasma/plasma-workspace]
buildTests = False

[kde/plasma/plasma-desktop]
buildTests = False

[kde/plasma/plasma5support]
buildTests = False

[kde/plasma/kactivitymanagerd]
args = -DBUILD_KAMD_SQLITE_PLUGIN=OFF
buildTests = False
$end
"@
$current = if (Test-Path $bs) { [IO.File]::ReadAllText($bs) } else { "" }
$pattern = "(?s)" + [regex]::Escape($begin) + ".*?" + [regex]::Escape($end) + "\r?\n?"
$current = [regex]::Replace($current, $pattern, "")
$current = $current.TrimEnd() + "`r`n`r`n" + ($block -replace "`r?`n", "`r`n") + "`r`n"
[IO.File]::WriteAllText($bs, $current.TrimStart(), (New-Object System.Text.UTF8Encoding($false)))
Write-Host "  wrote the plasma-windows block"

# --- 5. blueprint overlay ------------------------------------------------------
Step "blueprint overlay"
& python "$repo\tools\craft-overlay.py" --blueprints $bpDir --repo $repo
if ($LASTEXITCODE -ne 0) { Write-Error "craft-overlay.py failed" }

# --- next steps ----------------------------------------------------------------
Step "next steps"
Write-Host "  Open a Craft shell:   $CraftRoot\craft\craftenv.ps1"
Write-Host "  Build everything:     craft dbus kactivitymanagerd plasma-desktop"
Write-Host "  (the first build compiles Qt and KDE Frameworks; expect several hours)"
Write-Host "  If Qt GUI apps crash at start, rebuild Qt from source:"
Write-Host "                        craft --no-cache libs/qt6/qtbase"
Write-Host "  Then start Plasma beside Explorer (changes no settings):"
Write-Host "                        tools\start-plasma-session.cmd"
Write-Host ""
Write-Host "Craft setup done." -ForegroundColor Green
