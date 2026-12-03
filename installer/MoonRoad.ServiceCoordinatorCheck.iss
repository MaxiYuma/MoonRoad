; MR-06C6E.7B2 developer checkpoint. Embedded, elevated, reversible service trial.
; No product installation, data migration, permanent registration or commit.
#define AppRoot AddBackslash(SourcePath) + ".."
#define ReleaseDir AppRoot + "\build\windows\x64\runner\Release"
#define ServiceHash GetSHA256OfFile(ReleaseDir + "\service\MoonRoad.Service.exe")
#define BridgeHash GetSHA256OfFile(ReleaseDir + "\MoonRoad.Service.DesktopBridge.exe")
#define ReviewedTrialHash "c195b2bdeec7f142b56c0106160050d9ce19514818d780aa97b64c0bf5b5ed3c"
#define JournalHash "5efeb12a926d41f87b3bfb6d3a8556f996e9eb5e12aca6568d081a75a6781fc6"
#define ParticipantHash "fe9b778c054d54f9f3d49e7777839757ccea48f025bf40bc66c1fcdbc18c52cb"
#define XrayHash "1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185"
#define WintunHash "e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce"
[Setup]
AppId=MoonRoad.MR06C6E7B2.ServiceCheck
AppName=MoonRoad Service Coordinator Check
AppVersion=0.9.10
AppPublisher=MoonRoad
CreateAppDir=no
Uninstallable=no
CreateUninstallRegKey=no
DisableProgramGroupPage=yes
UsePreviousAppDir=no
PrivilegesRequired=admin
SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0
OutputDir={#AppRoot}\build\mr06c6e7b2
OutputBaseFilename=MoonRoad-ServiceCoordinatorCheck-0.9.10-x64
SetupIconFile={#AppRoot}\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
SetupLogging=yes
CloseApplications=no
RestartApplications=no
AllowCancelDuringInstall=no
SetupMutex=MoonRoad.MR06C3.ServiceCheck
[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"
[Files]
Source: "{#AppRoot}\tools\MoonRoadServiceTrialJournal.psm1"; Flags: dontcopy
Source: "{#AppRoot}\tools\Install-MoonRoadServiceParticipant.ps1"; Flags: dontcopy
Source: "{#AppRoot}\tools\Invoke-MoonRoadServiceCoordinatorTrial.ps1"; Flags: dontcopy
Source: "{#ReleaseDir}\service\MoonRoad.Service.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\xray.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\wintun.dll"; Flags: dontcopy
Source: "{#ReleaseDir}\MoonRoad.Service.DesktopBridge.exe"; Flags: dontcopy
[Code]
var
  CheckMode, PipeId: String;
  Attempted, PreflightPass, TrialPass, RecoverPass, StagingPass, OutputError: Boolean;

function ValidPipeId(const S: String): Boolean;
var I: Integer;
begin
  Result := Length(S) = 32;
  for I := 1 to Length(S) do
    if Pos(S[I], '0123456789abcdef') = 0 then Result := False;
end;

function InitializeSetup(): Boolean;
begin
  CheckMode := Lowercase(ExpandConstant('{param:MRCHECK|}'));
  PipeId := ExpandConstant('{param:MRPIPE|}');
  Result := IsAdmin and ((CheckMode = 'preflight') or (CheckMode = 'recover') or
    (((CheckMode = 'autotrial') or (CheckMode = 'rejecttrial')) and (Length(PipeId) = 32) and
     (CompareText(ExpandConstant('{param:MRBRIDGEHASH|}'), '{#BridgeHash}') = 0)));
  if (CheckMode = 'autotrial') or (CheckMode = 'rejecttrial') then
    Result := Result and ValidPipeId(PipeId)
  else
    PipeId := '';
end;

procedure CheckHash(const Path, Expected: String);
begin
  if CompareText(GetSHA256OfFile(Path), Expected) <> 0 then
    RaiseException('MR-06C6E.7B2: embedded file hash mismatch: ' + ExtractFileName(Path));
end;

procedure StageFile(const FileName, Expected: String);
begin
  ExtractTemporaryFile(FileName);
  CheckHash(ExpandConstant('{tmp}') + '\' + FileName, Expected);
end;

procedure StagePayload();
begin
  StageFile('Invoke-MoonRoadServiceCoordinatorTrial.ps1', '{#ReviewedTrialHash}');
  StageFile('MoonRoadServiceTrialJournal.psm1', '{#JournalHash}');
  StageFile('Install-MoonRoadServiceParticipant.ps1', '{#ParticipantHash}');
  StageFile('MoonRoad.Service.exe', '{#ServiceHash}');
  StageFile('xray.exe', '{#XrayHash}');
  StageFile('wintun.dll', '{#WintunHash}');
  StageFile('MoonRoad.Service.DesktopBridge.exe', '{#BridgeHash}');
  Log('PASS: MR-06C6E.7B2 EMBEDDED SCRIPT AND PAYLOAD HASHES');
end;

function PsQuote(const S: String): String;
var Q: String;
begin
  Q := S;
  StringChangeEx(Q, #39, #39 + #39, True);
  Result := #39 + Q + #39;
end;

function ProtectedParams(const TempRoot, RunMode: String): String;
begin
  Result := '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "& { ' +
    'param($source,$runMode,$pipeId,$serviceHash,$bridgeHash,$workerHash,$participantHash,$journalHash,$xrayHash,$wintunHash); ' +
    '$ErrorActionPreference=''Stop''; Set-StrictMode -Version Latest; ' +
    '$env:PSModulePath=$PSHOME+''\Modules;''+(Join-Path ([Environment]::GetFolderPath(''ProgramFiles'')) ''WindowsPowerShell\Modules''); ' +
    '$env:PATH=[Environment]::SystemDirectory+'';''+[Environment]::GetFolderPath(''Windows''); ' +
    '$root=$null; $result=1; ' +
    'function Check([bool]$ok,[string]$message){if(!$ok){throw $message}}; ' +
    'function HashBytes([byte[]]$bytes){$sha=[Security.Cryptography.SHA256]::Create();try{return [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace(''-'','''')}finally{$sha.Dispose()}}; ' +
    'function NewDir([string]$path){Check (!(Test-Path -LiteralPath $path)) ''Protected staging destination exists.'';$a=[Security.AccessControl.DirectorySecurity]::new();$a.SetSecurityDescriptorSddlForm(''O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'');[void][IO.Directory]::CreateDirectory($path,$a)}; ' +
    'function NewFile([string]$path,[byte[]]$bytes){$a=[Security.AccessControl.FileSecurity]::new();$a.SetSecurityDescriptorSddlForm(''O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)'');$f=[IO.FileStream]::new($path,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$a);try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}}; ' +
    'function Private([string]$path,[bool]$dir){$i=Get-Item -LiteralPath $path -Force;Check ($i.PSIsContainer -eq $dir -and !($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) ''Unexpected protected staging object.'';$a=Get-Acl -LiteralPath $path;Check ($a.GetOwner([Security.Principal.SecurityIdentifier]).Value -in @(''S-1-5-18'',''S-1-5-32-544'')) ''Unexpected protected staging owner.'';Check $a.AreAccessRulesProtected ''Staging DACL inherits rights.'';$r=@($a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]));Check ($r.Count -gt 0) ''Missing staging DACL.'';foreach($rule in $r){Check ($rule.IdentityReference.Value -in @(''S-1-5-18'',''S-1-5-32-544'') -and $rule.AccessControlType -eq ''Allow'') ''Unexpected staging ACL.''}}; ' +
    'try { ' +
    ' $id=[Security.Principal.WindowsIdentity]::GetCurrent();$principal=[Security.Principal.WindowsPrincipal]::new($id);Check ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq ''Desktop'') ''Expected elevated Windows PowerShell 5.1 x64.''; ' +
    ' $pf=[Environment]::GetFolderPath(''ProgramFiles'');$parent=Get-Item -LiteralPath $pf -Force;Check ($parent.PSIsContainer -and !($parent.Attributes -band [IO.FileAttributes]::ReparsePoint)) ''Program Files is not a plain directory.''; ' +
    ' $acl=Get-Acl -LiteralPath $pf;$trusted=@(''S-1-5-18'',''S-1-5-32-544'',''S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'');Check ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -in $trusted) ''Untrusted Program Files owner.''; ' +
    ' $writeMask=[Security.AccessControl.FileSystemRights]::Write -bor [Security.AccessControl.FileSystemRights]::Delete -bor [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor [Security.AccessControl.FileSystemRights]::ChangePermissions -bor [Security.AccessControl.FileSystemRights]::TakeOwnership; ' +
    ' foreach($r in @($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))){if($r.AccessControlType -eq ''Allow'' -and !($r.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -and $r.IdentityReference.Value -notin $trusted){Check (!( $r.FileSystemRights -band $writeMask )) ''Program Files grants unexpected write access.''}}; ' +
    ' $candidate=Join-Path $pf (''MoonRoad-CoordinatorStage-''+[Guid]::NewGuid().ToString(''N''));NewDir $candidate;$root=$candidate;Private $root $true; ' +
    ' foreach($d in @(''service'',''core'')){$p=Join-Path $root $d;NewDir $p;Private $p $true}; ' +
    ' $manifest=[ordered]@{''Invoke-MoonRoadServiceCoordinatorTrial.ps1''=$workerHash;''Install-MoonRoadServiceParticipant.ps1''=$participantHash;''MoonRoadServiceTrialJournal.psm1''=$journalHash;''service\MoonRoad.Service.exe''=$serviceHash;''core\xray.exe''=$xrayHash;''core\wintun.dll''=$wintunHash;''MoonRoad.Service.DesktopBridge.exe''=$bridgeHash}; ' +
    ' foreach($n in $manifest.Keys){Check ($manifest[$n] -match ''^[0-9a-fA-F]{64}$'') ''Invalid embedded hash.'';$bytes=[IO.File]::ReadAllBytes((Join-Path $source (Split-Path -Leaf $n)));Check ((HashBytes $bytes) -ieq $manifest[$n]) ''Embedded bytes changed before protected copy.'';$p=Join-Path $root $n;NewFile $p $bytes;Private $p $false;Check ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $manifest[$n]) ''Protected staging readback differs.''}; ' +
    ' Write-Output ''PASS: MR-06C6E.7B2 PROTECTED EMBEDDED STAGING''; ' +
    ' & (Join-Path $root ''Invoke-MoonRoadServiceCoordinatorTrial.ps1'') -Mode $runMode -Bundle $root -ServiceHash $serviceHash -BridgeHash $bridgeHash -PipeId $pipeId; ' +
    ' $result=$LASTEXITCODE; ' +
    ' if($result -eq 0){foreach($n in $manifest.Keys){$p=Join-Path $root $n;Private $p $false;Check ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $manifest[$n]) ''Staged file changed; preserve evidence.''};foreach($d in @(''service'',''core'')){Private (Join-Path $root $d) $true};Private $root $true;foreach($n in $manifest.Keys){[IO.File]::Delete((Join-Path $root $n))};foreach($d in @(''service'',''core'')){[IO.Directory]::Delete((Join-Path $root $d),$false)};[IO.Directory]::Delete($root,$false);$root=$null}; ' +
    '} catch {Write-Error (''Protected bootstrap: ''+$_.Exception.Message) -ErrorAction Continue;$result=1}; ' +
    'if($null -ne $root){Write-Output (''RECOVERY EVIDENCE: ''+$root)}; ' +
    'exit $result; ' +
    '} ' + PsQuote(TempRoot) + ' ' + PsQuote(RunMode) + ' ' + PsQuote(PipeId) + ' ' +
    PsQuote('{#ServiceHash}') + ' ' + PsQuote('{#BridgeHash}') + ' ' +
    PsQuote('{#ReviewedTrialHash}') + ' ' + PsQuote('{#ParticipantHash}') + ' ' +
    PsQuote('{#JournalHash}') + ' ' + PsQuote('{#XrayHash}') + ' ' + PsQuote('{#WintunHash}') + '"';
end;

procedure CheckLog(const S: String; const Error, FirstLine: Boolean);
begin
  if Error then
  begin
    OutputError := True;
    Log('MR-06C6E.7B2: child output read failed');
  end
  else if (Pos('PASS: ', S) = 1) or (Pos('RECOVERY ', S) = 1) then
  begin
    Log(S);
    if S = 'PASS: MR-06C6E.7B2 PROTECTED EMBEDDED STAGING' then StagingPass := True;
    if S = 'PASS: MR-06C6E.7B2 SERVICE COORDINATOR PREFLIGHT' then PreflightPass := True;
    if S = 'PASS: MR-06C6E.7B2 SERVICE COORDINATOR TRIAL AND ROLLBACK' then TrialPass := True;
    if S = 'PASS: MR-06C6E.7B2 SERVICE COORDINATOR RECOVERED' then RecoverPass := True;
  end
  else if Length(S) <= 4096 then Log('Worker: ' + S);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ExitCode: Integer;
  TempRoot, PowerShellPath, RunMode: String;
  Started: Boolean;
begin
  Result := 'MR-06C6E.7B2 service check failed. See Setup log. Do not retry until diagnosed.';
  if Attempted then Exit;
  Attempted := True;
  PreflightPass := False;
  TrialPass := False;
  RecoverPass := False;
  StagingPass := False;
  OutputError := False;
  try
    StagePayload();
    TempRoot := ExpandConstant('{tmp}');
    PowerShellPath := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
    if CheckMode = 'preflight' then RunMode := 'Preflight'
    else if CheckMode = 'recover' then RunMode := 'Recover'
    else if CheckMode = 'autotrial' then RunMode := 'AutoTrial'
    else RunMode := 'RejectTrial';
    ExitCode := -1;
    Started := ExecAndLogOutput(PowerShellPath, ProtectedParams(TempRoot, RunMode),
      ExpandConstant('{sys}'), SW_HIDE, ewWaitUntilTerminated, ExitCode, @CheckLog);
    Log('MR-06C6E.7B2: child exit=' + IntToStr(ExitCode));
    if Started and (ExitCode = 0) and StagingPass and (not OutputError) and
      (((RunMode = 'Preflight') and PreflightPass) or
       ((RunMode = 'Recover') and RecoverPass) or
       (((RunMode = 'AutoTrial') or (RunMode = 'RejectTrial')) and TrialPass)) then
    begin
      Log('PASS: MR-06C6E.7B2 INSTALLER CHILD COMPLETED');
      Result := '';
    end;
  except
    Log('MR-06C6E.7B2: ' + GetExceptionMessage());
  end;
end;
