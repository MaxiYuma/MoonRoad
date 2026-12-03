# MR-06C6E.7B2 developer-only: normal-user side of the reversible service check.
[CmdletBinding()]
param([switch]$RejectNewAudit, [switch]$UiProtocol)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
# The Flutter wrapper consumes UTF-8 stdout/stderr. Keep the console-only
# developer invocation on its original encoding.
if($UiProtocol){[Console]::OutputEncoding=[System.Text.UTF8Encoding]::new($false)}
function Require([bool]$Condition,[string]$Message){if(!$Condition){throw $Message}}
function Read-PipeByte($Pipe,[int]$TimeoutMs){
    $buf=New-Object byte[] 1
    $ar=$Pipe.BeginRead($buf,0,1,$null,$null)
    try{
        Require ($ar.AsyncWaitHandle.WaitOne($TimeoutMs)) 'Timed out waiting for the elevated worker.'
        Require ($Pipe.EndRead($ar) -eq 1) 'Elevated worker closed its channel.'
        return [int]$buf[0]
    }finally{$ar.AsyncWaitHandle.Close()}
}
function Emit-Phase([int]$Phase){if($UiProtocol){Write-Output ('MRUI S '+$Phase)}}
function Is-UacCancelled($Exception){
    while($null -ne $Exception){
        if($Exception -is [System.ComponentModel.Win32Exception] -and $Exception.NativeErrorCode -eq 1223){return $true}
        $Exception=$Exception.InnerException
    }
    return $false
}
$pipe=$null;$setup=$null;$failure=$null;$auditPassed=$false;$workerExit=-1;$uacCancelled=$false;$requestingUac=$false
try{
    Emit-Phase 1
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    Require (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Run this script in a NORMAL terminal.'
    Require ([Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop') 'Use 64-bit Windows PowerShell 5.1.'
    $root=Split-Path -Parent $PSScriptRoot
    $worker=Join-Path $PSScriptRoot 'Invoke-MoonRoadAutoTrial.ps1'
    $exe=Join-Path $root 'build\mr06c6e7b2\MoonRoad-ServiceCoordinatorCheck-0.9.10-x64.exe'
    $bundle=Join-Path $root 'build\windows\x64\runner\Release'
    $bridge=Join-Path $bundle 'MoonRoad.Service.DesktopBridge.exe'
    $ps=Join-Path $PSHOME 'powershell.exe'
    foreach($path in @($worker,$exe,$bridge)){Require (Test-Path -LiteralPath $path -PathType Leaf) ('Missing file: '+$path)}
    $hash=(Get-FileHash -LiteralPath $bridge -Algorithm SHA256).Hash
    & $ps -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $worker -Mode LegacyClientAudit
    Require ($LASTEXITCODE -eq 0) 'Legacy normal-user audit failed; trial not started.'
    $id=[Guid]::NewGuid().ToString('N')
    Write-Host 'MR-06C6E.7B2: confirm UAC to authorize a reversible developer trial.'
    Emit-Phase 2
    # Start-Process can discard the native Win32Exception when wrapping a
    # ShellExecute failure. Use .NET directly so ERROR_CANCELLED (1223)
    # survives in the exception chain, independently of Windows language.
    $startInfo=[System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName=$exe
    $startInfo.WorkingDirectory=Split-Path -Parent $exe
    $startInfo.UseShellExecute=$true
    $startInfo.Verb='runas'
    # All arguments here are fixed ASCII tokens, a GUID and a SHA256 hash.
    $startInfo.Arguments=@('/VERYSILENT','/SUPPRESSMSGBOXES','/NOCANCEL','/NORESTART',('/MRCHECK='+$(if($RejectNewAudit){'rejecttrial'}else{'autotrial'})),('/MRPIPE='+$id),('/MRBRIDGEHASH='+$hash)) -join ' '
    $requestingUac=$true
    $setup=[System.Diagnostics.Process]::Start($startInfo)
    $requestingUac=$false
    Require ($null -ne $setup) 'Elevation did not return a process handle.'
    Emit-Phase 3
    $rights=[IO.Pipes.PipeAccessRights]::ReadWrite -bor [IO.Pipes.PipeAccessRights]::Synchronize
    $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',('MoonRoad.MR06C6E7B2.'+$id),$rights,[IO.Pipes.PipeOptions]::Asynchronous,[Security.Principal.TokenImpersonationLevel]::Identification,[IO.HandleInheritability]::None)
    $deadline=[DateTime]::UtcNow.AddSeconds(180)
    while(!$pipe.IsConnected){
        Require (!$setup.HasExited) 'Setup exited before audit channel became ready.'
        Require ([DateTime]::UtcNow -lt $deadline) 'Audit channel connection timeout.'
        try{$pipe.Connect(1000)}catch [TimeoutException]{}
    }
    $pipe.WriteByte(72);$pipe.Flush()
    Write-Host 'MR-06C6E.7B2: waiting for the temporary MoonRoad service.'
    Require ((Read-PipeByte $pipe 420000) -eq 82) 'Unexpected audit channel message.'
    Emit-Phase 4
    & $ps -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $worker -Mode ClientAudit -Bundle $bundle -BridgeHash $hash
    $auditPassed=($LASTEXITCODE -eq 0)
    if($auditPassed -and !$RejectNewAudit){$pipe.WriteByte(80)}else{$pipe.WriteByte(70)}
    $pipe.Flush()
    Emit-Phase 5
    Write-Host 'MR-06C6E.7B2: waiting for rollback.'
}catch{$failure=$_.Exception.Message; $uacCancelled=($requestingUac -and (Is-UacCancelled $_.Exception))}finally{
    # Closing the connection causes an unsuccessful acknowledgement, not a commit.
    if($null -ne $pipe){$pipe.Dispose()}
    # Never kill an elevated transaction on timeout or local audit failure.
    if($null -ne $setup){$setup.WaitForExit();$workerExit=$setup.ExitCode;$setup.Dispose()}
}
Write-Host "Installer ExitCode: $workerExit"
# The machine-readable exit code is independent of the UI protocol.
# Only a native ERROR_CANCELLED while starting the elevated process qualifies.
if($uacCancelled){
    if($UiProtocol){Write-Output 'MRUI CANCEL UAC'}
    Write-Output 'CANCEL: MR-06C6E.7B2 UAC declined before elevated worker started'
    exit 20
}
if($null -ne $failure){Write-Error ('MR-06C6E.7B2: '+$failure) -ErrorAction Continue;exit 1}
if(!$auditPassed -or $workerExit -ne 0){Write-Error 'MR-06C6E.7B2 trial did not complete successfully. Check service state and installer log.' -ErrorAction Continue;exit 1}
if($true){
    $old=Get-Service -Name 'NovaLink.Service' -ErrorAction SilentlyContinue
    $new=Get-Service -Name 'MoonRoad.Service' -ErrorAction SilentlyContinue
    if($null -eq $old -or $old.Status -ne 'Running' -or $null -ne $new){Write-Error 'Unexpected post-trial service state.' -ErrorAction Continue;exit 1}
    if($UiProtocol){Write-Output 'MRUI DONE'}
}
Write-Output 'PASS: MR-06C6E.7B2 NORMAL-USER SERVICE COORDINATOR TRIAL'
exit 0
