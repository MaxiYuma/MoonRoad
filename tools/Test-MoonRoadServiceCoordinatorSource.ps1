# Non-elevated source gate for MR-06C6E.7B2. No service or registry writes.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
function Require([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
try {
    $repo=Split-Path -Parent $PSScriptRoot
    $iss=Join-Path $repo 'installer\MoonRoad.ServiceCoordinatorCheck.iss'
    $text=[IO.File]::ReadAllText($iss)
    $sources=[ordered]@{
        ReviewedTrialHash='Invoke-MoonRoadServiceCoordinatorTrial.ps1'
        JournalHash='MoonRoadServiceTrialJournal.psm1'
        ParticipantHash='Install-MoonRoadServiceParticipant.ps1'
    }
    foreach($name in $sources.Keys){
        $m=[regex]::Match($text,('(?m)^#define '+$name+' "([0-9a-f]{64})"\r?$'))
        Require $m.Success ('Embedded hash missing: '+$name)
        $path=Join-Path $PSScriptRoot $sources[$name]
        Require ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ieq $m.Groups[1].Value) ('Embedded source hash differs: '+$path)
    }
    foreach($name in @('Invoke-MoonRoadServiceCoordinatorTrial.ps1','MoonRoadServiceTrialJournal.psm1','Start-MoonRoadServiceCoordinatorCheck.ps1','Install-MoonRoadServiceParticipant.ps1')){
        $tokens=$null;$errors=$null
        $null=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $name),[ref]$tokens,[ref]$errors)
        if(@($errors).Count -gt 0){throw ('Parser rejected '+$name+': '+(($errors | ForEach-Object Message) -join '; '))}
    }
    $lines=$text -split '\r?\n'
    $capture=$false;$found=$false;$chunks=[Collections.Generic.List[string]]::new()
    foreach($line in $lines){
        if($line -match '^\s*Result := .* -Command .*& \{ .* \+\s*$'){
            Require (!$capture -and !$found) 'Multiple inline bootstrap starts.';$capture=$true;continue
        }
        if(!$capture){continue}
        if($line -match "^\s*'\} ' \+ PsQuote\(TempRoot\)"){$capture=$false;$found=$true;continue}
        $m=[regex]::Match($line,"^\s*'(.*)'\s*\+\s*$")
        Require $m.Success 'Unexpected Pascal bootstrap literal.'
        $chunks.Add($m.Groups[1].Value.Replace("''","'"))
    }
    Require ($found -and !$capture -and $chunks.Count -gt 0) 'Inline bootstrap not found.'
    $bootstrap=$chunks -join ''
    Require ($bootstrap.StartsWith('param(') -and $bootstrap.Contains('exit $result;') -and !$bootstrap.Contains('"')) 'Unexpected bootstrap shape.'
    $tokens=$null;$errors=$null
    $null=[System.Management.Automation.Language.Parser]::ParseInput($bootstrap,[ref]$tokens,[ref]$errors)
    if(@($errors).Count -gt 0){throw ('Inline bootstrap parse failed: '+(($errors | ForEach-Object Message) -join '; '))}
    Write-Output 'PASS: MR-06C6E.7B2 SOURCE HASHES AND POWERSHELL SYNTAX'
    exit 0
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}
