# Read-only Windows PowerShell 5.1 regression test. Execute only the two actual
# validator function bodies, not the installer or uninstall worker entrypoints.
[CmdletBinding()]param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -cne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Use Windows PowerShell 5.1 x64.'}
$pf=[Environment]::GetFolderPath('ProgramFiles')
$knownFile=Join-Path $PSHOME 'powershell.exe'
if(!(Test-Path -LiteralPath $knownFile -PathType Leaf)){throw 'Known test file missing.'}
$missing=Join-Path $pf ('__mr_missing_'+[guid]::NewGuid().ToString('N'))
if(Test-Path -LiteralPath $missing){throw 'Unexpected test path collision.'}
foreach($name in @('MoonRoadRuntimeStage.ps1','MoonRoadUninstallWorker.ps1')){
    $tokens=$null;$errors=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $name),[ref]$tokens,[ref]$errors)
    if($errors.Count){throw ('Source syntax error: '+$name)}
    $defs=@($ast.FindAll({param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Assert-MrNativeProgramFiles'},$true))
    if($defs.Count -ne 1){throw ('Expected one validator: '+$name)}
    $definition=[scriptblock]::Create($defs[0].Extent.Text)
    & {
        . $definition
        Assert-MrNativeProgramFiles $pf
        Write-Host ('PASS: '+$name+' real Program Files and all ancestors')
        try{Assert-MrNativeProgramFiles $knownFile;throw 'Unexpected acceptance of a file.'}catch{if($_.Exception.Message -cne 'Invalid Program Files ancestor.'){throw}}
        Write-Host ('PASS: '+$name+' rejects non-directory')
        try{Assert-MrNativeProgramFiles $missing;throw 'Unexpected acceptance of a missing path.'}catch{if($_.CategoryInfo.Category -ne [System.Management.Automation.ErrorCategory]::ObjectNotFound){throw}}
        Write-Host ('PASS: '+$name+' rejects missing path')
    }
}
Write-Host 'PASS: NATIVE PROGRAM FILES VALIDATORS (read only)'
