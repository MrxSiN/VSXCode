# Test-only Win32 driver: finds a process's top-level window and sends it input. Not shipped.
if (-not ('VsxTest.Win32' -as [type])) {
    Add-Type -Namespace VsxTest -Name Win32 -MemberDefinition @'
public delegate bool EnumProc(IntPtr hwnd, IntPtr lparam);
[DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr lparam);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
[DllImport("user32.dll", CharSet = CharSet.Ansi)] public static extern int GetClassNameA(IntPtr hwnd, System.Text.StringBuilder s, int n);
[DllImport("user32.dll", CharSet = CharSet.Ansi)] public static extern int GetWindowTextA(IntPtr hwnd, System.Text.StringBuilder s, int n);
[DllImport("user32.dll")] public static extern bool PostMessageA(IntPtr hwnd, uint msg, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd);
'@
}

function Find-VsxWindow([System.Diagnostics.Process] $Process, [int] $TimeoutMs = 5000) {
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ([DateTime]::UtcNow -lt $deadline) {
        $script:found = [IntPtr]::Zero
        $cb = [VsxTest.Win32+EnumProc] {
            param($h, $l)
            $id = 0
            [void][VsxTest.Win32]::GetWindowThreadProcessId($h, [ref] $id)
            $c = New-Object System.Text.StringBuilder 64
            [void][VsxTest.Win32]::GetClassNameA($h, $c, 64)
            if ($id -eq $Process.Id -and $c.ToString() -eq 'Static') { $script:found = $h; return $false }
            return $true
        }
        [void][VsxTest.Win32]::EnumWindows($cb, [IntPtr]::Zero)
        if ($script:found -ne [IntPtr]::Zero) { return $script:found }
        Start-Sleep -Milliseconds 50
    }
    throw "No VSXCode window for process $($Process.Id)."
}

function Get-VsxTitle([IntPtr] $Hwnd) {
    $t = New-Object System.Text.StringBuilder 512
    [void][VsxTest.Win32]::GetWindowTextA($Hwnd, $t, 512)
    $t.ToString()
}

$WM_KEYDOWN = 0x100; $WM_CHAR = 0x102; $WM_CLOSE = 0x10

function Send-VsxChars([IntPtr] $Hwnd, [string] $Text) {
    foreach ($ch in $Text.ToCharArray()) {
        $code = if ($ch -eq "`n") { 13 } else { [int] $ch }
        [void][VsxTest.Win32]::PostMessageA($Hwnd, $WM_CHAR, [IntPtr] $code, [IntPtr] 1)
    }
}

function Send-VsxKey([IntPtr] $Hwnd, [int] $VirtualKey, [int] $Count = 1) {
    for ($i = 0; $i -lt $Count; $i++) {
        [void][VsxTest.Win32]::PostMessageA($Hwnd, $WM_KEYDOWN, [IntPtr] $VirtualKey, [IntPtr] 1)
    }
}

function Close-VsxWindow([IntPtr] $Hwnd) { [void][VsxTest.Win32]::PostMessageA($Hwnd, $WM_CLOSE, [IntPtr]::Zero, [IntPtr]::Zero) }
