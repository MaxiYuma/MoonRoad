; MR-06C2: standalone non-elevated installer-context migration check.
; No product payload, app directory, registry writes or service operations.
#define AppRoot AddBackslash(SourcePath) + ".."
[Setup]
AppId=MoonRoad.MR06C2.UserDataCheck
AppName=MoonRoad User Data Check
AppVersion=0.9.10
AppPublisher=MoonRoad
CreateAppDir=no
Uninstallable=no
CreateUninstallRegKey=no
DisableProgramGroupPage=yes
UsePreviousAppDir=no
PrivilegesRequired=lowest
SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0
OutputDir={#AppRoot}\build\mr06c2
OutputBaseFilename=MoonRoad-UserDataCheck-0.9.10-x64
SetupIconFile={#AppRoot}\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
SetupLogging=yes
CloseApplications=no
RestartApplications=no
AllowCancelDuringInstall=no
[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"
[Files]
Source: "{#AppRoot}\tools\Migrate-MoonRoadUserData.ps1"; Flags: dontcopy
[Code]
var
  MigrationPass: Boolean;
  MigrationOutputError: Boolean;

procedure MigrationLog(const S: String; const Error, FirstLine: Boolean);
begin
  if Error then
  begin
    MigrationOutputError := True;
    Log('MR-06C2: child output read failed');
  end
  else if (Pos('PASS: ', S) = 1) or (Pos('FAIL: MR-06A phase=', S) = 1) then
  begin
    Log(S);
    if S = 'PASS: MR-06C2 USER DATA CHECK (read-only live data)' then
      MigrationPass := True;
  end;
end;

function InitializeSetup(): Boolean;
begin
  { No elevated execution and no accidental runs from Explorer. }
  Result := (not IsAdmin) and (ExpandConstant('{param:MRCHECK|0}') = '1');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ExitCode: Integer;
  ScriptPath, PowerShellPath, Params: String;
  Started: Boolean;
begin
  Result := 'MR-06C2 user data check failed. See Setup log.';
  MigrationPass := False;
  MigrationOutputError := False;
  try
    ExtractTemporaryFile('Migrate-MoonRoadUserData.ps1');
    ScriptPath := ExpandConstant('{tmp}\Migrate-MoonRoadUserData.ps1');
    PowerShellPath := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
    Params := '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + ScriptPath + '" -Mode InstallerCheck';
    ExitCode := -1;
    Started := ExecAndLogOutput(PowerShellPath, Params, ExpandConstant('{tmp}'), SW_SHOWNORMAL, ewWaitUntilTerminated, ExitCode, @MigrationLog);
    Log('MR-06C2: child exit=' + IntToStr(ExitCode));
    if Started and (ExitCode = 0) and MigrationPass and (not MigrationOutputError) then
    begin
      Log('PASS: MR-06C2 INSTALLER USER CONTEXT');
      Result := '';
    end;
  except
    Log('MR-06C2: migration check transport exception');
  end;
end;
