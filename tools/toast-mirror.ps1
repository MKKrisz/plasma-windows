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
# Each popup carries the app's logo (cached as PNG under
# %LOCALAPPDATA%\plasma\toast-icons). Clicking a popup opens the app through
# shell:AppsFolder\<AppUserModelId> and removes the toast from the Windows
# notification center. (The toast's own click target, e.g. a specific mail,
# is not reachable from a listener, so the app opens at its default view.)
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
using System.Collections.Generic;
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
    [DllImport(L, CallingConvention = C)] static extern void dbus_bus_add_match(IntPtr c, byte[] rule, IntPtr e);
    [DllImport(L, CallingConvention = C)] static extern void dbus_connection_set_exit_on_disconnect(IntPtr c, uint v);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_connection_get_is_connected(IntPtr c);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_connection_read_write(IntPtr c, int timeoutMs);
    [DllImport(L, CallingConvention = C)] static extern IntPtr dbus_connection_pop_message(IntPtr c);
    [DllImport(L, CallingConvention = C)] static extern void dbus_connection_close(IntPtr c);
    [DllImport(L, CallingConvention = C)] static extern void dbus_connection_unref(IntPtr c);
    [DllImport(L, CallingConvention = C)] static extern IntPtr dbus_message_new_method_call(byte[] dest, byte[] path, byte[] iface, byte[] method);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_is_signal(IntPtr m, byte[] iface, byte[] name);
    [DllImport(L, CallingConvention = C)] static extern void dbus_message_unref(IntPtr m);
    [DllImport(L, CallingConvention = C)] static extern void dbus_message_iter_init_append(IntPtr m, IntPtr it);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_iter_init(IntPtr m, IntPtr it);
    [DllImport(L, CallingConvention = C)] static extern int dbus_message_iter_get_arg_type(IntPtr it);
    [DllImport(L, CallingConvention = C)] static extern void dbus_message_iter_get_basic(IntPtr it, IntPtr value);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_iter_next(IntPtr it);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_iter_append_basic(IntPtr it, int type, IntPtr value);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_iter_open_container(IntPtr it, int type, byte[] sig, IntPtr sub);
    [DllImport(L, CallingConvention = C)] static extern uint dbus_message_iter_close_container(IntPtr it, IntPtr sub);
    [DllImport(L, CallingConvention = C)] static extern IntPtr dbus_connection_send_with_reply_and_block(IntPtr c, IntPtr m, int timeoutMs, IntPtr e);

    const string Iface = "org.freedesktop.Notifications";
    const int IterSize = 256; // DBusMessageIter is ~72 bytes on x64; leave room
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
        e = NewError();
        dbus_bus_add_match(c, Z("type='signal',interface='" + Iface + "',member='ActionInvoked'"), e);
        err = TakeError(e);
        if (err.Length > 0) LastError = "add_match: " + err;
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

    // a{sv} with string values only.
    static void AppendStringHints(IntPtr it, string[] keyValues)
    {
        IntPtr arr = Marshal.AllocHGlobal(IterSize), entry = Marshal.AllocHGlobal(IterSize), variant = Marshal.AllocHGlobal(IterSize);
        try {
            dbus_message_iter_open_container(it, 'a', Z("{sv}"), arr);
            for (int i = 0; i + 1 < keyValues.Length; i += 2) {
                if (string.IsNullOrEmpty(keyValues[i + 1])) continue;
                dbus_message_iter_open_container(arr, 'e', null, entry);
                AppendString(entry, keyValues[i]);
                dbus_message_iter_open_container(entry, 'v', Z("s"), variant);
                AppendString(variant, keyValues[i + 1]);
                dbus_message_iter_close_container(entry, variant);
                dbus_message_iter_close_container(arr, entry);
            }
            dbus_message_iter_close_container(it, arr);
        } finally { Marshal.FreeHGlobal(variant); Marshal.FreeHGlobal(entry); Marshal.FreeHGlobal(arr); }
    }

    // org.freedesktop.Notifications.Notify(susssasa{sv}i) with a "default"
    // action, so the popup is clickable. Returns the notification id, or 0
    // and sets LastError on failure.
    public static uint Notify(string appName, string appIcon, string summary, string body, string imagePath, int timeoutMs)
    {
        LastError = "";
        if (!EnsureConnection()) return 0;
        IntPtr msg = dbus_message_new_method_call(Z(Iface), Z("/org/freedesktop/Notifications"), Z(Iface), Z("Notify"));
        if (msg == IntPtr.Zero) { LastError = "out of memory"; return 0; }
        IntPtr it = Marshal.AllocHGlobal(IterSize), sub = Marshal.AllocHGlobal(IterSize), val = Marshal.AllocHGlobal(8);
        try {
            dbus_message_iter_init_append(msg, it);
            AppendString(it, appName);
            AppendInt(it, 'u', 0);             // replaces_id
            AppendString(it, appIcon);
            AppendString(it, summary);
            AppendString(it, body);
            dbus_message_iter_open_container(it, 'a', Z("s"), sub);    // actions
            AppendString(sub, "default");
            AppendString(sub, "Open");
            dbus_message_iter_close_container(it, sub);
            AppendStringHints(it, new string[] { "image-path", imagePath });
            AppendInt(it, 'i', timeoutMs);
            IntPtr e = NewError();
            IntPtr reply = dbus_connection_send_with_reply_and_block(conn, msg, 5000, e);
            string err = TakeError(e);
            if (reply == IntPtr.Zero) { LastError = "Notify: " + err; return 0; }
            uint id = 0;
            if (dbus_message_iter_init(reply, it) != 0 && dbus_message_iter_get_arg_type(it) == 'u') {
                dbus_message_iter_get_basic(it, val);
                id = (uint)Marshal.ReadInt32(val);
            }
            dbus_message_unref(reply);
            if (id == 0) LastError = "Notify: no id in reply";
            return id;
        } finally {
            Marshal.FreeHGlobal(val); Marshal.FreeHGlobal(sub); Marshal.FreeHGlobal(it);
            dbus_message_unref(msg);
        }
    }

    // Ids of notifications whose default action (a click) was invoked since
    // the last call. Never blocks.
    public static uint[] TakeActivated()
    {
        List<uint> ids = new List<uint>();
        if (conn == IntPtr.Zero || dbus_connection_get_is_connected(conn) == 0) return ids.ToArray();
        dbus_connection_read_write(conn, 0);
        IntPtr it = Marshal.AllocHGlobal(IterSize), val = Marshal.AllocHGlobal(16);
        try {
            IntPtr m;
            while ((m = dbus_connection_pop_message(conn)) != IntPtr.Zero) {
                if (dbus_message_is_signal(m, Z(Iface), Z("ActionInvoked")) != 0
                    && dbus_message_iter_init(m, it) != 0 && dbus_message_iter_get_arg_type(it) == 'u') {
                    dbus_message_iter_get_basic(it, val);
                    uint id = (uint)Marshal.ReadInt32(val);
                    if (dbus_message_iter_next(it) != 0 && dbus_message_iter_get_arg_type(it) == 's') {
                        dbus_message_iter_get_basic(it, val);
                        if (PtrToUtf8(Marshal.ReadIntPtr(val)) == "default") ids.Add(id);
                    }
                }
                dbus_message_unref(m);
            }
        } finally { Marshal.FreeHGlobal(val); Marshal.FreeHGlobal(it); }
        return ids.ToArray();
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
try { $null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime] } catch { }
$listType = [System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]

