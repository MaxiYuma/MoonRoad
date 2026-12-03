; MR-06C3 developer checkpoint. Embedded, elevated, reversible service trial.
; No product installation, data migration, permanent registration or commit.
#define AppRoot AddBackslash(SourcePath) + ".."
#define ReleaseDir AppRoot + "\build\windows\x64\runner\Release"
#define ServiceHash GetSHA256OfFile(ReleaseDir + "\service\MoonRoad.Service.exe")
#define BridgeHash GetSHA256OfFile(ReleaseDir + "\MoonRoad.Service.DesktopBridge.exe")
#define ReviewedTrialHash "752d4258968e2e7f74949121c5f73453bcbb27f9ded9e4a275709a2c7452bfea"
#define XrayHash "1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185"
#define WintunHash "e5da8447dc2c320edc0fc52fa01885c103de8c118481f683643cacc3220dafce"
[Setup]
AppId=MoonRoad.MR06C3.ServiceCheck
AppName=MoonRoad Service Check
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
OutputDir={#AppRoot}\build\mr06c3
OutputBaseFilename=MoonRoad-ServiceCheck-0.9.10-x64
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
Source: "{#AppRoot}\tools\Invoke-MoonRoadServiceTrial.ps1"; Flags: dontcopy
Source: "{#ReleaseDir}\service\MoonRoad.Service.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\xray.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\wintun.dll"; Flags: dontcopy
Source: "{#ReleaseDir}\MoonRoad.Service.DesktopBridge.exe"; Flags: dontcopy
[Code]
var
  CheckMode: String;
  Attempted, PreflightPass, OutputError: Boolean;

function InitializeSetup(): Boolean;
begin
  CheckMode := Lowercase(ExpandConstant('{param:MRCHECK|}'));
  Result := IsAdmin and ((CheckMode = 'preflight') or (CheckMode = 'trial'));
end;

procedure CheckHash(const Path, Expected: String);
begin
  if CompareText(GetSHA256OfFile(Path), Expected) <> 0 then
    RaiseException('MR-06C3: embedded file hash mismatch: ' + ExtractFileName(Path));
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
      RaiseException('MR-06C3: unexpected staged file');
    if not RenameFile(SourceFile, TargetFile) then
      RaiseException('MR-06C3: cannot stage embedded file');
    CheckHash(TargetFile, Expected);
  end;
end;

procedure StagePayload();
var
  TempRoot: String;
begin
  TempRoot := ExpandConstant('{tmp}');
  if DirExists(TempRoot + '\service') or DirExists(TempRoot + '\core') then
    RaiseException('MR-06C3: unexpected staging directory');
  if not ForceDirectories(TempRoot + '\service') then
    RaiseException('MR-06C3: cannot create service staging directory');
  if not ForceDirectories(TempRoot + '\core') then
    RaiseException('MR-06C3: cannot create core staging directory');
  StageFile('Invoke-MoonRoadServiceTrial.ps1', '', '{#ReviewedTrialHash}');
  StageFile('MoonRoad.Service.exe', 'service', '{#ServiceHash}');
  StageFile('xray.exe', 'core', '{#XrayHash}');
  StageFile('wintun.dll', 'core', '{#WintunHash}');
  StageFile('MoonRoad.Service.DesktopBridge.exe', '', '{#BridgeHash}');
  Log('PASS: MR-06C3 EMBEDDED SCRIPT AND PAYLOAD HASHES');
end;

procedure PreflightLog(const S: String; const Error, FirstLine: Boolean);
begin
  if Error then
  begin
    OutputError := True;
    Log('MR-06C3: child output read failed');
  end
  else if (Pos('PASS: ', S) = 1) then
  begin
    Log(S);
    if S = 'PASS: MR-06B2 PREFLIGHT (read-only)' then
      PreflightPass := True;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ExitCode: Integer;
  TempRoot, PowerShellPath, Params: String;
  Started: Boolean;
begin
  Result := 'MR-06C3 service check failed. See Setup log. Do not retry until diagnosed.';
  if Attempted then
    Exit;
  Attempted := True;
  PreflightPass := False;
  OutputError := False;
  try
    StagePayload();
    TempRoot := ExpandConstant('{tmp}');
    PowerShellPath := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
    Params := '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + TempRoot +
      '\Invoke-MoonRoadServiceTrial.ps1" -Bundle "' + TempRoot + '" -ServiceHash {#ServiceHash}';
    ExitCode := -1;
    if CheckMode = 'preflight' then
    begin
      Started := ExecAndLogOutput(PowerShellPath, '-NonInteractive ' + Params + ' -Mode Preflight',
        ExpandConstant('{sys}'), SW_HIDE, ewWaitUntilTerminated, ExitCode, @PreflightLog);
      Log('MR-06C3: preflight child exit=' + IntToStr(ExitCode));
      if Started and (ExitCode = 0) and PreflightPass and (not OutputError) then
      begin
        Log('PASS: MR-06C3 INSTALLER SERVICE PREFLIGHT');
        Result := '';
      end;
    end
    else if CheckMode = 'trial' then
    begin
      { Use the existing script unchanged. Read-Host must have a visible console. }
      Started := Exec(PowerShellPath, Params + ' -Mode Trial',
        ExpandConstant('{sys}'), SW_SHOWNORMAL, ewWaitUntilTerminated, ExitCode);
      Log('MR-06C3: trial child exit=' + IntToStr(ExitCode));
      if Started and (ExitCode = 0) then
      begin
        Log('PASS: MR-06C3 INSTALLER TRIAL CHILD COMPLETED');
        Result := '';
      end;
    end;
  except
    Log('MR-06C3: ' + GetExceptionMessage());
  end;
end;
