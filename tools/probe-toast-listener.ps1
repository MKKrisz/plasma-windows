# probe-toast-listener.ps1 - can an unpackaged program read Windows toast
# notifications? (UserNotificationListener, Windows.UI.Notifications.Management)
#
# Run with Windows PowerShell 5.1 (pwsh 7 has no WinRT projection):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\probe-toast-listener.ps1
#
# Sends one test toast through snoretoast, then lists the toasts currently in
# the Action Center (app name, title, first 60 chars of the body) and checks
# whether the NotificationChanged event can be subscribed. Output goes to
# toast-probe.log in the repository root (ignored by git).
param([string]$CraftRoot = $(if ($env:CRAFT_ROOT) { $env:CRAFT_ROOT } else { 'C:\CraftRoot' }))

$out = Join-Path (Split-Path $PSScriptRoot -Parent) 'toast-probe.log'
"=== $(Get-Date -Format s)  PS $($PSVersionTable.PSVersion)  OS $([Environment]::OSVersion.Version)" | Set-Content -Encoding UTF8 $out
function Log([string]$s) { $s | Add-Content -Encoding UTF8 $out; Write-Host $s }

if ($PSVersionTable.PSEdition -ne 'Desktop') { Log 'ERROR: run this with powershell.exe (5.1), not pwsh.'; exit 1 }

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
function Await($op, [Type]$type) {
    $task = $asTask.MakeGenericMethod($type).Invoke($null, @($op))
    $null = $task.Wait(-1)
    $task.Result
}

$null = [Windows.UI.Notifications.Management.UserNotificationListener, Windows.UI.Notifications, ContentType = WindowsRuntime]
$null = [Windows.UI.Notifications.UserNotification, Windows.UI.Notifications, ContentType = WindowsRuntime]
$null = [Windows.UI.Notifications.KnownNotificationBindings, Windows.UI.Notifications, ContentType = WindowsRuntime]

try {
    $listener = [Windows.UI.Notifications.Management.UserNotificationListener]::Current
    Log "GetAccessStatus: $($listener.GetAccessStatus())"
    $status = Await ($listener.RequestAccessAsync()) ([Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus])
    Log "RequestAccessAsync: $status"
} catch {
    Log "ERROR getting the listener: $($_.Exception.GetBaseException().GetType().FullName): $($_.Exception.GetBaseException().Message)"
    exit 1
}

$snore = Join-Path $CraftRoot 'bin\snoretoast.exe'
if (Test-Path $snore) {
    Start-Process -WindowStyle Hidden $snore -ArgumentList @('-t', '"Toast probe"', '-m', '"Test toast for the Plasma notification mirror"')
    Log 'Sent a test toast with snoretoast; waiting 4 s'
    Start-Sleep -Seconds 4
} else {
    Log "snoretoast not found at $snore (skipped test toast)"
}

try {
    $type = [System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]
    $list = Await ($listener.GetNotificationsAsync([Windows.UI.Notifications.NotificationKinds]::Toast)) $type
    Log "Toasts in Action Center: $($list.Count)"
    foreach ($n in $list) {
        $app = try { $n.AppInfo.DisplayInfo.DisplayName } catch { "<no app name: $($_.Exception.GetBaseException().Message)>" }
        $aumid = try { $n.AppInfo.AppUserModelId } catch { '?' }
        $texts = @()
        try {
            $b = $n.Notification.Visual.GetBinding([Windows.UI.Notifications.KnownNotificationBindings]::ToastGeneric)
            if ($b) { $texts = @($b.GetTextElements() | ForEach-Object { $_.Text }) }
        } catch { $texts = @("<binding error: $($_.Exception.GetBaseException().Message)>") }
        $title = if ($texts.Count -gt 0) { $texts[0] } else { '' }
        $body = if ($texts.Count -gt 1) { ($texts[1..($texts.Count - 1)] -join ' ') } else { '' }
        if ($body.Length -gt 60) { $body = $body.Substring(0, 60) + '...' }
        Log ("  id={0} time={1:s} app='{2}' aumid='{3}' title='{4}' body='{5}'" -f $n.Id, $n.CreationTime.LocalDateTime, $app, $aumid, $title, $body)
    }
} catch {
    Log "ERROR listing toasts: $($_.Exception.GetBaseException().GetType().FullName): $($_.Exception.GetBaseException().Message)"
}

try {
    $token = $listener.add_NotificationChanged({ param($s, $e) })
    Log "NotificationChanged subscribe: OK"
    $listener.remove_NotificationChanged($token)
} catch {
    Log "NotificationChanged subscribe failed: $($_.Exception.GetBaseException().Message)"
}
Log "Done. Results are in $out"
