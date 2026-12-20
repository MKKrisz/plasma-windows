# toast-mirror.ps1 - show Windows toast notifications as Plasma notifications.
#
# Polls the Windows notification center (UserNotificationListener; its
# NotificationChanged event fails for unpackaged programs with 0x80070490,
# so we poll) and forwards every new toast to org.freedesktop.Notifications
# on the Plasma session bus (served by plasmashell). D-Bus is spoken through
# Craft's libdbus (dbus-1-3.dll) via P/Invoke, so no process is spawned per
# toast and no command-line quoting is involved.
#
# Pair it with Windows "Do not disturb": Windows then keeps collecting
# toasts in its notification center but stops showing its own banners.
#
# Needs Windows PowerShell 5.1 (pwsh 7 has no WinRT projection):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\toast-mirror.ps1
# Log (no notification text): %LOCALAPPDATA%\plasma-win-session\toast-mirror.log
param(
    [string]$CraftRoot = $(if ($env:CRAFT_ROOT) { $env:CRAFT_ROOT } else { 'C:\CraftRoot' }),
    [string]$BusAddress = 'tcp:host=127.0.0.1,port=12443',
    [int]$PollMs = 1500
)

if ($PSVersionTable.PSEdition -ne 'Desktop') { Write-Error 'Run with powershell.exe (5.1), not pwsh.'; exit 1 }

$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\PlasmaToastMirror', [ref]$created)
if (-not $created) { Write-Host 'toast-mirror is already running.'; exit 0 }

$logDir = Join-Path $env:LOCALAPPDATA 'plasma-win-session'
if (-not (Test-Path $logDir)) { $null = New-Item -ItemType Directory $logDir }
$logFile = Join-Path $logDir 'toast-mirror.log'
function Log([string]$s) {
    $line = "$(Get-Date -Format s) $s"
    try { $line | Add-Content -Encoding UTF8 $logFile } catch { }
    Write-Host $line
}

$env:PATH = "$CraftRoot\bin;$env:PATH"
$env:DBUS_SESSION_BUS_ADDRESS = $BusAddress

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class FdoNotify
{
    const string L = "dbus-1-3.dll";
    const CallingConvention C = CallingConvention.Cdecl;
    [DllImport(L, CallingConvention = C)] static extern void dbus_error_init(IntPtr e);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_error_is_set(IntPtr e);
    [DllImport(L, CallingConvention = C)] static extern void dbus_error_free(IntPtr e);
    [DllImport(L, CallingConvention = C)] static extern IntPtr dbus_bus_get_private(int type, IntPtr e);
    [DllImport(L, CallingConvention = C)] static extern void dbus_connection_set_exit_on_disconnect(IntPtr c, uint v);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_connection_get_is_connected(IntPtr c);
    [DllImport(L, CallingConvention = C)] static extern void dbus_connection_close(IntPtr c);
    [DllImport(L, CallingConvention = C)] static extern void dbus_connection_unref(IntPtr c);
    [DllImport(L, CallingConvention = C)] static extern IntPtr dbus_message_new_method_call(byte[] dest, byte[] path, byte[] iface, byte[] method);
    [DllImport(L, CallingConvention = C)] static extern void dbus_message_unref(IntPtr m);
    [DllImport(L, CallingConvention = C)] static extern void dbus_message_iter_init_append(IntPtr m, IntPtr it);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_iter_append_basic(IntPtr it, int type, IntPtr value);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_iter_open_container(IntPtr it, int type, byte[] sig, IntPtr sub);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_iter_close_container(IntPtr it, IntPtr sub);
    [DllImport(L, CallingConvention = C)] static extern IntPtr dbus_connection_send_with_reply_and_block(IntPtr c, IntPtr m, int timeoutMs, IntPtr e);

    static IntPtr conn = IntPtr.Zero;
    public static string LastError = "";

    static byte[] Z(string s)
    {
        if (s == null) s = "";
        return Encoding.UTF8.GetBytes(s.Replace("\0", "") + "\0");
    }

    static IntPtr NewError()
    {
        IntPtr e = Marshal.AllocHGlobal(128);
        dbus_error_init(e);
        return e;
    }

    static string TakeError(IntPtr e)
    {
        string msg = "";
        if (dbus_error_is_set(e) != 0) {
            IntPtr m = Marshal.ReadIntPtr(e, IntPtr.Size);
            msg = m == IntPtr.Zero ? "unknown D-Bus error" : PtrToUtf8(m);
            dbus_error_free(e);
        }
        Marshal.FreeHGlobal(e);
        return msg;
    }

    static string PtrToUtf8(IntPtr p)
    {
        int n = 0;
        while (Marshal.ReadByte(p, n) != 0) n++;
        byte[] b = new byte[n];
        Marshal.Copy(p, b, 0, n);
        return Encoding.UTF8.GetString(b);
    }

    static bool EnsureConnection()
    {
        if (conn != IntPtr.Zero && dbus_connection_get_is_connected(conn) != 0) return true;
        if (conn != IntPtr.Zero) { dbus_connection_close(conn); dbus_connection_unref(conn); conn = IntPtr.Zero; }
        IntPtr e = NewError();
        IntPtr c = dbus_bus_get_private(0 /* DBUS_BUS_SESSION */, e);
        string err = TakeError(e);
        if (c == IntPtr.Zero) { LastError = "connect: " + err; return false; }
        dbus_connection_set_exit_on_disconnect(c, 0); // never kill the host process
        conn = c;
        return true;
    }

    static void AppendString(IntPtr it, string s)
    {
        byte[] b = Z(s);
        IntPtr p = Marshal.AllocHGlobal(b.Length);
        IntPtr pp = Marshal.AllocHGlobal(IntPtr.Size);
        try {
            Marshal.Copy(b, 0, p, b.Length);
            Marshal.WriteIntPtr(pp, p);
            dbus_message_iter_append_basic(it, 's', pp);
        } finally { Marshal.FreeHGlobal(pp); Marshal.FreeHGlobal(p); }
    }

    static void AppendInt(IntPtr it, int type, int v)
    {
        IntPtr p = Marshal.AllocHGlobal(8);
        try { Marshal.WriteInt32(p, v); dbus_message_iter_append_basic(it, type, p); }
        finally { Marshal.FreeHGlobal(p); }
    }

    // org.freedesktop.Notifications.Notify(susssasa{sv}i). Returns false and
    // sets LastError on failure.
    public static bool Notify(string appName, string icon, string summary, string body, int timeoutMs)
    {
        LastError = "";
        if (!EnsureConnection()) return false;
        IntPtr msg = dbus_message_new_method_call(Z("org.freedesktop.Notifications"), Z("/org/freedesktop/Notifications"),
                                                  Z("org.freedesktop.Notifications"), Z("Notify"));
        if (msg == IntPtr.Zero) { LastError = "out of memory"; return false; }
        IntPtr it = Marshal.AllocHGlobal(256), sub = Marshal.AllocHGlobal(256);
        try {
            dbus_message_iter_init_append(msg, it);
            AppendString(it, appName);
            AppendInt(it, 'u', 0);             // replaces_id
            AppendString(it, icon);
            AppendString(it, summary);
            AppendString(it, body);
            dbus_message_iter_open_container(it, 'a', Z("s"), sub);    // actions
            dbus_message_iter_close_container(it, sub);
            dbus_message_iter_open_container(it, 'a', Z("{sv}"), sub); // hints
            dbus_message_iter_close_container(it, sub);
            AppendInt(it, 'i', timeoutMs);
            IntPtr e = NewError();
            IntPtr reply = dbus_connection_send_with_reply_and_block(conn, msg, 5000, e);
            string err = TakeError(e);
            if (reply == IntPtr.Zero) { LastError = "Notify: " + err; return false; }
            dbus_message_unref(reply);
            return true;
        } finally {
            Marshal.FreeHGlobal(sub); Marshal.FreeHGlobal(it);
            dbus_message_unref(msg);
        }
    }
}
'@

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
$listType = [System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]

