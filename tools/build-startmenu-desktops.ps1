# Build .desktop bridge files for the Windows Start Menu so KDE's
# launcher (kickoff) lists native Windows applications and UWP (Store)
# applications.
#
# Sources:
#   - .lnk shortcuts under the per-user and per-machine Start Menu
#     "Programs" folders (resolved with WScript.Shell)
#   - UWP apps enumerated with Get-StartApps (AppUserModelIDs)
#
# Custom categories: %LOCALAPPDATA%\plasma\startmenu-categories.json
# overrides the built-in folder->category mapping, e.g.
#   {
#     "folders": { "Games": "Game", "\u6e38\u620f": "Game" },
#     "apps":    { "Visual Studio 2022": "Development" }
#   }
# Matching order: exact app name -> parent folder name -> built-in map
# -> "Utility".
#
# Afterwards ksycoca must be rebuilt (kbuildsycoca6) for KService to see
# them - this script does that too when -RebuildSycoca is given.

param(
    [switch]$RebuildSycoca,
    [switch]$Quiet
)

$ErrorActionPreference = "Stop"

$outDir = Join-Path $env:LOCALAPPDATA "applications"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

# One entry per app. The same app shows up several times: once per Start
# Menu (per-user and per-machine often both have a .lnk, e.g. Firefox),
# and again in Get-StartApps under its AppUserModelID (Firefox, Office,
# VS Code...). Kickoff and KRunner then listed it twice or three times.
# Keys: lower-case display name, and target exe + arguments.
$seenNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$seenTargets = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
# Bridge files written by this run; older ones (renamed, uninstalled or
# duplicate apps) are removed at the end.
$written = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

# ---------------------------------------------------------------------------
# custom category overrides
# ---------------------------------------------------------------------------
$customFolders = @{}
$customApps = @{}
$catFile = Join-Path $env:LOCALAPPDATA "plasma\startmenu-categories.json"
if (Test-Path $catFile) {
    try {
        $cat = Get-Content $catFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cat.folders) {
            $cat.folders.PSObject.Properties | ForEach-Object { $customFolders[$_.Name] = $_.Value }
        }
        if ($cat.apps) {
            $cat.apps.PSObject.Properties | ForEach-Object { $customApps[$_.Name] = $_.Value }
        }
        if (-not $Quiet) {
            Write-Host "custom categories: $($customFolders.Count) folders, $($customApps.Count) apps"
        }
    } catch {
        Write-Warning "ignoring invalid $catFile : $($_.Exception.Message)"
    }
}

$builtinMap = @{
    "game"        = "Game"
    "games"       = "Game"
    "\u5de5\u5177"        = "Utility"
    "\u9644\u4ef6"        = "Utility"
    "accessories" = "Utility"
    "utilities"   = "Utility"
    "utility"     = "Utility"
    "office"      = "Office"
    "\u529e\u516c"        = "Office"
    "\u6548\u7387"        = "Office"
    "development" = "Development"
    "developer"   = "Development"
    "\u5f00\u53d1"        = "Development"
    "internet"    = "Network"
    "network"     = "Network"
    "\u6d4f\u89c8\u5668"      = "Network"
    "browser"     = "Network"
    "media"       = "AudioVideo"
    "audio"       = "AudioVideo"
    "video"       = "AudioVideo"
    "music"       = "AudioVideo"
    "\u64ad\u653e"        = "AudioVideo"
    "\u7cfb\u7edf"        = "System"
    "system"      = "System"
    "\u7ba1\u7406"        = "System"
    "administrative" = "System"
    "graphics"    = "Graphics"
    "image"       = "Graphics"
    "photo"       = "Graphics"
    "\u7ed8\u56fe"        = "Graphics"
    "education"   = "Education"
}

function Get-Category([string]$appName, [string]$parentDir) {
    if ($customApps.ContainsKey($appName)) {
        return $customApps[$appName]
    }
    if ($customFolders.ContainsKey($parentDir)) {
        return $customFolders[$parentDir]
    }
    foreach ($key in $builtinMap.Keys) {
        if ($parentDir -match $key -or $appName -match $key) {
            return $builtinMap[$key]
        }
    }
    return "Utility"
}

