[CmdletBinding()]
param(
    [string] $Exe = (Join-Path $PSScriptRoot '..\build\vsxcode.exe'),
    # Optional PNG path: save a screenshot of the editor showing a sample document.
    [string] $Screenshot
)
# Test-only harness (PowerShell drives the native window through posted messages). Exit code = number of failures.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Win32Driver.ps1')
. (Join-Path $PSScriptRoot 'lib\PeImports.ps1')
. (Join-Path $PSScriptRoot 'lib\Screenshot.ps1')

$Exe = (Resolve-Path -LiteralPath $Exe).Path
$script:failures = 0
$script:results = @()
$VK_END = 0x23; $VK_HOME = 0x24; $VK_LEFT = 0x25; $VK_UP = 0x26; $VK_RIGHT = 0x27; $VK_DOWN = 0x28; $VK_DELETE = 0x2E
$CTRL_S = [char] 19
$Ascii = [Text.Encoding]::Latin1

function Check([string] $Name, [bool] $Ok, [string] $Detail = '') {
    $script:results += [pscustomobject] @{ test = $Name; result = $(if ($Ok) { 'PASS' } else { 'FAIL' }); detail = $Detail }
    if (-not $Ok) { $script:failures++ }
    Write-Host ("{0} {1} {2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name, $Detail)
}

function New-Workspace { $d = Join-Path ([IO.Path]::GetTempPath()) ('vsxcode-test-' + [Guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $d | Out-Null; $d }

# Start the editor on $Path (or none), run $Actions with the window handle, wait for input to drain.
function Invoke-Session([string] $Path, [scriptblock] $Actions, [switch] $LeaveOpen) {
    $argList = if ($Path) { @("`"$Path`"") } else { @() }
    $p = if ($argList) { Start-Process $Exe -ArgumentList $argList -PassThru } else { Start-Process $Exe -PassThru }
    $h = Find-VsxWindow $p
    & $Actions $h $p
    Start-Sleep -Milliseconds 300
    if (-not $LeaveOpen) {
        Close-VsxWindow $h
        if (-not $p.WaitForExit(5000)) { $p.Kill(); throw 'Editor did not exit after WM_CLOSE.' }
    }
    $p
}

function Get-Text([string] $Path) { $Ascii.GetString([IO.File]::ReadAllBytes($Path)) }
function Set-Text([string] $Path, [string] $Text) { [IO.File]::WriteAllBytes($Path, $Ascii.GetBytes($Text)) }

$ws = New-Workspace
try {
    # --- Static privacy checks on the shipped image -------------------------------------------------------------
    $dlls = @(Get-PeImportedDlls $Exe | Sort-Object)
    $allowed = @('gdi32.dll', 'kernel32.dll', 'user32.dll')
    Check 'privacy.imports-allowlist' (@($dlls | Where-Object { $_ -notin $allowed }).Count -eq 0) ($dlls -join ',')
    $control = @(Get-PeImportedDlls (Join-Path $env:SystemRoot 'System32\curl.exe'))
    Check 'privacy.scanner-positive-control' ($control -contains 'ws2_32.dll') 'curl.exe imports ws2_32.dll'
    $bytes = $Ascii.GetString([IO.File]::ReadAllBytes($Exe))
    $dynamic = @('LoadLibrary', 'GetProcAddress', 'ws2_32', 'winhttp', 'wininet', 'http://', 'https://') | Where-Object { $bytes.Contains($_) }
    Check 'privacy.no-dynamic-loading-or-urls' ($dynamic.Count -eq 0) ($dynamic -join ',')

    # --- Open, navigate, edit, save ------------------------------------------------------------------------------
    $f = Join-Path $ws 'doc one.txt'
    Set-Text $f "hello`nworld"
    $titles = @{}
    [void](Invoke-Session $f {
        param($h)
        $titles.start = Get-VsxTitle $h
        Send-VsxKey $h $VK_DOWN; Send-VsxKey $h $VK_END; Send-VsxChars $h '!'
        Send-VsxKey $h $VK_UP; Send-VsxKey $h $VK_HOME; Send-VsxChars $h "A`n"
        Start-Sleep -Milliseconds 300; $titles.modified = Get-VsxTitle $h
        Send-VsxChars $h $CTRL_S
        Start-Sleep -Milliseconds 300; $titles.saved = Get-VsxTitle $h
    })
    Check 'editor.open-edit-save' ((Get-Text $f) -ceq "A`nhello`nworld!") (Get-Text $f).Replace("`n", '\n')
    Check 'editor.title-clean-on-open' ($titles.start -eq 'VSXCode') $titles.start
    Check 'editor.title-modified' ($titles.modified -eq 'VSXCode - modified') $titles.modified
    Check 'editor.title-clean-after-save' ($titles.saved -eq 'VSXCode') $titles.saved
    Check 'editor.save-leaves-no-temp' (-not (Test-Path "$f.vsxcode-recovery"))

    # --- Backspace, Delete, Tab, column-preserving Up/Down, CRLF preserved ---------------------------------------
    $g = Join-Path $ws 'crlf.txt'
    Set-Text $g "abcdef`r`nxy`r`nlonger line"
    [void](Invoke-Session $g {
        param($h)
        Send-VsxKey $h $VK_RIGHT 5            # caret after 'e'
        Send-VsxKey $h $VK_DOWN               # line 2 is shorter: caret clamps to the end of 'xy'
        Send-VsxChars $h 'Z'
        Send-VsxKey $h $VK_DOWN               # column 3 of line 3
        Send-VsxChars $h ([char] 8)           # backspace removes 'n'
        Send-VsxKey $h $VK_DELETE             # delete removes 'g'
        Send-VsxKey $h $VK_HOME; Send-VsxChars $h "`t"
        Send-VsxChars $h $CTRL_S
    })
    $want = "abcdef`r`nxyZ`r`n    loer line"
    Check 'editor.keys-and-crlf' ((Get-Text $g) -ceq $want) (Get-Text $g).Replace("`r", '\r').Replace("`n", '\n')

    # --- A missing path opens as a new document and is created on save -------------------------------------------
    $n = Join-Path $ws 'new file.md'
    [void](Invoke-Session $n { param($h) Send-VsxChars $h "# Title`n"; Send-VsxChars $h $CTRL_S })
    Check 'editor.new-file-created' ((Test-Path $n) -and ((Get-Text $n) -ceq "# Title`n"))

    # --- Hot exit: closing with unsaved changes keeps the original and writes a recovery file --------------------
    $r = Join-Path $ws 'unsaved.txt'
    Set-Text $r 'original'
    [void](Invoke-Session $r { param($h) Send-VsxChars $h 'edited ' })
    Check 'safety.original-untouched-on-close' ((Get-Text $r) -ceq 'original')
    Check 'safety.recovery-file-written' ((Test-Path "$r.vsxcode-recovery") -and ((Get-Text "$r.vsxcode-recovery") -ceq 'edited original'))

    # --- Oversized document is read-only: edits and saves are refused, the file is never truncated --------------
    $big = Join-Path $ws 'big.txt'
    $fs = [IO.File]::Create($big); $fs.SetLength(9MB); $fs.Close()
    $before = (Get-FileHash $big).Hash
    $bigTitle = $null
    [void](Invoke-Session $big { param($h) Start-Sleep -Milliseconds 300; $script:bigTitle = Get-VsxTitle $h; Send-VsxChars $h 'x'; Send-VsxChars $h $CTRL_S })
    Check 'safety.oversized-read-only' ($script:bigTitle -like 'VSXCode - read-only*') $script:bigTitle
    Check 'safety.oversized-not-modified' (((Get-FileHash $big).Hash -eq $before) -and -not (Test-Path "$big.vsxcode-recovery"))

    # --- Untitled: no path, Ctrl+S is a no-op, exit is clean ------------------------------------------------------
    $p = Invoke-Session $null { param($h) Send-VsxChars $h 'scratch'; Send-VsxChars $h $CTRL_S }
    Check 'editor.untitled-clean-exit' ($p.ExitCode -eq 0) "exit=$($p.ExitCode)"

    # --- Runtime privacy: no sockets owned by the process during an editing session -------------------------------
    $q = Join-Path $ws 'net.txt'; Set-Text $q 'x'
    $sockets = -1
    $proc = Invoke-Session $q {
        param($h, $p)
        for ($i = 0; $i -lt 20; $i++) {
            Send-VsxChars $h 'typing '; Send-VsxChars $h $CTRL_S; Start-Sleep -Milliseconds 100
            $t = @(Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue).Count
            $u = @(Get-NetUDPEndpoint -OwningProcess $p.Id -ErrorAction SilentlyContinue).Count
            $script:sockets = [Math]::Max($script:sockets, $t + $u)
        }
    }
    Check 'privacy.no-sockets-during-session' ($script:sockets -eq 0) "max sockets seen=$($script:sockets) (socket-table sampling, not packet capture)"
    Check 'editor.exit-code-zero' ($proc.ExitCode -eq 0) "exit=$($proc.ExitCode)"

    if ($Screenshot) {
        $s = Join-Path $ws 'sample.js'
        Set-Text $s "// VSXCode: native editor slice authored as an XAX semantic graph`r`nfunction greet(name) {`r`n    return 'Hello, ' + name;`r`n}`r`n"
        [void](Invoke-Session $s { param($h) Start-Sleep -Milliseconds 400; Save-VsxScreenshot $h $Screenshot })
    }
} finally {
    Get-Process -Name vsxcode -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe } | Stop-Process -Force
    Remove-Item -LiteralPath $ws -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ("{0} passed, {1} failed" -f ($script:results.Count - $script:failures), $script:failures)
$script:results | ConvertTo-Json | Set-Content -LiteralPath (Join-Path ([IO.Path]::GetTempPath()) 'vsxcode-test-results.json')
exit $script:failures
