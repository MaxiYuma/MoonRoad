; Explicit integration candidate only. No native app transaction in the outer setup.
#include "MoonRoad.Identity.inc"
[Setup]
AppId=MoonRoad.MR09.IntegrationBootstrap
AppName=MoonRoad
AppVersion={#MRReleaseVersion}
AppPublisher=MoonRoad
DefaultDirName={autopf}\MoonRoad
CreateAppDir=no
DisableDirPage=yes
DisableProgramGroupPage=yes
Uninstallable=no
CreateUninstallRegKey=no
PrivilegesRequired=admin
SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0
CloseApplications=no
RestartApplications=no
AllowCancelDuringInstall=no
SetupLogging=yes
OutputDir=.
OutputBaseFilename=MoonRoad-Setup
SetupIconFile=app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern dark polar hidebevels
ShowLanguageDialog=no
UsePreviousLanguage=no
DisableWelcomePage=yes
DisableReadyPage=yes
DisableFinishedPage=yes
WizardBackColor=#111318
WizardImageBackColor=#111318
WizardSmallImageBackColor=#111318
WizardImageFile=
WizardSmallImageFile=
VersionInfoVersion=1.0.1.83
VersionInfoProductName=MoonRoad
VersionInfoDescription=MoonRoad Setup
VersionInfoCompany=MoonRoad
[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"
[CustomMessages]
russian.SetupFailed=Установка не завершена. См. журнал.
english.SetupFailed=Installation did not complete. See log.
[Files]
; @MR_BOOTSTRAP_ENTRIES@
[Code]
#include "MoonRoad.BootstrapPayload.inc"
var
  MRConfirmedRollback: Boolean;
  MRAclRejected: Boolean;
function GetCustomSetupExitCode: Integer;
begin
  Result := 0;
  if MRConfirmedRollback then Result := 42;
  if MRAclRejected then Result := 43;
end;
function InitializeSetup(): Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:MR10LOCAL|0}') = '1') and
    (ExpandConstant('{param:MRFRONTEND|0}') = '1');
end;
function PSQuote(S: String): String;
begin
  StringChangeEx(S, #39, #39#39, True);
  Result := #39 + S + #39;
end;
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  TempDir, Params, Destination, DesktopShortcut, InstallMode: String;
  Code: Integer;
begin
  Result := CustomMessage('SetupFailed');
  InstallMode := ExpandConstant('{param:MRMODE|}');
  if (InstallMode <> 'clean') and (InstallMode <> 'migration') and (InstallMode <> 'update') then Exit;
  DesktopShortcut := ExpandConstant('{param:MRDESKTOP|no}');
  if (DesktopShortcut <> 'yes') and (DesktopShortcut <> 'no') then Exit;
  TempDir := ExpandConstant('{tmp}');
  Destination := RemoveBackslashUnlessRoot(Trim(ExpandConstant('{param:MRDEST|}')));
  if (Length(Destination) < 4) or (Length(Destination) > 180) or
     (Pos('"', Destination) > 0) or (Pos(#8216, Destination) > 0) or
     (Pos(#8217, Destination) > 0) or (Pos(#13, Destination) > 0) or
     (Pos(#10, Destination) > 0) then Exit;
  if (Pos('"', TempDir) > 0) or (Pos(#8216, TempDir) > 0) or
     (Pos(#8217, TempDir) > 0) or (Pos(#13, TempDir) > 0) or (Pos(#10, TempDir) > 0) then Exit;
  ExtractMRBootstrapPayload;
  { Bootstrap code is loaded only from bytes matching the compiled digest.
    The script receives no privileged commands from the original user. }
  Params := '-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -Command "' +
    '$ErrorActionPreference=''Stop''; $p=Join-Path ' + PSQuote(TempDir) + ' ' + PSQuote(MRBootstrapAlias) + '; ' +
    '$b=[IO.File]::ReadAllBytes($p); $h=[Security.Cryptography.SHA256]::Create(); try {$d=[BitConverter]::ToString($h.ComputeHash($b)).Replace(''-'','''').ToLowerInvariant()} finally {$h.Dispose()}; ' +
    'if ($d -cne ' + PSQuote(MRBootstrapHash) + ') {throw ''Bootstrap hash mismatch''}; ' +
    '& ([scriptblock]::Create([Text.UTF8Encoding]::new($false,$true).GetString($b))) -SourceRoot ' + PSQuote(TempDir) +
    ' -Destination ' + PSQuote(Destination) + ' -ManifestHash ' + PSQuote(MRManifestHash) + ' -StageAlias ' + PSQuote(MRStageAlias) + ' -StageHash ' + PSQuote(MRStageHash) + ' -DesktopShortcut ' + PSQuote(DesktopShortcut) + ' -ExpectedMode ' + PSQuote(InstallMode) + '"';
  Code := -1;
  MRConfirmedRollback := False;
  MRAclRejected := False;
  if ExecAndLogOutput(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Params, ExpandConstant('{sys}'), SW_HIDE, ewWaitUntilTerminated, Code, nil) then
  begin
    if Code = 0 then Result := '';
    { This outer engine has only dontcopy files, no app/registry mutations.
      Complete the empty shell to transmit a distinct NONZERO exit code. }
    if Code = 2 then
    begin
      MRConfirmedRollback := True;
      Result := '';
    end;
    { The outer shell has only dontcopy entries. A dedicated nonzero result
      distinguishes a read-only ACL refusal from generic preparation errors. }
    if Code = 73 then
    begin
      MRAclRejected := True;
      Result := '';
    end;
  end;
  Log('MoonRoad protected installer host exit=' + IntToStr(Code));
end;
