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

    # --- Text engine: undo stops, redo ---------------------------------------------------------------------------
    $CTRL_A = [char] 1; $CTRL_C = [char] 3; $CTRL_V = [char] 22; $CTRL_X = [char] 24; $CTRL_Y = [char] 25; $CTRL_Z = [char] 26
    $u = Join-Path $ws 'undo.txt'; Set-Text $u ''
    [void](Invoke-Session $u { param($h) Send-VsxChars $h 'abc def'; Send-VsxChars $h "$CTRL_Z$CTRL_Z$CTRL_Y"; Send-VsxChars $h $CTRL_S })
    Check 'engine.undo-redo-typing' ((Get-Text $u) -ceq 'abc ') (Get-Text $u)

    $u2 = Join-Path $ws 'undo2.txt'; Set-Text $u2 "keep`nthis"
    [void](Invoke-Session $u2 { param($h) Send-VsxChars $h "${CTRL_A}X"; Send-VsxChars $h $CTRL_Z; Send-VsxChars $h $CTRL_S })
    Check 'engine.replace-selection-and-undo' ((Get-Text $u2) -ceq "keep`nthis") (Get-Text $u2).Replace("`n", '\n')

    $u3 = Join-Path $ws 'undo3.txt'; Set-Text $u3 'ab'
    [void](Invoke-Session $u3 { param($h) Send-VsxKey $h $VK_END; Send-VsxChars $h ([char] 8); Send-VsxChars $h $CTRL_Z; Send-VsxShiftChar $h 26; Send-VsxChars $h $CTRL_S })
    Check 'engine.undo-backspace-and-shift-redo' ((Get-Text $u3) -ceq 'a') (Get-Text $u3)

    # --- Save point: undo back to the saved text is clean; closing then leaves no recovery file ---------------------
    $sp = Join-Path $ws 'savepoint.txt'; Set-Text $sp 'abc'
    $t = @{}
    [void](Invoke-Session $sp {
        param($h)
        Send-VsxChars $h 'x'; Send-VsxChars $h $CTRL_Z; Start-Sleep -Milliseconds 300; $t.undone = Get-VsxTitle $h
        Send-VsxChars $h $CTRL_Y; Start-Sleep -Milliseconds 300; $t.redone = Get-VsxTitle $h
        Send-VsxChars $h $CTRL_S; Send-VsxChars $h $CTRL_Z; Start-Sleep -Milliseconds 300; $t.afterSaveUndo = Get-VsxTitle $h
        Send-VsxChars $h $CTRL_Y; Start-Sleep -Milliseconds 300; $t.afterSaveRedo = Get-VsxTitle $h
    })
    Check 'engine.save-point-undo-clean' (($t.undone -eq 'VSXCode') -and ($t.redone -eq 'VSXCode - modified')) "$($t.undone) | $($t.redone)"
    Check 'engine.save-point-after-save' (($t.afterSaveUndo -eq 'VSXCode - modified') -and ($t.afterSaveRedo -eq 'VSXCode')) "$($t.afterSaveUndo) | $($t.afterSaveRedo)"
    Check 'engine.save-point-no-recovery' ((Get-Text $sp) -ceq 'xabc' -and -not (Test-Path "$sp.vsxcode-recovery")) (Get-Text $sp)

    # --- Selection: Shift+arrows, sticky column, mouse ------------------------------------------------------------
    $s1 = Join-Path $ws 'sel.txt'; Set-Text $s1 'hello world'
    [void](Invoke-Session $s1 { param($h) Send-VsxShiftKey $h $VK_RIGHT 5; Send-VsxChars $h 'X'; Send-VsxChars $h $CTRL_S })
    Check 'engine.shift-arrow-selection' ((Get-Text $s1) -ceq 'X world') (Get-Text $s1)

    $s2 = Join-Path $ws 'sticky.txt'; Set-Text $s2 "abcdef`nxy`nabcdef"
    [void](Invoke-Session $s2 { param($h) Send-VsxKey $h $VK_RIGHT 5; Send-VsxKey $h $VK_DOWN 2; Send-VsxChars $h 'Z'; Send-VsxChars $h $CTRL_S })
    Check 'engine.sticky-column' ((Get-Text $s2) -ceq "abcdef`nxy`nabcdeZf") (Get-Text $s2).Replace("`n", '\n')

    $s3 = Join-Path $ws 'mouse.txt'; Set-Text $s3 "first line`nsecond"
    [void](Invoke-Session $s3 {
        param($h)
        Start-Sleep -Milliseconds 200
        Send-VsxMouse $h down 1 1; Send-VsxMouse $h up 1 1
        Send-VsxMouse $h down 3000 1 -Shift; Send-VsxMouse $h up 3000 1
        Send-VsxChars $h 'Z'; Send-VsxChars $h $CTRL_S
    })
    Check 'engine.mouse-click-shift-click' ((Get-Text $s3) -ceq "Z`nsecond") (Get-Text $s3).Replace("`n", '\n')

    $s4 = Join-Path $ws 'drag.txt'; Set-Text $s4 'drag me please'
    [void](Invoke-Session $s4 {
        param($h)
        Start-Sleep -Milliseconds 200
        Send-VsxMouse $h down 3000 1; Send-VsxMouse $h move 1 1; Send-VsxMouse $h up 1 1
        Send-VsxChars $h ([char] 8); Send-VsxChars $h $CTRL_S
    })
    Check 'engine.mouse-drag-select' ((Get-Text $s4) -ceq '') "[$(Get-Text $s4)]"

    # --- Navigation: word-wise, document start and end, pages, double-click -----------------------------------------
    $VK_PGUP = 0x21; $VK_PGDN = 0x22
    $w1 = Join-Path $ws 'wordright.txt'; Set-Text $w1 'foo.bar baz'
    [void](Invoke-Session $w1 { param($h) Send-VsxModKey $h $VK_RIGHT 3 -Ctrl; Send-VsxChars $h 'X'; Send-VsxModKey $h $VK_RIGHT 1 -Ctrl; Send-VsxChars $h 'Y'; Send-VsxChars $h $CTRL_S })
    Check 'nav.ctrl-right-word-ends' ((Get-Text $w1) -ceq 'foo.barX bazY') (Get-Text $w1)

    $w2 = Join-Path $ws 'wordleft.txt'; Set-Text $w2 "alpha beta`ngamma"
    [void](Invoke-Session $w2 {
        param($h)
        Send-VsxModKey $h $VK_END 1 -Ctrl; Send-VsxModKey $h $VK_LEFT 2 -Ctrl
        Send-VsxModKey $h $VK_LEFT 1 -Ctrl -Shift; Send-VsxChars $h 'Z'; Send-VsxChars $h $CTRL_S
    })
    Check 'nav.ctrl-left-and-shift-select-word' ((Get-Text $w2) -ceq "alpha Z`ngamma") (Get-Text $w2).Replace("`n", '\n')

    $w3 = Join-Path $ws 'docends.txt'; Set-Text $w3 "a`nb"
    [void](Invoke-Session $w3 { param($h) Send-VsxModKey $h $VK_END 1 -Ctrl; Send-VsxChars $h 'E'; Send-VsxModKey $h $VK_HOME 1 -Ctrl; Send-VsxChars $h 'H'; Send-VsxChars $h $CTRL_S })
    Check 'nav.ctrl-home-end' ((Get-Text $w3) -ceq "Ha`nbE") (Get-Text $w3).Replace("`n", '\n')

    $pg = Join-Path $ws 'pages.txt'; Set-Text $pg ((0..199 | ForEach-Object { 'L{0:D3}' -f $_ }) -join "`n")
    [void](Invoke-Session $pg { param($h) Start-Sleep -Milliseconds 200; Send-VsxKey $h $VK_PGDN; Send-VsxChars $h '#'; Send-VsxKey $h $VK_PGUP; Send-VsxChars $h '@'; Send-VsxChars $h $CTRL_S })
    $pgLines = (Get-Text $pg) -split "`n"
    $hashLine = [array]::FindIndex($pgLines, [Predicate[string]] { param($l) $l.StartsWith('#') })
    Check 'nav.page-down-up' (($hashLine -ge 10) -and ($hashLine -lt 199) -and ($pgLines[0] -ceq 'L@000')) "page=$hashLine first=$($pgLines[0])"

    # Line cache: positions found backward from the cache, and after an edit above it, must match a plain model.
    $rows = $hashLine
    $lc = Join-Path $ws 'linecache.txt'; Set-Text $lc ((0..299 | ForEach-Object { 'L{0:D3}' -f $_ }) -join "`n")
    [void](Invoke-Session $lc {
        param($h)
        $pause = { Start-Sleep -Milliseconds 150 }
        & $pause; Send-VsxModKey $h $VK_END 1 -Ctrl; & $pause
        Send-VsxMouse $h down 1 1; Send-VsxMouse $h up 1 1; & $pause; Send-VsxChars $h 'A'; & $pause
        Send-VsxModKey $h $VK_HOME 1 -Ctrl; & $pause; Send-VsxChars $h "`n`n"; & $pause
        Send-VsxKey $h $VK_PGDN; & $pause; Send-VsxKey $h $VK_PGDN; & $pause; Send-VsxChars $h 'B'; & $pause
        Send-VsxModKey $h $VK_END 1 -Ctrl; & $pause; Send-VsxKey $h $VK_PGUP; & $pause; Send-VsxChars $h 'C'; & $pause
        Send-VsxChars $h $CTRL_S
    })
    $model = [Collections.Generic.List[string]] @(0..299 | ForEach-Object { 'L{0:D3}' -f $_ })
    $model[300 - $rows] = 'A' + $model[300 - $rows]
    $model.InsertRange(0, [string[]] @('', ''))
    $model[2 + 2 * $rows] = 'B' + $model[2 + 2 * $rows]
    $cLine = 301 - $rows; $model[$cLine] = $model[$cLine].Insert([Math]::Min(4, $model[$cLine].Length), 'C')
    $lcOk = (Get-Text $lc) -ceq ($model -join "`n")
    $lcDiff = if ($lcOk) { "rows=$rows" } else { $got = (Get-Text $lc) -split "`n"; "rows=$rows first difference at line " + [array]::FindIndex([int[]] (0..([Math]::Max($got.Count, $model.Count) - 1)), [Predicate[int]] { param($i) $got[$i] -cne $model[$i] }) }
    Check 'nav.line-cache-consistency' $lcOk $lcDiff

    $dc = Join-Path $ws 'dblclick.txt'; Set-Text $dc 'hello world'
    [void](Invoke-Session $dc { param($h) Start-Sleep -Milliseconds 200; Send-VsxMouse $h down 71 5; Send-VsxMouse $h up 71 5; Send-VsxMouse $h down 71 5; Send-VsxMouse $h up 71 5; Send-VsxChars $h 'Z'; Send-VsxChars $h $CTRL_S })
    Check 'nav.double-click-selects-word' ((Get-Text $dc) -ceq 'hello Z') (Get-Text $dc)

    # --- Word deletion and triple-click ------------------------------------------------------------------------
    $wd1 = Join-Path $ws 'wordbs.txt'; Set-Text $wd1 'foo bar baz'
    [void](Invoke-Session $wd1 { param($h) Send-VsxKey $h $VK_END; Send-VsxChars $h ([string][char] 127); Send-VsxChars $h ([string][char] 127); Send-VsxChars $h $CTRL_S })
    Check 'edit.ctrl-backspace-deletes-word' ((Get-Text $wd1) -ceq 'foo ') "[$(Get-Text $wd1)]"

    $wd2 = Join-Path $ws 'worddel.txt'; Set-Text $wd2 'foo bar baz'
    $wdMid = @{}
    [void](Invoke-Session $wd2 {
        param($h)
        Send-VsxModKey $h $VK_DELETE 1 -Ctrl; Send-VsxModKey $h $VK_DELETE 1 -Ctrl; Send-VsxChars $h $CTRL_S; Start-Sleep -Milliseconds 200
        $wdMid.text = Get-Text $wd2
        Send-VsxChars $h $CTRL_Z; Send-VsxChars $h $CTRL_S
    })
    Check 'edit.ctrl-delete-deletes-word' ($wdMid.text -ceq ' baz') "[$($wdMid.text)]"
    Check 'edit.undo-word-delete' ((Get-Text $wd2) -ceq ' bar baz') "[$(Get-Text $wd2)]"

    $tc = Join-Path $ws 'triple.txt'; Set-Text $tc "first line`nsecond"
    [void](Invoke-Session $tc { param($h) Start-Sleep -Milliseconds 200; 1..3 | ForEach-Object { Send-VsxMouse $h down 20 5; Send-VsxMouse $h up 20 5 }; Send-VsxChars $h 'Z'; Send-VsxChars $h $CTRL_S })
    Check 'nav.triple-click-selects-line' ((Get-Text $tc) -ceq 'Zsecond') (Get-Text $tc).Replace("`n", '\n')

    $qc = Join-Path $ws 'quad.txt'; Set-Text $qc 'hello world'
    [void](Invoke-Session $qc { param($h) Start-Sleep -Milliseconds 200; 1..4 | ForEach-Object { Send-VsxMouse $h down 71 5; Send-VsxMouse $h up 71 5 }; Send-VsxChars $h 'Q'; Send-VsxChars $h $CTRL_S })
    Check 'nav.fourth-click-places-caret' (((Get-Text $qc) -replace 'Q', '') -ceq 'hello world' -and (Get-Text $qc).Contains('Q')) (Get-Text $qc)

    # --- Find bar: incremental, case-insensitive, wrapping; Esc leaves the match selected ----------------------------
    $CTRL_F = [string][char] 6; $ESC = [string][char] 27; $VK_F3 = 0x72
    $findText = 'alpha beta alpha gamma ALPHA'
    function Invoke-Find([string] $Name, [scriptblock] $Steps) {
        $path = Join-Path $ws "$Name.txt"; Set-Text $path $findText
        [void](Invoke-Session $path { param($h) & $Steps $h; Send-VsxChars $h 'X'; Send-VsxChars $h $CTRL_S })
        Get-Text $path
    }
    $r = Invoke-Find 'find-next' { param($h) Send-VsxChars $h "${CTRL_F}alpha`n$ESC" }
    Check 'find.incremental-then-next' ($r -ceq 'alpha beta X gamma ALPHA') $r
    $r = Invoke-Find 'find-case' { param($h) Send-VsxChars $h "${CTRL_F}alpha`n`n$ESC" }
    Check 'find.case-insensitive' ($r -ceq 'alpha beta alpha gamma X') $r
    $r = Invoke-Find 'find-wrap' { param($h) Send-VsxChars $h "${CTRL_F}alpha`n`n`n$ESC" }
    Check 'find.wraps-to-start' ($r -ceq 'X beta alpha gamma ALPHA') $r
    $r = Invoke-Find 'find-prev' { param($h) Send-VsxChars $h "${CTRL_F}alpha"; Send-VsxShiftChar $h 13; Send-VsxChars $h $ESC }
    Check 'find.shift-enter-previous-wraps' ($r -ceq 'alpha beta alpha gamma X') $r
    $r = Invoke-Find 'find-backspace' { param($h) Send-VsxChars $h "${CTRL_F}betx"; Send-VsxChars $h ([string][char] 8); Send-VsxChars $h $ESC }
    Check 'find.backspace-edits-query' ($r -ceq 'alpha Xa alpha gamma ALPHA') $r
    $r = Invoke-Find 'find-none' { param($h) Send-VsxChars $h "${CTRL_F}zzz$ESC" }
    Check 'find.no-match-keeps-caret' ($r -ceq 'Xalpha beta alpha gamma ALPHA') $r
    $r = Invoke-Find 'find-seed' { param($h) Send-VsxModKey $h $VK_RIGHT 4 -Shift; Send-VsxChars $h "$CTRL_F$ESC"; Send-VsxKey $h $VK_F3 }
    Check 'find.seed-from-selection-and-f3' ($r -ceq 'alpha beta Xa gamma ALPHA') $r
    $r = Invoke-Find 'find-keys-ignored' { param($h) Send-VsxChars $h "${CTRL_F}gamma"; Send-VsxKey $h $VK_DELETE; Send-VsxKey $h $VK_LEFT; Send-VsxChars $h $ESC }
    Check 'find.document-keys-ignored-while-open' ($r -ceq 'alpha beta alpha X ALPHA') $r

    # --- Replace: Ctrl+H (WM_CHAR 8 with Ctrl held), Tab between fields, Enter one, Ctrl+Alt+Enter all -------------
    $TAB = [string][char] 9; $VK_RETURN = 0x0D
    $r = Invoke-Find 'replace-one' { param($h) Send-VsxChars $h "${CTRL_F}alpha$TAB"; Send-VsxCtrlChar $h 8; Send-VsxChars $h "Z`n$ESC" }
    Check 'replace.enter-replaces-current-and-moves' ($r -ceq 'Z beta X gamma ALPHA') $r
    $r = Invoke-Find 'replace-ctrl-h' { param($h) Send-VsxCtrlChar $h 8; Send-VsxChars $h "alpha${TAB}Q`n`n$ESC" }
    Check 'replace.ctrl-h-tab-and-twice' ($r -ceq 'Q beta Q gamma X') $r
    $r = Invoke-Find 'replace-all' { param($h) Send-VsxCtrlChar $h 8; Send-VsxChars $h "alpha${TAB}omega"; Send-VsxModKey $h $VK_RETURN 1 -Ctrl -Alt; Send-VsxChars $h $ESC }
    Check 'replace.ctrl-alt-enter-replaces-all' ($r -ceq 'omega beta omega gamma omegaX') $r
    $r = Invoke-Find 'replace-all-undo' { param($h) Send-VsxCtrlChar $h 8; Send-VsxChars $h "alpha${TAB}omega"; Send-VsxModKey $h $VK_RETURN 1 -Ctrl -Alt; Send-VsxChars $h "$ESC$CTRL_Z" }
    Check 'replace.replace-all-is-one-undo' ($r -ceq 'X beta alpha gamma ALPHA') $r
    $r = Invoke-Find 'replace-backspace' { param($h) Send-VsxCtrlChar $h 8; Send-VsxChars $h "beta${TAB}xy"; Send-VsxChars $h ([string][char] 8); Send-VsxChars $h "`n$ESC" }
    Check 'replace.backspace-edits-replacement' ($r -ceq 'alpha xX alpha gamma ALPHA') $r
    $r = Invoke-Find 'replace-backspace-not-ctrl-h' { param($h) Send-VsxChars $h "${CTRL_F}alpz"; Send-VsxChars $h ([string][char] 8); Send-VsxChars $h "h$ESC" }
    Check 'replace.plain-backspace-is-not-ctrl-h' ($r -ceq 'Xa beta alpha gamma ALPHA') $r

    # --- Find toggles: Alt+C match case, Alt+W whole word ------------------------------------------------------------
    $r = Invoke-Find 'find-match-case' { param($h) Send-VsxChars $h "${CTRL_F}ALPHA"; Send-VsxSysChar $h 'c'; Send-VsxChars $h $ESC }
    Check 'find.alt-c-match-case' ($r -ceq 'alpha beta alpha gamma X') $r
    $r = Invoke-Find 'find-match-case-off' { param($h) Send-VsxChars $h "${CTRL_F}ALPHA"; Send-VsxSysChar $h 'c'; Send-VsxSysChar $h 'C'; Send-VsxChars $h "`n$ESC" }
    Check 'find.alt-c-toggles-back' ($r -ceq 'X beta alpha gamma ALPHA') $r
    $wwText = 'cat concatenate cat.x catalog'
    $ww = Join-Path $ws 'whole-word.txt'; Set-Text $ww $wwText
    [void](Invoke-Session $ww { param($h) Send-VsxChars $h "${CTRL_F}cat"; Send-VsxSysChar $h 'w'; Send-VsxChars $h "`n$ESC"; Send-VsxChars $h 'X'; Send-VsxChars $h $CTRL_S })
    Check 'find.alt-w-whole-word' ((Get-Text $ww) -ceq 'cat concatenate X.x catalog') (Get-Text $ww)
    $ww2 = Join-Path $ws 'whole-word-all.txt'; Set-Text $ww2 $wwText
    [void](Invoke-Session $ww2 { param($h) Send-VsxCtrlChar $h 8; Send-VsxChars $h "cat"; Send-VsxSysChar $h 'w'; Send-VsxChars $h "${TAB}dog"; Send-VsxModKey $h $VK_RETURN 1 -Ctrl -Alt; Send-VsxChars $h $ESC; Send-VsxChars $h $CTRL_S })
    Check 'replace.whole-word-replace-all' ((Get-Text $ww2) -ceq 'dog concatenate dog.x catalog') (Get-Text $ww2)
    $r = Invoke-Find 'replace-match-case-all' { param($h) Send-VsxCtrlChar $h 8; Send-VsxChars $h "alpha"; Send-VsxSysChar $h 'c'; Send-VsxChars $h "${TAB}z"; Send-VsxModKey $h $VK_RETURN 1 -Ctrl -Alt; Send-VsxChars $h $ESC }
    Check 'replace.match-case-replace-all' ($r -ceq 'z beta zX gamma ALPHA') $r

    # --- Clipboard (the user's clipboard text is saved and restored) ---------------------------------------------
    $savedClip = Get-Clipboard -Raw
    try {
        $c1 = Join-Path $ws 'copy.txt'; Set-Text $c1 "one`r`ntwo"
        Set-Clipboard -Value 'sentinel'
        [void](Invoke-Session $c1 { param($h) Send-VsxChars $h "$CTRL_A$CTRL_C"; Start-Sleep -Milliseconds 200 })
        Check 'engine.copy-uses-document-eol' ((Get-Clipboard -Raw) -ceq "one`r`ntwo") ((Get-Clipboard -Raw) -replace "`r", '\r' -replace "`n", '\n')

        $c2 = Join-Path $ws 'paste.txt'; Set-Text $c2 "x`n"
        Set-Clipboard -Value "a`r`nb"
        [void](Invoke-Session $c2 { param($h) Send-VsxKey $h $VK_END; Send-VsxChars $h $CTRL_V; Send-VsxChars $h $CTRL_S })
        Check 'engine.paste-normalizes-eol' ((Get-Text $c2) -ceq "xa`nb`n") (Get-Text $c2).Replace("`n", '\n')

        $c3 = Join-Path $ws 'cut.txt'; Set-Text $c3 'cut all of this'
        [void](Invoke-Session $c3 { param($h) Send-VsxChars $h "$CTRL_A$CTRL_X"; Send-VsxChars $h $CTRL_S; Start-Sleep -Milliseconds 200 })
        Check 'engine.cut' (((Get-Text $c3) -ceq '') -and ((Get-Clipboard -Raw) -ceq 'cut all of this')) "[$(Get-Text $c3)] clip=[$(Get-Clipboard -Raw)]"

        $c4 = Join-Path $ws 'pasteundo.txt'; Set-Text $c4 'base'
        Set-Clipboard -Value 'PASTED'
        [void](Invoke-Session $c4 { param($h) Send-VsxChars $h "$CTRL_V$CTRL_Z"; Send-VsxChars $h $CTRL_S })
        Check 'engine.undo-paste' ((Get-Text $c4) -ceq 'base') (Get-Text $c4)

        # Empty selection: copy and cut take the whole line, and pasting it inserts above the caret's line (VS Code).
        $l1 = Join-Path $ws 'linecopy.txt'; Set-Text $l1 "one`ntwo`n"
        [void](Invoke-Session $l1 { param($h) Send-VsxKey $h $VK_RIGHT; Send-VsxChars $h $CTRL_C; Send-VsxKey $h $VK_DOWN; Send-VsxChars $h $CTRL_V; Send-VsxChars $h $CTRL_S; Start-Sleep -Milliseconds 200 })
        Check 'engine.line-copy-paste' (((Get-Text $l1) -ceq "one`none`ntwo`n") -and ((Get-Clipboard -Raw) -ceq "one`n")) (Get-Text $l1).Replace("`n", '\n')

        $l2 = Join-Path $ws 'linecut.txt'; Set-Text $l2 "a`nb`nc"
        [void](Invoke-Session $l2 { param($h) Send-VsxChars $h $CTRL_X; Send-VsxKey $h $VK_DOWN; Send-VsxChars $h $CTRL_V; Send-VsxChars $h $CTRL_S })
        Check 'engine.line-cut-paste' ((Get-Text $l2) -ceq "b`na`nc") (Get-Text $l2).Replace("`n", '\n')

        $l3 = Join-Path $ws 'lastcut.txt'; Set-Text $l3 "a`nb"
        [void](Invoke-Session $l3 { param($h) Send-VsxKey $h $VK_DOWN; Send-VsxChars $h $CTRL_X; Send-VsxChars $h $CTRL_S })
        Check 'engine.line-cut-last-line' ((Get-Text $l3) -ceq 'a') (Get-Text $l3).Replace("`n", '\n')

        $l4 = Join-Path $ws 'notline.txt'; Set-Text $l4 "xy`n"
        Set-Clipboard -Value "Q`r`n"
        [void](Invoke-Session $l4 { param($h) Send-VsxKey $h $VK_RIGHT; Send-VsxChars $h $CTRL_V; Send-VsxChars $h $CTRL_S })
        Check 'engine.foreign-text-pastes-at-caret' ((Get-Text $l4) -ceq "xQ`ny`n") (Get-Text $l4).Replace("`n", '\n')
    } finally {
        if ($null -ne $savedClip) { Set-Clipboard -Value $savedClip }
    }

    # --- Latency recording: written only when VSXCODE_LATENCY_LOG names a file -------------------------------------
    $lt = Join-Path $ws 'latency.txt'; Set-Text $lt 'abc'
    $latLog = Join-Path $ws 'latency.lat'
    $env:VSXCODE_LATENCY_LOG = $latLog
    try { [void](Invoke-Session $lt { param($h) foreach ($c in 'xyz'.ToCharArray()) { Send-VsxChars $h ([string] $c); Start-Sleep -Milliseconds 100 } }) }
    finally { Remove-Item Env:\VSXCODE_LATENCY_LOG }
    $latBytes = if (Test-Path $latLog) { (Get-Item $latLog).Length } else { -1 }
    Check 'perf.latency-log-opt-in' ($latBytes -eq 12) "bytes=$latBytes (3 keys x 4)"
    $lt2 = Join-Path $ws 'nolatency.txt'; Set-Text $lt2 'abc'
    [void](Invoke-Session $lt2 { param($h) Send-VsxChars $h 'xyz' })
    Check 'perf.no-latency-log-by-default' (@(Get-ChildItem $ws -Filter '*.lat').Count -eq 1) ((Get-ChildItem $ws -Filter '*.lat').Name -join ',')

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
