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

if (-not ('VsxTest.Modifiers2' -as [type])) {
    # Shift and Ctrl are read with GetKeyState, which posted messages cannot fake. Attaching to the editor's input queue
    # lets the test set them in its keyboard state while the posted keys are processed.
    Add-Type -Namespace VsxTest -Name Modifiers2 -MemberDefinition @'
[DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool attach);
[DllImport("user32.dll")] static extern bool GetKeyboardState(byte[] s);
[DllImport("user32.dll")] static extern bool SetKeyboardState(byte[] s);
[DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
[DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
[DllImport("user32.dll")] static extern bool PostMessageA(IntPtr h, uint m, IntPtr w, IntPtr l);
public static bool Post(IntPtr hwnd, uint msg, int w, int count, int waitMs, bool shift, bool ctrl, bool alt) {
    // Let input posted earlier be processed first: the modifier state set below applies to every message the editor
    // reads while it is set, not only to the ones posted here.
    System.Threading.Thread.Sleep(200);
    uint target = GetWindowThreadProcessId(hwnd, IntPtr.Zero), me = GetCurrentThreadId();
    if (!AttachThreadInput(me, target, true)) return false;
    try {
        var s = new byte[256]; GetKeyboardState(s);
        if (shift) { s[0x10] = 0x80; s[0xA0] = 0x80; }
        if (ctrl) { s[0x11] = 0x80; s[0xA2] = 0x80; }
        if (alt) { s[0x12] = 0x80; s[0xA4] = 0x80; }
        SetKeyboardState(s);
        for (int i = 0; i < count; i++) PostMessageA(hwnd, msg, (IntPtr)w, (IntPtr)1);
        System.Threading.Thread.Sleep(waitMs);
        s[0x10] = 0; s[0xA0] = 0; s[0x11] = 0; s[0xA2] = 0; s[0x12] = 0; s[0xA4] = 0; SetKeyboardState(s);
        return true;
    } finally { AttachThreadInput(me, target, false); }
}
'@
}

function Send-VsxModKey([IntPtr] $Hwnd, [int] $VirtualKey, [int] $Count = 1, [switch] $Shift, [switch] $Ctrl, [switch] $Alt) {
    if (-not [VsxTest.Modifiers2]::Post($Hwnd, $WM_KEYDOWN, $VirtualKey, $Count, 300, $Shift, $Ctrl, $Alt)) { throw 'AttachThreadInput failed.' }
}

function Send-VsxShiftKey([IntPtr] $Hwnd, [int] $VirtualKey, [int] $Count = 1) { Send-VsxModKey $Hwnd $VirtualKey $Count -Shift }

function Send-VsxCtrlChar([IntPtr] $Hwnd, [int] $Code) {
    if (-not [VsxTest.Modifiers2]::Post($Hwnd, $WM_CHAR, $Code, 1, 300, $false, $true, $false)) { throw 'AttachThreadInput failed.' }
}

function Send-VsxShiftChar([IntPtr] $Hwnd, [int] $Code) {
    if (-not [VsxTest.Modifiers2]::Post($Hwnd, $WM_CHAR, $Code, 1, 300, $true, $false, $false)) { throw 'AttachThreadInput failed.' }
}

# Left-button press (optionally with MK_SHIFT), drag and release at client coordinates.
function Send-VsxMouse([IntPtr] $Hwnd, [string] $Kind, [int] $X, [int] $Y, [switch] $Shift) {
    $msg = @{ down = 0x201; move = 0x200; up = 0x202 }[$Kind]
    $wp = @{ down = 1; move = 1; up = 0 }[$Kind] + $(if ($Shift) { 4 } else { 0 })
    [void][VsxTest.Win32]::PostMessageA($Hwnd, $msg, [IntPtr] $wp, [IntPtr] (($Y -shl 16) -bor $X))
}

# Alt+letter arrives as WM_SYSCHAR; posting it directly avoids holding Alt.
function Send-VsxSysChar([IntPtr] $Hwnd, [char] $Char) {
    [void][VsxTest.Win32]::PostMessageA($Hwnd, 0x106, [IntPtr][int] $Char, [IntPtr] 0x20000001)
}
