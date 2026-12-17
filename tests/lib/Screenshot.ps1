# Test-only: capture a top-level window's on-screen pixels to a PNG. Not shipped.
Add-Type -AssemblyName System.Drawing
if (-not ('VsxTest.Shot' -as [type])) {
    Add-Type -Namespace VsxTest -Name Shot -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
'@
}

function Save-VsxScreenshot([IntPtr] $Hwnd, [string] $Path) {
    # HWND_TOPMOST then HWND_NOTOPMOST raises the window without needing foreground rights.
    [void][VsxTest.Shot]::SetWindowPos($Hwnd, [IntPtr] -1, 0, 0, 0, 0, 0x3)
    [void][VsxTest.Shot]::SetWindowPos($Hwnd, [IntPtr] -2, 0, 0, 0, 0, 0x3)
    Start-Sleep -Milliseconds 500
    $r = New-Object VsxTest.Shot+RECT
    [void][VsxTest.Shot]::GetWindowRect($Hwnd, [ref] $r)
    $bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($r.L, $r.T, 0, 0, $bmp.Size)
    $bmp.Save($Path)
    $g.Dispose(); $bmp.Dispose()
}
