[CmdletBinding()]
param(
    [string] $Exe = (Join-Path $PSScriptRoot '..\build\vsxcode.exe'),
    [int] $Keys = 200,
    [int] $IntervalMs = 25
)
# Keystroke latency as the editor itself records it (VSXCODE_LATENCY_LOG): from taking the key message off the queue
# to the BitBlt of the next frame, timed with QueryPerformanceCounter. Not included: time in the input queue before
# that, and DWM composition and scan-out after it. Keys are posted IntervalMs apart so each gets its own frame.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\tests\lib\Win32Driver.ps1')
$Exe = (Resolve-Path $Exe).Path
$ws = Join-Path ([IO.Path]::GetTempPath()) ("vsxcode-lat-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $ws | Out-Null

function Measure-Scenario([string] $Name, [string] $Text, [scriptblock] $Setup, [int] $SetupKeys, [scriptblock] $Key) {
    $doc = Join-Path $ws "$Name.txt"; [IO.File]::WriteAllText($doc, $Text)
    $log = Join-Path $ws "$Name.lat"
    $env:VSXCODE_LATENCY_LOG = $log
    try { $p = Start-Process $Exe -ArgumentList "`"$doc`"" -PassThru } finally { Remove-Item Env:\VSXCODE_LATENCY_LOG }
    $h = Find-VsxWindow $p
    Start-Sleep -Milliseconds 500
    & $Setup $h; Start-Sleep -Milliseconds 300
    for ($i = 0; $i -lt $Keys; $i++) { & $Key $h $i; Start-Sleep -Milliseconds $IntervalMs }
    Start-Sleep -Milliseconds 500
    Close-VsxWindow $h
    if (-not $p.WaitForExit(30000)) { $p.Kill(); throw "$Name did not exit" }
    $bytes = [IO.File]::ReadAllBytes($log)
    $us = for ($o = 4 * $SetupKeys; $o -lt $bytes.Length; $o += 4) { [BitConverter]::ToUInt32($bytes, $o) }
    $ms = @($us | ForEach-Object { $_ / 1000.0 } | Sort-Object)
    $pick = { param($q) $ms[[Math]::Min($ms.Count - 1, [int][Math]::Ceiling($q * $ms.Count) - 1)] }
    [ordered]@{
        scenario = $Name; documentBytes = $Text.Length; samples = $ms.Count
        medianMs = [Math]::Round((& $pick 0.5), 3); p95Ms = [Math]::Round((& $pick 0.95), 3)
        p99Ms = [Math]::Round((& $pick 0.99), 3); maxMs = [Math]::Round($ms[-1], 3)
    }
}

try {
    $small = (0..99 | ForEach-Object { 'line {0:D3} of a small document for typing latency' -f $_ }) -join "`n"
    $line = 'x' * 79
    $large = ((1..90000) | ForEach-Object { $line }) -join "`n"   # 7.2 MB, under the 8 MiB editable limit
    $none = { param($h) }
    $type = { param($h, $i) Send-VsxChars $h ([string][char](97 + $i % 26)) }
    $results = @(
        Measure-Scenario 'small-type' $small $none 0 $type
        Measure-Scenario 'small-arrow' $small $none 0 { param($h, $i) Send-VsxKey $h $(if ($i % 2) { 0x26 } else { 0x28 }) }
        Measure-Scenario 'large-type-at-start' $large $none 0 $type
        Measure-Scenario 'large-type-at-end' $large { param($h) Send-VsxModKey $h 0x23 1 -Ctrl } 1 $type
        Measure-Scenario 'large-pageup-from-end' $large { param($h) Send-VsxModKey $h 0x23 1 -Ctrl } 1 { param($h, $i) Send-VsxKey $h 0x21 }
    )
    [ordered]@{
        measured = (Get-Date).ToString('yyyy-MM-dd'); keysPerScenario = $Keys; intervalMs = $IntervalMs
        exeSha256 = (Get-FileHash $Exe).Hash; results = $results
    } | ConvertTo-Json -Depth 4
} finally {
    Remove-Item $ws -Recurse -Force -ErrorAction SilentlyContinue
}
