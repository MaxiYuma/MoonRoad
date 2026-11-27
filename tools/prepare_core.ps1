[CmdletBinding()]
param([switch]$Check, [string]$Archive)
$ErrorActionPreference = 'Stop'
$arguments = @('-3', (Join-Path $PSScriptRoot 'prepare_core.py'))
if ($Check) { $arguments += '--check' }
if ($Archive) { $arguments += @('--archive', $Archive) }
& py @arguments
if ($LASTEXITCODE -ne 0) { throw 'NovaLink core preparation failed.' }