# ---------------------------------------------------------------------------
# icons
# ---------------------------------------------------------------------------
# KIconLoader cannot read icons out of .exe files, so "Icon=<path>.exe"
# showed nothing in kickoff. Ask the Windows shell for each entry's icon
# (the .lnk's own icon, or the Store app's logo via shell:AppsFolder) and
# cache it as a PNG; the .desktop file then points at that PNG.
$iconDir = Join-Path $env:LOCALAPPDATA "plasma\startmenu-icons"
New-Item -ItemType Directory -Path $iconDir -Force | Out-Null
$iconSize = 128
$fallbackIcon = "application-x-executable"

$iconHelperSource = @"
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class PlasmaShellIcon
{
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItemImageFactory
    {
        [PreserveSig] int GetImage(SIZE size, int flags, out IntPtr phbm);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct SIZE { public int cx; public int cy; }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SHCreateItemFromParsingName(string path, IntPtr pbc, ref Guid riid,
        [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory ppv);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr h);

    // SIIGBF_ICONONLY: the icon, never a file-content thumbnail.
    private const int SIIGBF_ICONONLY = 0x4;

    // Last failure reason, for the log.
    public static string LastError = "";

    // Fallback: the exe's own icon via ExtractAssociatedIcon (32 px only).
    public static bool SaveAssociatedPng(string file, string outFile)
    {
        try
        {
            using (Icon ico = Icon.ExtractAssociatedIcon(file))
            {
                if (ico == null) return false;
                using (Bitmap bmp = ico.ToBitmap()) { bmp.Save(outFile, ImageFormat.Png); }
            }
            return true;
        }
        catch (Exception e)
        {
            LastError += " / ExtractAssociatedIcon " + e.GetType().Name + ": " + e.Message;
            return false;
        }
    }

    public static bool SavePng(string parsingName, string outFile, int size)
    {
        LastError = "";
        Guid iid = typeof(IShellItemImageFactory).GUID;
        IShellItemImageFactory factory;
        int hr = SHCreateItemFromParsingName(parsingName, IntPtr.Zero, ref iid, out factory);
        if (hr != 0 || factory == null)
        {
            LastError = string.Format("SHCreateItemFromParsingName hr=0x{0:X8}", hr);
            return false;
        }
        IntPtr hbm = IntPtr.Zero;
        try
        {
            SIZE s; s.cx = size; s.cy = size;
            hr = factory.GetImage(s, SIIGBF_ICONONLY, out hbm);
            if (hr != 0 || hbm == IntPtr.Zero)
            {
                LastError = string.Format("GetImage hr=0x{0:X8}", hr);
                return false;
            }
            using (Bitmap src = Image.FromHbitmap(hbm))
            {
                int w = src.Width, h = src.Height;
                Rectangle rect = new Rectangle(0, 0, w, h);
                // FromHbitmap drops the alpha channel from the pixel format but
                // keeps the bytes; read them raw (BGRA, premultiplied).
                BitmapData sd = src.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                // Stride is negative for bottom-up DIBs (what the shell hands
                // out): Scan0 is still the top row, later rows lie below it.
                int stride = w * 4;
                byte[] px = new byte[stride * h];
                for (int y = 0; y < h; y++)
                    Marshal.Copy(new IntPtr(sd.Scan0.ToInt64() + (long)y * sd.Stride), px, y * stride, stride);
                src.UnlockBits(sd);

                bool hasAlpha = false;
                for (int i = 3; i < px.Length; i += 4) { if (px[i] != 0) { hasAlpha = true; break; } }
                for (int i = 0; i + 3 < px.Length; i += 4)
                {
                    if (!hasAlpha) { px[i + 3] = 255; continue; }
                    int a = px[i + 3];
                    if (a == 0 || a == 255) continue;
                    px[i]     = (byte)Math.Min(255, px[i]     * 255 / a);
                    px[i + 1] = (byte)Math.Min(255, px[i + 1] * 255 / a);
                    px[i + 2] = (byte)Math.Min(255, px[i + 2] * 255 / a);
                }

                using (Bitmap dst = new Bitmap(w, h, PixelFormat.Format32bppArgb))
                {
                    BitmapData dd = dst.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                    for (int y = 0; y < h; y++)
                        Marshal.Copy(px, y * stride, new IntPtr(dd.Scan0.ToInt64() + (long)y * dd.Stride), stride);
                    dst.UnlockBits(dd);
                    dst.Save(outFile, ImageFormat.Png);
                }
            }
            return true;
        }
        catch (Exception e)
        {
            LastError = e.GetType().Name + ": " + e.Message;
            return false;
        }
        finally
        {
            if (hbm != IntPtr.Zero) DeleteObject(hbm);
            Marshal.ReleaseComObject(factory);
        }
    }
}
"@

$iconHelperOk = $true
try {
    Add-Type -TypeDefinition $iconHelperSource -ReferencedAssemblies System.Drawing -ErrorAction Stop
} catch {
    $iconHelperOk = $false
    Write-Warning "icon extraction unavailable: $($_.Exception.Message)"
}

# Returns the Icon= value for an entry: a cached PNG path, or a theme icon.
# $parsingName is a file path (.lnk) or "shell:AppsFolder\<AUMID>".
# $sourceFile, when given, is re-checked so an updated app gets a new icon.
function Get-EntryIcon([string]$parsingName, [string]$stamp, [string]$sourceFile) {
    if (-not $iconHelperOk) { return $fallbackIcon }
    $hash = [System.BitConverter]::ToString([System.Security.Cryptography.MD5]::Create().ComputeHash(
        [System.Text.Encoding]::UTF8.GetBytes($stamp))).Replace("-", "").Substring(0, 16).ToLower()
    $png = Join-Path $iconDir ($hash + ".png")
    $fresh = Test-Path $png
    if ($fresh -and $sourceFile -and (Test-Path $sourceFile)) {
        $fresh = (Get-Item $png).LastWriteTimeUtc -ge (Get-Item $sourceFile).LastWriteTimeUtc
    }
    if (-not $fresh) {
        $ok = [PlasmaShellIcon]::SavePng($parsingName, $png, $iconSize)
        if (-not $ok -and $sourceFile -and (Test-Path $sourceFile)) {
            $ok = [PlasmaShellIcon]::SaveAssociatedPng($sourceFile, $png)
        }
        if (-not $ok) {
            Write-Host ("no icon: {0} ({1})" -f $parsingName, [PlasmaShellIcon]::LastError)
            return $fallbackIcon
        }
    }
    # forward slashes: KIconLoader treats this as an absolute file path
    return $png.Replace("\", "/")
}

function Write-DesktopFile([string]$name, [string]$exec, [string]$path, [string]$icon, [string]$category, [string]$stamp) {
    $safeName = ($name -replace '[^\w\-\. ]', "_").Trim()
    $hash = [System.BitConverter]::ToString([System.Security.Cryptography.MD5]::Create().ComputeHash(
        [System.Text.Encoding]::UTF8.GetBytes($stamp))).Replace("-", "").Substring(0, 8).ToLower()
    $desktopFile = Join-Path $outDir ("windows-startmenu-{0}-{1}.desktop" -f $safeName, $hash)
    $content = @"
[Desktop Entry]
Type=Application
Name=$name
Name[$([System.Globalization.CultureInfo]::CurrentCulture.Name)]=$name
Comment=Windows application
Exec=$exec
Path=$path
Icon=$icon
Terminal=false
StartupNotify=false
Categories=$category;
"@
    [System.IO.File]::WriteAllText($desktopFile, $content, [System.Text.UTF8Encoding]::new($false))
    [void]$written.Add($desktopFile)
    if (-not $Quiet) {
        Write-Host "desktop: $name [$category]"
    }
}

$count = 0

# ---------------------------------------------------------------------------
# 1. classic .lnk shortcuts
# ---------------------------------------------------------------------------
$startMenuDirs = @(
    (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"),
    (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs")
)

$shell = New-Object -ComObject WScript.Shell

foreach ($dir in $startMenuDirs) {
    if (-not (Test-Path $dir)) {
        continue
    }
    Get-ChildItem -Path $dir -Filter "*.lnk" -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
        $link = $_
        try {
            $shortcut = $shell.CreateShortcut($link.FullName)
            $target = $shortcut.TargetPath
            $args = $shortcut.Arguments
        } catch {
            return
        }
        if (-not $target -or -not (Test-Path $target)) {
            return  # dangling or system shortcut
        }
        $baseName = [System.IO.Path]::GetFileNameWithoutExtension($link.Name)
        # Skip obvious maintenance entries (unicode escapes avoid script
        # encoding issues under Windows PowerShell 5.1)
        if ($baseName -match "Uninstall|Readme|README|Help|Update|\u5378\u8f7d") {
            return
        }
        $ext = [System.IO.Path]::GetExtension($target).ToLower()
        if ($ext -notin @(".exe", ".bat", ".cmd", ".com")) {
            return
        }
        # Same app already listed (other Start Menu, or same target)
        $targetKey = $target + "|" + $args
        if ($seenNames.Contains($baseName) -or $seenTargets.Contains($targetKey)) {
            return
        }
        [void]$seenNames.Add($baseName)
        [void]$seenTargets.Add($targetKey)
        $parentDir = Split-Path (Split-Path $link.FullName -Parent) -Leaf
        $category = Get-Category $baseName $parentDir

        # Escape the Exec line: quote paths containing spaces
        $execTarget = if ($target -match " ") { '"' + $target + '"' } else { $target }
        $execArgs = if ($args) { " " + $args } else { "" }

        $icon = Get-EntryIcon $link.FullName $link.FullName $target
        Write-DesktopFile $baseName ($execTarget + $execArgs) (Split-Path $target -Parent) $icon $category $link.FullName
        $count++
    }
}

# ---------------------------------------------------------------------------
# 2. UWP (Store) applications
# ---------------------------------------------------------------------------
# Get-StartApps returns Name/AppID (AppUserModelID). UWP apps have no
# exe; launch via explorer's shell:AppsFolder with the AUMID.
$uwp = @()
try {
    $uwp = Get-StartApps -ErrorAction Stop
} catch {
    Write-Warning "Get-StartApps unavailable: $($_.Exception.Message)"
}
foreach ($app in $uwp) {
    $name = [string]$app.Name
    if (-not $name) { continue }
    if ($name -match "Uninstall|Readme|Help|\u5378\u8f7d") { continue }
    $aumid = [string]$app.AppID
    if (-not $aumid) { continue }
    # Get-StartApps also lists classic exe entries (AppID = exe path);
    # those already come from the .lnk pass - keep real UWP AUMIDs only
    # (PackageFamily!AppId or "Microsoft.*" forms).
    if ($aumid -match '\.exe$' -or $aumid -match '^[A-Za-z]:') { continue }
    # Desktop apps with their own AUMID (Firefox, Office, VS Code) are
    # listed here too, under the same name as their .lnk: skip those.
    if ($seenNames.Contains($name)) { continue }
    [void]$seenNames.Add($name)
    $parentDir = "Apps"
    $category = Get-Category $name $parentDir
    $exec = "explorer.exe `"shell:AppsFolder\$aumid`""
    $icon = Get-EntryIcon ("shell:AppsFolder\" + $aumid) ("uwp:" + $aumid) ""
    Write-DesktopFile $name $exec "" $icon $category ("uwp:" + $aumid)
    $count++
}

# Remove bridge files from earlier runs that this run did not write.
$removed = 0
Get-ChildItem -Path $outDir -Filter "windows-startmenu-*.desktop" -ErrorAction SilentlyContinue | ForEach-Object {
    if (-not $written.Contains($_.FullName)) {
        Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
        $removed++
    }
}

Write-Host "Generated $count .desktop bridge files in $outDir (removed $removed stale)"

if ($RebuildSycoca) {
    $craftRoot = if ($env:CRAFT_ROOT) { $env:CRAFT_ROOT } else { "C:\CraftRoot" }
    $kbuildsycoca = Join-Path $craftRoot "bin\kbuildsycoca6.exe"
    if (-not (Test-Path $kbuildsycoca)) {
        $kbuildsycoca = "C:\CraftRoot\bin\kbuildsycoca6.exe"
    }
    if (Test-Path $kbuildsycoca) {
        & $kbuildsycoca --noincremental 2>&1 | Out-Null
        Write-Host "ksycoca rebuilt"
    } else {
        Write-Warning "kbuildsycoca6 not found - run it manually after this script"
    }
}
