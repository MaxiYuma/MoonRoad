; Direct Inno Setup installation. No embedded installer, runtime or coordinator.
#include "MoonRoad.Identity.inc"
#include "MoonRoad.DirectPins.inc"
[Setup]
AppId={#MRProductionAppId}
AppName=MoonRoad
AppVersion={#MRReleaseVersion}
AppPublisher=MoonRoad
AppPublisherURL={#MRProductURL}
AppSupportURL={#MRProductURL}/issues
AppUpdatesURL={#MRProductURL}/releases
DefaultDirName={autopf}\MoonRoad
DefaultGroupName=MoonRoad
DisableDirPage=yes
DisableProgramGroupPage=yes
UsePreviousAppDir=no
UsePreviousGroup=no
UsePreviousTasks=no
PrivilegesRequired=admin
SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.22000
OutputDir=.
OutputBaseFilename=MoonRoad-Setup
SetupIconFile=app_icon.ico
UninstallDisplayIcon={app}\MoonRoad.exe
UninstallDisplayName=MoonRoad
Uninstallable=yes
CreateUninstallRegKey=yes
UninstallLogMode=append
SetupMutex=Global\MoonRoad.DirectSetup.v1
AppMutex=Global\MoonRoad.Desktop.SingleInstance.8b64fd20
CloseApplications=no
RestartApplications=no
AllowCancelDuringInstall=no
SetupLogging=yes
Compression=lzma2
SolidCompression=yes
WizardStyle=modern dark polar hidebevels
WizardBackColor=#111318
WizardImageBackColor=#111318
WizardSmallImageBackColor=#111318
WizardImageFile=
WizardSmallImageFile=InstallerSymbol.png
VersionInfoVersion=1.0.1.83
VersionInfoProductName=MoonRoad
VersionInfoDescription=MoonRoad Setup
VersionInfoCompany=MoonRoad
[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"
[CustomMessages]
russian.DesktopShortcut=Создать ярлык на рабочем столе
english.DesktopShortcut=Create a desktop shortcut
russian.PathFailure=Для этой сборки доступна только стандартная папка Program Files\MoonRoad.
english.PathFailure=This build supports only the standard Program Files\MoonRoad directory.
russian.PreparationFailure=Не удалось подготовить установку MoonRoad. Существующие данные не удалены. См. журнал установки.
english.PreparationFailure=MoonRoad could not prepare installation. Existing data was not deleted. See the setup log.
russian.ServiceFailure=Не удалось завершить настройку службы MoonRoad. См. журнал установки.
english.ServiceFailure=MoonRoad could not finish service configuration. See the setup log.
russian.Busy=Другая операция установки или удаления MoonRoad уже выполняется.
english.Busy=Another MoonRoad installation or removal operation is running.
russian.RemoveFailure=Не удалось безопасно остановить и удалить службу MoonRoad. Файлы сохранены. См. журнал.
english.RemoveFailure=MoonRoad could not safely stop and remove its service. Files were preserved. See the log.
[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopShortcut}"; Flags: unchecked
[Files]
Source: "MoonRoadDirectLifecycle.ps1"; Flags: dontcopy noencryption
Source: "MoonRoadDirectLifecycle.ps1"; DestDir: "{app}"; Flags: ignoreversion
#include "MoonRoad.DirectFiles.inc"
[Dirs]
Name: "{autopf}\MoonRoad-System\Service\temp"; Flags: uninsalwaysuninstall
Name: "{autopf}\MoonRoad-System\Service\core"; Flags: uninsalwaysuninstall
Name: "{autopf}\MoonRoad-System\Service"; Flags: uninsalwaysuninstall
[Icons]
Name: "{group}\MoonRoad"; Filename: "{app}\MoonRoad.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\MoonRoad"; Filename: "{app}\MoonRoad.exe"; WorkingDir: "{app}"; Tasks: desktopicon
[UninstallDelete]
Type: dirifempty; Name: "{autopf}\MoonRoad-System\Service\temp"
Type: dirifempty; Name: "{autopf}\MoonRoad-System\Service\core"
Type: dirifempty; Name: "{autopf}\MoonRoad-System\Service"
Type: dirifempty; Name: "{autopf}\MoonRoad-System"
Type: dirifempty; Name: "{app}"
[Code]
var
  OperationHandle: THandle;
  LifecycleReady, ServiceReady: Boolean;

function MRCreateMutex(Attributes: NativeUInt; InitialOwner: Integer; Name: String): THandle;
  external 'CreateMutexW@kernel32.dll stdcall';
function MRReleaseMutex(Handle: THandle): Integer;
  external 'ReleaseMutex@kernel32.dll stdcall';
function MRCloseHandle(Handle: THandle): Integer;
  external 'CloseHandle@kernel32.dll stdcall';

function AcquireOperation(): Boolean;
var ErrorCode: LongWord;
begin
  if OperationHandle <> 0 then begin Result := True; Exit; end;
  OperationHandle := MRCreateMutex(0, 1, 'Global\MoonRoad.SystemOperation.v1');
  ErrorCode := DLLGetLastError;
  Result := (OperationHandle <> 0) and (ErrorCode <> 183);
  if not Result then begin
    if OperationHandle <> 0 then MRCloseHandle(OperationHandle);
    OperationHandle := 0;
  end;
end;

procedure ReleaseOperation();
begin
  if OperationHandle <> 0 then begin
    MRReleaseMutex(OperationHandle);
    MRCloseHandle(OperationHandle);
    OperationHandle := 0;
  end;
end;

function FixedDestination(): Boolean;
begin
  Result := CompareText(ExpandConstant('{app}'), ExpandConstant('{autopf}\MoonRoad')) = 0;
end;

procedure InitializeWizard();
begin
  if ExpandConstant('{param:MRFRONTEND|0}') = '1' then begin
    if ExpandConstant('{param:MRDESKTOP|no}') = 'yes' then WizardSelectTasks('desktopicon')
    else WizardSelectTasks('');
  end;
end;

function RunLifecycle(const Mode: String): Boolean;
var ScriptPath, Params: String; Code: Integer;
begin
  Result := False;
  if not FixedDestination() then Exit;
  ScriptPath := ExpandConstant('{tmp}\MoonRoadDirectLifecycle.ps1');
  { The uninstaller copies only the fixed installed helper, into its protected
    temp directory, then authenticates the COPY before execution. }
  if IsUninstaller then begin
    if not LifecycleReady then begin
      if not FileCopy(ExpandConstant('{app}\MoonRoadDirectLifecycle.ps1'), ScriptPath, True) then Exit;
      LifecycleReady := True;
    end;
  end else if not LifecycleReady then begin
    ExtractTemporaryFile('MoonRoadDirectLifecycle.ps1');
    LifecycleReady := True;
  end;
  if CompareText(GetSHA256OfFile(ScriptPath), '{#MRDirectLifecycleHash}') <> 0 then begin
    Log('MoonRoad direct lifecycle digest differs.'); Exit;
  end;
  Params := '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + ScriptPath +
    '" -Mode ' + Mode;
  Code := -1;
  Result := ExecAndLogOutput(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    Params, ExpandConstant('{sys}'), SW_HIDE, ewWaitUntilTerminated, Code, nil);
  Result := Result and (Code = 0);
  Log('MoonRoad direct lifecycle ' + Mode + ' exit=' + IntToStr(Code));
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  NeedsRestart := False;
  Result := CustomMessage('PreparationFailure');
  if not FixedDestination() then begin Result := CustomMessage('PathFailure'); Exit; end;
  if (ExpandConstant('{param:MRFRONTEND|0}') = '1') and
     (CompareText(ExpandConstant('{param:MRDEST|invalid}'), ExpandConstant('{app}')) <> 0) then begin
    Result := CustomMessage('PathFailure'); Exit;
  end;
  if not AcquireOperation() then begin Result := CustomMessage('Busy'); Exit; end;
  if RunLifecycle('prepare') then Result := '';
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then begin
    ServiceReady := RunLifecycle('finish');
    if not ServiceReady then RaiseException(CustomMessage('ServiceFailure'));
  end;
end;

function GetCustomSetupExitCode(): Integer;
begin
  if ServiceReady then Result := 0 else Result := 45;
end;

procedure DeinitializeSetup();
begin
  ReleaseOperation();
end;

function InitializeUninstall(): Boolean;
begin
  Result := AcquireOperation();
  if not Result then SuppressibleMsgBox(CustomMessage('Busy'), mbError, MB_OK, IDOK);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then begin
    if not RunLifecycle('remove') then begin
      SuppressibleMsgBox(CustomMessage('RemoveFailure'), mbError, MB_OK, IDOK);
      Abort;
    end;
  end;
  if CurUninstallStep = usPostUninstall then begin
    if not RunLifecycle('finalize') then
      SuppressibleMsgBox(CustomMessage('RemoveFailure'), mbError, MB_OK, IDOK);
  end;
end;

procedure DeinitializeUninstall();
begin
  ReleaseOperation();
end;
