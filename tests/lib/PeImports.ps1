# Test-only: list the DLLs a PE32+ image imports, read straight from its import directory. Not shipped.
function Get-PeImportedDlls([string] $Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    $pe = [BitConverter]::ToInt32($b, 0x3c)
    if ([BitConverter]::ToUInt32($b, $pe) -ne 0x4550) { throw "$Path is not a PE image." }
    $sections = [BitConverter]::ToUInt16($b, $pe + 6)
    $optSize = [BitConverter]::ToUInt16($b, $pe + 20)
    $opt = $pe + 24
    if ([BitConverter]::ToUInt16($b, $opt) -ne 0x20b) { throw "$Path is not PE32+." }
    $importRva = [BitConverter]::ToUInt32($b, $opt + 112 + 8)   # data directory 1
    $secTable = $opt + $optSize
    function ToOffset([uint32] $rva) {
        for ($i = 0; $i -lt $sections; $i++) {
            $s = $secTable + 40 * $i
            $va = [BitConverter]::ToUInt32($b, $s + 12); $size = [BitConverter]::ToUInt32($b, $s + 8)
            $raw = [BitConverter]::ToUInt32($b, $s + 20)
            if ($rva -ge $va -and $rva -lt $va + [Math]::Max($size, [BitConverter]::ToUInt32($b, $s + 16))) { return $raw + ($rva - $va) }
        }
        throw "RVA $rva is outside every section."
    }
    if ($importRva -eq 0) { return @() }
    $d = ToOffset $importRva
    $names = @()
    while ($true) {
        $nameRva = [BitConverter]::ToUInt32($b, $d + 12)
        if ($nameRva -eq 0) { break }
        $n = ToOffset $nameRva; $e = $n
        while ($b[$e] -ne 0) { $e++ }
        $names += [Text.Encoding]::ASCII.GetString($b, $n, $e - $n).ToLowerInvariant()
        $d += 20
    }
    $names
}