$listener = [Windows.UI.Notifications.Management.UserNotificationListener]::Current
$access = Await ($listener.RequestAccessAsync()) ([Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus])
if ("$access" -ne 'Allowed') {
    Log "Notification access is '$access'. Allow it in Settings > Privacy & security > Notifications."
    exit 1
}

function Escape-Markup([string]$s) { $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

function Forward($n) {
    $app = try { $n.AppInfo.DisplayInfo.DisplayName } catch { '' }
    if (-not $app) { $app = try { $n.AppInfo.AppUserModelId } catch { '' } }
    if (-not $app) { $app = 'Windows' }
    $texts = @()
    try {
        $b = $n.Notification.Visual.GetBinding([Windows.UI.Notifications.KnownNotificationBindings]::ToastGeneric)
        if ($b) { $texts = @($b.GetTextElements() | ForEach-Object { $_.Text } | Where-Object { $_ }) }
    } catch { }
    $summary = if ($texts.Count -gt 0) { $texts[0] } else { $app }
    $body = if ($texts.Count -gt 1) { Escape-Markup ($texts[1..($texts.Count - 1)] -join "`n") } else { '' }
    if ([FdoNotify]::Notify($app, '', $summary, $body, -1)) {
        Log "forwarded id=$($n.Id) app='$app'"
        return $true
    }
    Log "could not forward id=$($n.Id): $([FdoNotify]::LastError)"
    return $false
}

Log "toast-mirror started (poll $PollMs ms, bus $BusAddress)"
$seen = $null           # ids already handled; $null until the first poll
$maxAge = [TimeSpan]::FromMinutes(2)
while ($true) {
    try {
        $list = Await ($listener.GetNotificationsAsync([Windows.UI.Notifications.NotificationKinds]::Toast)) $listType
    } catch {
        Log "GetNotificationsAsync failed: $($_.Exception.GetBaseException().Message)"
        Start-Sleep -Seconds 5
        continue
    }
    $now = [DateTimeOffset]::Now
    $current = @{}
    foreach ($n in $list) {
        $id = $n.Id
        if ($null -eq $seen) { $current[$id] = $true; continue }   # first poll: skip the backlog
        if ($seen.ContainsKey($id)) { $current[$id] = $true; continue }
        if (($now - $n.CreationTime) -gt $maxAge) { $current[$id] = $true; continue }
        # Retry on the next poll if the bus or plasmashell is not there yet.
        if (Forward $n) { $current[$id] = $true }
    }
    $seen = $current
    Start-Sleep -Milliseconds $PollMs
}