$listener = [Windows.UI.Notifications.Management.UserNotificationListener]::Current
$access = Await ($listener.RequestAccessAsync()) ([Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus])
if ("$access" -ne 'Allowed') {
    Log "Notification access is '$access'. Allow it in Settings > Privacy & security > Notifications."
    exit 1
}

function Escape-Markup([string]$s) { $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;') }

# App logo -> PNG file, cached per AppUserModelId. Returns a file:/// URL or ''.
$iconDir = Join-Path $env:LOCALAPPDATA 'plasma\toast-icons'
if (-not (Test-Path $iconDir)) { $null = New-Item -ItemType Directory $iconDir }
$iconCache = @{}
function Get-AppIcon($n, [string]$aumid) {
    if (-not $aumid) { return '' }
    if ($iconCache.ContainsKey($aumid)) { return $iconCache[$aumid] }
    $safe = ($aumid -replace '[^A-Za-z0-9._-]', '_')
    if ($safe.Length -gt 120) { $safe = $safe.Substring(0, 120) }
    $file = Join-Path $iconDir "$safe-256.png"   # largest logo asset; Plasma scales it down
    $url = ''
    try {
        if (-not (Test-Path $file) -or ((Get-Date) - (Get-Item $file).LastWriteTime).TotalDays -gt 7) {
            $ref = $n.AppInfo.DisplayInfo.GetLogo((New-Object Windows.Foundation.Size(256, 256)))
            $ras = Await ($ref.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
            $in = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($ras)
            $outStream = [System.IO.File]::Create($file)
            try { $in.CopyTo($outStream) } finally { $outStream.Dispose(); $in.Dispose() }
        }
        if ((Get-Item $file).Length -gt 0) { $url = ([Uri]$file).AbsoluteUri }
    } catch {
        Log "no logo for '$aumid': $($_.Exception.GetBaseException().Message)"
    }
    $iconCache[$aumid] = $url
    return $url
}

# Plasma notification id -> @{ WinId; Aumid } for click handling.
$mirrored = @{}

function Forward($n) {
    $aumid = try { $n.AppInfo.AppUserModelId } catch { '' }
    $app = try { $n.AppInfo.DisplayInfo.DisplayName } catch { '' }
    if (-not $app) { $app = $aumid }
    if (-not $app) { $app = 'Windows' }
    $texts = @()
    try {
        $b = $n.Notification.Visual.GetBinding([Windows.UI.Notifications.KnownNotificationBindings]::ToastGeneric)
        if ($b) { $texts = @($b.GetTextElements() | ForEach-Object { $_.Text } | Where-Object { $_ }) }
    } catch { }
    $summary = if ($texts.Count -gt 0) { $texts[0] } else { $app }
    $body = if ($texts.Count -gt 1) { Escape-Markup ($texts[1..($texts.Count - 1)] -join "`n") } else { '' }
    $icon = Get-AppIcon $n $aumid
    # With image-path set, Plasma uses app_icon for the small header icon.
    $plasmaId = [FdoNotify]::Notify($app, $icon, $summary, $body, $icon, -1)
    if ($plasmaId -ne 0) {
        $mirrored[$plasmaId] = @{ WinId = $n.Id; Aumid = $aumid }
        Log "forwarded id=$($n.Id) as $plasmaId app='$app'"
        return $true
    }
    Log "could not forward id=$($n.Id): $([FdoNotify]::LastError)"
    return $false
}

function Open-Activated {
    foreach ($plasmaId in [FdoNotify]::TakeActivated()) {
        $entry = $mirrored[$plasmaId]
        if (-not $entry) { continue }
        $mirrored.Remove($plasmaId)
        $aumid = $entry.Aumid
        if ($aumid -and -not $aumid.StartsWith('Windows.SystemToast.')) {
            try {
                Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$aumid"
                Log "opened '$aumid' for click on $plasmaId"
            } catch { Log "could not open '$aumid': $($_.Exception.GetBaseException().Message)" }
        }
        try { $listener.RemoveNotification($entry.WinId) } catch { }
    }
}

Log "toast-mirror started (poll $PollMs ms, bus $BusAddress)"
$seen = $null           # ids already handled; $null until the first poll
$maxAge = [TimeSpan]::FromMinutes(2)
$tick = 0
while ($true) {
    # Clicks are checked every 250 ms so opening an app feels immediate;
    # the notification center is polled every $PollMs.
    Open-Activated
    if ($tick -gt 0) { $tick -= 250; Start-Sleep -Milliseconds 250; continue }
    $tick = $PollMs
    try {
        $list = Await ($listener.GetNotificationsAsync([Windows.UI.Notifications.NotificationKinds]::Toast)) $listType
    } catch {
        Log "GetNotificationsAsync failed: $($_.Exception.GetBaseException().Message)"
        $tick = 5000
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
    # Forget click targets of toasts that left the Windows notification center.
    foreach ($k in @($mirrored.Keys)) { if (-not $current.ContainsKey($mirrored[$k].WinId)) { $mirrored.Remove($k) } }
}
