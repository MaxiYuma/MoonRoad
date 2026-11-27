# Run from project root. Configure the normal Windows UAC prompt; no bypass.
$ErrorActionPreference = 'Stop'
$runner = Join-Path $PSScriptRoot '..\windows\runner'
$cmake = Join-Path $runner 'CMakeLists.txt'
$manifest = Join-Path $runner 'runner.exe.manifest'
if (!(Test-Path -LiteralPath $cmake) -or !(Test-Path -LiteralPath $manifest)) {
    throw 'Runner files not found. No changes made.'
}
$c = [IO.File]::ReadAllText($cmake)
$m = [IO.File]::ReadAllText($manifest)
[xml]$xml = $m
$nodes = @($xml.SelectNodes("//*[local-name()='requestedExecutionLevel']"))
$begin = '# NovaLink UAC begin'
$end = '# NovaLink UAC end'
if ($c.Contains($begin) -or $c.Contains($end)) {
    if ($c.Contains($begin) -and $c.Contains($end)) {
        Write-Host 'NovaLink UAC block already exists. No changes made.'
        return
    }
    throw 'Incomplete NovaLink UAC block. No changes made.'
}
if ($c -match '(?i)MANIFESTUAC') {
    if ($c -match '(?i)MANIFESTUAC:level\s*=\s*[''\"]?requireAdministrator' -and $nodes.Count -eq 0) {
        Write-Host 'requireAdministrator already configured. No changes made.'
        return
    }
    throw 'Existing MANIFESTUAC setting requires manual review. No changes made.'
}
if ($c -notmatch 'add_executable\s*\(\s*\$\{BINARY_NAME\}' -or $c -notmatch 'runner\.exe\.manifest') {
    throw 'Unexpected runner CMake structure. No changes made.'
}
if ($nodes.Count -gt 1) { throw 'Multiple execution levels. No changes made.' }
if ($nodes.Count -eq 1) {
    # Existing explicit manifest: preserve its other content, suppress the
    # linker's default asInvoker fragment instead of adding a conflicting one.
    if ($nodes[0].GetAttribute('uiAccess') -ne 'false') {
        throw 'Unexpected manifest uiAccess. No changes made.'
    }
    $oldLevel = $nodes[0].GetAttribute('level')
    if ($oldLevel -notin @('asInvoker','highestAvailable','requireAdministrator')) {
        throw 'Unexpected manifest execution level. No changes made.'
    }
    $pattern = '(?is)(<(?:(?:[\w.-]+):)?requestedExecutionLevel\b[^>]*?\blevel\s*=\s*["''])' + [regex]::Escape($oldLevel) + '(["''])'
    if ([regex]::Matches($m, $pattern).Count -ne 1) {
        throw 'Cannot safely edit existing execution level. No changes made.'
    }
    $newManifest = [regex]::Replace($m, $pattern, '${1}requireAdministrator${2}')
    [xml]$newXml = $newManifest
    if ($newXml.SelectSingleNode("//*[local-name()='requestedExecutionLevel']").GetAttribute('level') -ne 'requireAdministrator') {
        throw 'Manifest validation failed. No changes made.'
    }
    $option = '  target_link_options(${BINARY_NAME} PRIVATE "/MANIFESTUAC:NO")'
} else {
    $newManifest = $m
    $option = '  target_link_options(${BINARY_NAME} PRIVATE "/MANIFESTUAC:level=''requireAdministrator'' uiAccess=''false''")'
}
$newCmake = $c.TrimEnd() + "`r`n`r`n$begin`r`nif(MSVC)`r`n$option`r`nendif()`r`n$end`r`n"
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$cmakeBackup = "$cmake.novalink-$stamp.bak"
$manifestBackup = "$manifest.novalink-$stamp.bak"
Copy-Item -LiteralPath $cmake -Destination $cmakeBackup
Copy-Item -LiteralPath $manifest -Destination $manifestBackup
$utf8 = [System.Text.UTF8Encoding]::new($false)
try {
    if ($newManifest -cne $m) { [IO.File]::WriteAllText($manifest, $newManifest, $utf8) }
    [IO.File]::WriteAllText($cmake, $newCmake, $utf8)
} catch {
    Copy-Item -LiteralPath $cmakeBackup -Destination $cmake -Force
    Copy-Item -LiteralPath $manifestBackup -Destination $manifest -Force
    throw
}
Write-Host 'UAC configured. Backups saved next to runner files. Rebuild NovaLink.'
