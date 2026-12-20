# Lists the formats currently on the Windows clipboard (for Klipper debugging).
# Usage: take a snip, then run
#   powershell -ExecutionPolicy Bypass -File <repo>\tools\probe-clipboard.ps1
# Output: <repo>\probe-clipboard.log
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class ClipProbe {
    [DllImport("user32.dll", SetLastError=true)] static extern bool OpenClipboard(IntPtr h);
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll")] static extern uint EnumClipboardFormats(uint f);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClipboardFormatName(uint f, StringBuilder sb, int max);
    [DllImport("user32.dll")] static extern IntPtr GetClipboardData(uint f);
    [DllImport("user32.dll")] static extern IntPtr GetClipboardOwner();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("kernel32.dll")] static extern UIntPtr GlobalSize(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalLock(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(IntPtr h);
    public static string Run() {
        var sb = new StringBuilder();
        for (int i = 0; i < 20 && !OpenClipboard(IntPtr.Zero); i++) System.Threading.Thread.Sleep(50);
        try {
            uint pid; GetWindowThreadProcessId(GetClipboardOwner(), out pid);
            string owner = "?";
            try { owner = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; } catch {}
            sb.AppendLine("owner: " + owner + " (pid " + pid + ")");
            uint f = 0;
            while ((f = EnumClipboardFormats(f)) != 0) {
                var name = new StringBuilder(256);
                string n = GetClipboardFormatName(f, name, 256) > 0 ? name.ToString() : "(standard)";
                string extra = "";
                IntPtr h = GetClipboardData(f);
                if (h != IntPtr.Zero && f >= 0xC000) {
                    ulong size = GlobalSize(h).ToUInt64();
                    extra = " size=" + size;
                    if (size >= 4 && size <= 16) {
                        IntPtr p = GlobalLock(h);
                        if (p != IntPtr.Zero) { extra += " dword=" + Marshal.ReadInt32(p); GlobalUnlock(h); }
                    }
                } else if (h == IntPtr.Zero) {
                    extra = " (no data)";
                }
                sb.AppendLine(String.Format("{0,6} {1}{2}", f, n, extra));
            }
        } finally { CloseClipboard(); }
        return sb.ToString();
    }
}
'@
$log = Join-Path (Split-Path -Parent $PSScriptRoot) 'probe-clipboard.log'
$text = "--- " + (Get-Date -Format s) + "`r`n" + [ClipProbe]::Run()
Add-Content -Path $log -Value $text -Encoding UTF8
Write-Output $text
