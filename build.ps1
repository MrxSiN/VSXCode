[CmdletBinding()]
param(
    # Location of an XAX checkout at the pinned commit. Default: a sibling folder named XAX.
    [string] $XaxRoot = (Join-Path $PSScriptRoot '..\XAX')
)

$ErrorActionPreference = 'Stop'
$pin = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'xax-toolchain.json') -Raw | ConvertFrom-Json
$toolchain = (Resolve-Path -LiteralPath $XaxRoot).Path
$compiler = Join-Path $toolchain $pin.windowsSeedPath
$output = Join-Path $PSScriptRoot 'build'

if ((Get-FileHash -LiteralPath $compiler -Algorithm SHA256).Hash -ne $pin.windowsSeedSha256) {
    throw "Expected the XAX Windows seed from release $($pin.windowsSeedRelease) ($($pin.windowsSeedSha256))."
}

function Invoke-Xax([string[]] $Arguments) {
    & $compiler @Arguments
    if ($LASTEXITCODE -ne 0) { throw "xaxc $($Arguments[0]) exited with status $LASTEXITCODE." }
}

$scratch = Join-Path ([IO.Path]::GetTempPath()) ('vsxcode-build-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    # Replay the semantic transaction batch on the pinned base request, verify, then resolve and build.
    Invoke-Xax @('edit', (Join-Path $toolchain $pin.windowsBaseRequest), (Join-Path $PSScriptRoot 'src/vsxcode.batch'), "$scratch/graph.xax")
    Invoke-Xax @('verify', "$scratch/graph.xax", "$scratch/verify.record")
    Invoke-Xax @('resolve', "$scratch/graph.xax", "$scratch/snapshot.xax")
    New-Item -ItemType Directory -Path $output -Force | Out-Null
    Invoke-Xax @('build', "$scratch/snapshot.xax", (Join-Path $output 'vsxcode.exe'), (Join-Path $output 'vsxcode.provenance'))
    Copy-Item -LiteralPath "$scratch/graph.xax" -Destination (Join-Path $output 'vsxcode.xax') -Force
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
Get-Item (Join-Path $output 'vsxcode.exe') | Select-Object Name, Length
