# check-install.ps1 - check that the installed Plasma stands on its own.
#
# Run it while the installed Plasma is running. It changes nothing. It looks
# at every running Plasma program and lists the files it has loaded from
# anywhere other than C:\PlasmaWin and Windows, above all from C:\CraftRoot,
# which must not happen. The result is also saved to
# %LOCALAPPDATA%\plasma-win-session\check-install.txt.
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'plasma-processes.ps1')

$out = New-Object System.Collections.Generic.List[string]
function Say([string]$Text) { $out.Add($Text); Write-Host $Text }

$package = Get-Content -Raw -LiteralPath (Join-Path $Root 'package.json') | ConvertFrom-Json
Say "Plasma $($package.version), revision $($package.revision), $(Get-Date -Format 'yyyy-MM-dd HH:mm')"

$running = @(Get-PlasmaProcess)
foreach ($name in 'plasmashell', 'dbus-daemon', 'kded6', 'kactivitymanagerd', 'kglobalacceld', 'trayhost') {
    $mine = @($running | Where-Object { $_.Name -eq $name -and $_.Root -eq $Root })
    Say ("{0,-18} {1}" -f $name, $(if ($mine.Count) { "running ($($mine.Count))" } else { 'NOT RUNNING' }))
}
foreach ($script in 'toast-mirror.ps1', 'taskbar-hider.ps1') {
    Say ("{0,-18} {1}" -f $script, $(if (@(Get-PlasmaHelper (Join-Path $PSScriptRoot $script)).Count) { 'running' } else { 'NOT RUNNING' }))
}
foreach ($p in $running | Where-Object { $_.Root -ne $Root }) { Say "PROBLEM: $($p.Name) runs from $($p.Root)" }

$foreign = @{}
foreach ($p in $running | Where-Object { $_.Root -eq $Root }) {
    foreach ($m in $p.Process.Modules) {
        $file = $m.FileName
        if ($file -like "$Root\*" -or $file -like "$env:SystemRoot\*") { continue }
        if (-not $foreign.ContainsKey($file)) { $foreign[$file] = $p.Name }
    }
}
$craft = @($foreign.Keys | Where-Object { $_ -match 'CraftRoot' } | Sort-Object)
Say "Files loaded from the Craft build: $($craft.Count)$(if ($craft.Count) { '  <-- PROBLEM' })"
$craft | ForEach-Object { Say "  $_ ($($foreign[$_]))" }
$rest = @($foreign.Keys | Where-Object { $_ -notmatch 'CraftRoot' } | Sort-Object)
Say "Files loaded from elsewhere (other programs' shell extensions are normal here): $($rest.Count)"
$rest | ForEach-Object { Say "  $_ ($($foreign[$_]))" }

$configs = @(Get-ChildItem -File -LiteralPath $env:LOCALAPPDATA -ErrorAction SilentlyContinue |
    Where-Object { $_.Length -lt 5MB -and $_.Name -match '(rc|kdeglobals)$' } |
    Select-String -Pattern 'CraftRoot' -List -ErrorAction SilentlyContinue)
Say "Settings files that mention the Craft build: $($configs.Count)"
$configs | ForEach-Object { Say "  $($_.Filename) line $($_.LineNumber): $($_.Line.Trim())" }

$file = Join-Path $env:LOCALAPPDATA 'plasma-win-session\check-install.txt'
$out | Set-Content -Encoding UTF8 -LiteralPath $file
Write-Host "`nSaved to $file"
