; MR-06C6E.3 developer checkpoint. Embedded, elevated, reversible service trial.
; No product installation, data migration, permanent registration or commit.
#define AppRoot AddBackslash(SourcePath) + ".."
#define ReleaseDir AppRoot + "\build\windows\x64\runner\Release"
#define ServiceHash GetSHA256OfFile(ReleaseDir + "\service\MoonRoad.Service.exe")
#define BridgeHash GetSHA256OfFile(ReleaseDir + "\MoonRoad.Service.DesktopBridge.exe")
#define ReviewedTrialHash "cea9b298e60ff100f4a715aef9e848cec2d1f2c54d726e84b35135431c82df8f"
#define ParticipantHash "fe9b778c054d54f9f3d49e7777839757ccea48f025bf40bc66c1fcdbc18c52cb"
#define XrayHash "1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185"
#define WintunHash "e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce"
[Setup]
AppId=MoonRoad.MR06C6E3.ServiceCheck
AppName=MoonRoad Participant Check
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
OutputDir={#AppRoot}\build\mr06c6e3
OutputBaseFilename=MoonRoad-ParticipantCheck-0.9.10-x64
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
Source: "{#AppRoot}\tools\Install-MoonRoadServiceParticipant.ps1"; Flags: dontcopy
Source: "{#AppRoot}\tools\Invoke-MoonRoadParticipantTrial.ps1"; Flags: dontcopy
Source: "{#ReleaseDir}\service\MoonRoad.Service.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\xray.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\wintun.dll"; Flags: dontcopy
Source: "{#ReleaseDir}\MoonRoad.Service.DesktopBridge.exe"; Flags: dontcopy
[Code]
var
  CheckMode, PipeId: String;
  Attempted, PreflightPass, TrialPass, OutputError: Boolean;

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
  Result := IsAdmin and ((CheckMode = 'preflight') or
    (((CheckMode = 'autotrial') or (CheckMode = 'rejecttrial')) and (Length(PipeId) = 32) and
     (CompareText(ExpandConstant('{param:MRBRIDGEHASH|}'), '{#BridgeHash}') = 0)));
  if Result and ((CheckMode = 'autotrial') or (CheckMode = 'rejecttrial')) then
    Result := ValidPipeId(PipeId);
end;

procedure CheckHash(const Path, Expected: String);
begin
  if CompareText(GetSHA256OfFile(Path), Expected) <> 0 then
    RaiseException('MR-06C6E.3: embedded file hash mismatch: ' + ExtractFileName(Path));
end;

procedure StageFile(const FileName, RelativeDir, Expected: String);
var
  TempRoot, SourceFile, TargetFile: String;
begin
  TempRoot := ExpandConstant('{tmp}');
  ExtractTemporaryFile(FileName);
  SourceFile := TempRoot + '\' + FileName;
  CheckHash(SourceFile, Expected);
  if RelativeDir <> '' then
  begin
    TargetFile := TempRoot + '\' + RelativeDir + '\' + FileName;
    if FileExists(TargetFile) or DirExists(TargetFile) then
      RaiseException('MR-06C6E.3: unexpected staged file');
    if not RenameFile(SourceFile, TargetFile) then
      RaiseException('MR-06C6E.3: cannot stage embedded file');
    CheckHash(TargetFile, Expected);
  end;
end;

procedure StagePayload();
var
  TempRoot: String;
begin
  TempRoot := ExpandConstant('{tmp}');
  if DirExists(TempRoot + '\service') or DirExists(TempRoot + '\core') then
    RaiseException('MR-06C6E.3: unexpected staging directory');
  if not ForceDirectories(TempRoot + '\service') then
    RaiseException('MR-06C6E.3: cannot create service staging directory');
  if not ForceDirectories(TempRoot + '\core') then
    RaiseException('MR-06C6E.3: cannot create core staging directory');
  StageFile('Invoke-MoonRoadParticipantTrial.ps1', '', '{#ReviewedTrialHash}');
  StageFile('Install-MoonRoadServiceParticipant.ps1', '', '{#ParticipantHash}');
  StageFile('MoonRoad.Service.exe', 'service', '{#ServiceHash}');
  StageFile('xray.exe', 'core', '{#XrayHash}');
  StageFile('wintun.dll', 'core', '{#WintunHash}');
  StageFile('MoonRoad.Service.DesktopBridge.exe', '', '{#BridgeHash}');
  Log('PASS: MR-06C6E.3 EMBEDDED SCRIPT AND PAYLOAD HASHES');
end;

procedure PreflightLog(const S: String; const Error, FirstLine: Boolean);
begin
  if Error then
  begin
    OutputError := True;
    Log('MR-06C6E.3: child output read failed');
  end
  else if (Pos('PASS: ', S) = 1) then
  begin
    Log(S);
    if S = 'PASS: MR-06B2 PREFLIGHT (read-only)' then
      PreflightPass := True;
    if S = 'PASS: MR-06C6E.3 SERVICE PARTICIPANT TRIAL AND ROLLBACK' then
      TrialPass := True;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ExitCode: Integer;
  TempRoot, PowerShellPath, Params: String;
  Started: Boolean;
begin
  Result := 'MR-06C6E.3 service check failed. See Setup log. Do not retry until diagnosed.';
  if Attempted then
    Exit;
  Attempted := True;
  PreflightPass := False;
  TrialPass := False;
  OutputError := False;
  try
    StagePayload();
    TempRoot := ExpandConstant('{tmp}');
    PowerShellPath := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
    Params := '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + TempRoot +
      '\Invoke-MoonRoadParticipantTrial.ps1" -Bundle "' + TempRoot + '" -ServiceHash {#ServiceHash}';
    ExitCode := -1;
    if CheckMode = 'preflight' then
    begin
      Started := ExecAndLogOutput(PowerShellPath, '-NonInteractive ' + Params + ' -Mode Preflight',
        ExpandConstant('{sys}'), SW_HIDE, ewWaitUntilTerminated, ExitCode, @PreflightLog);
      Log('MR-06C6E.3: preflight child exit=' + IntToStr(ExitCode));
      if Started and (ExitCode = 0) and PreflightPass and (not OutputError) then
      begin
        Log('PASS: MR-06C6E.3 INSTALLER SERVICE PREFLIGHT');
        Result := '';
      end;
    end
    else if (CheckMode = 'autotrial') or (CheckMode = 'rejecttrial') then
    begin
      Started := ExecAndLogOutput(PowerShellPath, '-NonInteractive ' + Params +
        ' -Mode ' + CheckMode + ' -PipeId ' + PipeId, ExpandConstant('{sys}'), SW_HIDE,
        ewWaitUntilTerminated, ExitCode, @PreflightLog);
      Log('MR-06C6E.3: auto trial child exit=' + IntToStr(ExitCode));
      if Started and (ExitCode = 0) and TrialPass and (not OutputError) then
      begin
        Log('PASS: MR-06C6E.3 INSTALLER AUTO TRIAL CHILD COMPLETED');
        Result := '';
      end;
    end;
  except
    Log('MR-06C6E.3: ' + GetExceptionMessage());
  end;
end;
