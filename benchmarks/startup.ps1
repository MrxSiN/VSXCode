[CmdletBinding()]
param(
    [string] $Exe = (Join-Path $PSScriptRoot '..\build\vsxcode.exe'),
    [int] $Runs = 30
)
# Baseline: wall time from process creation until its top-level window exists, and idle process memory.
# Window existence is not first painted frame; polling granularity is about 1 ms. Results are for this build only.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\tests\lib\Win32Driver.ps1')
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$doc = Join-Path ([IO.Path]::GetTempPath()) ('vsxcode-bench-' + [Guid]::NewGuid().ToString('N') + '.txt')
[IO.File]::WriteAllText($doc, ("The quick brown fox jumps over the lazy dog.`n" * 2000))
$samples = @()
try {
    for ($i = 0; $i -lt $Runs + 3; $i++) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $p = Start-Process $Exe -ArgumentList "`"$doc`"" -PassThru
        $script:found = [IntPtr]::Zero
        while ($script:found -eq [IntPtr]::Zero -and $sw.ElapsedMilliseconds -lt 10000) {
            $cb = [VsxTest.Win32+EnumProc] { param($h, $l) $id = 0; [void][VsxTest.Win32]::GetWindowThreadProcessId($h, [ref] $id); if ($id -eq $p.Id) { $c = New-Object Text.StringBuilder 16; [void][VsxTest.Win32]::GetClassNameA($h, $c, 16); if ($c.ToString() -eq 'Static') { $script:found = $h; return $false } }; $true }
            [void][VsxTest.Win32]::EnumWindows($cb, [IntPtr]::Zero)
        }
        $ms = $sw.Elapsed.TotalMilliseconds
        Start-Sleep -Milliseconds 500
        $p.Refresh()
        $row = [pscustomobject] @{ run = $i; windowMs = [Math]::Round($ms, 2); privateMiB = [Math]::Round($p.PrivateMemorySize64 / 1MB, 2); workingSetMiB = [Math]::Round($p.WorkingSet64 / 1MB, 2) }
        Close-VsxWindow $script:found
        [void]$p.WaitForExit(5000)
        if ($i -ge 3) { $samples += $row }   # first three runs are warm-up
    }
} finally { Remove-Item -LiteralPath $doc -ErrorAction SilentlyContinue }

function Pct($xs, $q) { $s = @($xs | Sort-Object); $s[[Math]::Min($s.Count - 1, [Math]::Floor($q * ($s.Count - 1)))] }
$w = $samples.windowMs; $m = $samples.privateMiB; $ws = $samples.workingSetMiB
[pscustomobject] @{
    runs = $samples.Count
    windowMsMedian = Pct $w 0.5; windowMsP95 = Pct $w 0.95; windowMsMin = ($w | Measure-Object -Minimum).Minimum; windowMsMax = ($w | Measure-Object -Maximum).Maximum
    privateMiBMedian = Pct $m 0.5; workingSetMiBMedian = Pct $ws 0.5
    samples = $samples
} | ConvertTo-Json -Depth 4
