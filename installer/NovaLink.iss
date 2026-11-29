
#define AppName "NovaLink"
#define AppVersion "0.9.9"
#define AppPublisher "NovaLink"
#define AppURL "https://github.com/MaxiYuma/NovaLink"
#define AppExeName "NovaLink.exe"
#define AppRoot AddBackslash(SourcePath) + ".."
#define ReleaseDir AppRoot + "\build\windows\x64\runner\Release"

#define ServiceHash GetSHA256OfFile(ReleaseDir + "\service\NovaLink.Service.exe")

[Setup]
AppId={{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
AppUpdatesURL={#AppURL}/releases
AppVerName={#AppName} {#AppVersion}

DefaultDirName={autopf}\NovaLink
DefaultGroupName=NovaLink
DisableProgramGroupPage=yes
DisableDirPage=no
UsePreviousAppDir=yes

OutputDir={#AppRoot}\releases
OutputBaseFilename=NovaLink-Setup-{#AppVersion}-x64

SetupIconFile={#AppRoot}\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}

WizardStyle=modern dark polar hidebevels
WizardBackColor=#111318
WizardImageBackColor=#111318
WizardSmallImageBackColor=#111318
WizardImageFile=
WizardSmallImageFile=InstallerSymbol.png
WizardSizePercent=110,100

Compression=lzma2/max
SolidCompression=yes

SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0

PrivilegesRequired=admin

CloseApplications=yes
RestartApplications=no
SetupLogging=yes
AllowCancelDuringInstall=no

Uninstallable=yes
CreateUninstallRegKey=yes

VersionInfoVersion=0.9.9.80
VersionInfoProductName=NovaLink
VersionInfoDescription=NovaLink Setup
VersionInfoCompany=NovaLink
VersionInfoCopyright=Copyright 2026 MaxiYuma

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
russian.SetupWindowTitle=Установка %1
english.SetupWindowTitle=%1 Setup
russian.WizardSelectDir=Папка установки
english.WizardSelectDir=Installation folder
russian.SelectDirLabel3=Укажите папку установки.
english.SelectDirLabel3=Choose the installation folder.
russian.WizardSelectTasks=Дополнительные параметры
english.WizardSelectTasks=Additional options
russian.WizardReady=Всё готово к установке
english.WizardReady=Ready to install
russian.WizardInstalling=Установка NovaLink
english.WizardInstalling=Installing NovaLink
russian.InstallingLabel=Устанавливаем NovaLink. Не закрывайте это окно.
english.InstallingLabel=Installing NovaLink. Keep this window open.
russian.FinishedHeadingLabel=NovaLink установлен
english.FinishedHeadingLabel=NovaLink is installed
russian.FinishedLabel=NovaLink готов к использованию.
english.FinishedLabel=NovaLink is ready to use.
russian.FinishedLabelNoIcons=NovaLink готов к использованию.
english.FinishedLabelNoIcons=NovaLink is ready to use.
russian.WizardUninstalling=Удаление NovaLink
english.WizardUninstalling=Uninstalling NovaLink
russian.UninstallStatusLabel=Удаляем %1. Не закрывайте это окно.
english.UninstallStatusLabel=Removing %1. Keep this window open.

[CustomMessages]
russian.UpdateWaitFailed=Не удалось дождаться закрытия NovaLink. Закройте приложение и повторите обновление.
english.UpdateWaitFailed=NovaLink did not exit. Close the app and retry the update.
russian.UpdatePathFailed=Не найдена установленная копия NovaLink или изменилась папка установки.
english.UpdatePathFailed=The installed NovaLink copy was not found or the installation folder changed.
russian.UpdateRestartFailed=Обновление установлено, но автоматически запустить NovaLink не удалось. Откройте приложение вручную.
english.UpdateRestartFailed=The update was installed, but NovaLink could not be restarted. Open the app manually.
russian.UpdateInstalling=Обновление NovaLink
english.UpdateInstalling=Updating NovaLink
russian.UpdateInstallingLabel=Установка версии %1. Обновляем приложение и системную службу. Не закрывайте это окно.
english.UpdateInstallingLabel=Installing version %1. Updating the app and system service. Keep this window open.
russian.DesktopShortcut=Создать ярлык на рабочем столе
english.DesktopShortcut=Create a desktop shortcut
russian.AdditionalTasks=Дополнительные параметры:
english.AdditionalTasks=Additional options:
russian.LaunchNovaLink=Запустить NovaLink
english.LaunchNovaLink=Launch NovaLink

russian.RemoveDataTitle=Удаление NovaLink
english.RemoveDataTitle=Uninstall NovaLink
russian.RemoveDataText=NovaLink и его компоненты будут удалены с компьютера.
english.RemoveDataText=NovaLink and its components will be removed from your computer.
russian.RemoveDataSection=Пользовательские данные
english.RemoveDataSection=User data
russian.RemoveDataCheck=Удалить настройки
english.RemoveDataCheck=Remove settings
russian.RemoveDataHint=Без галочки ваши настройки, профили и правила раздельного туннелирования сохранятся. С галочкой эти данные будут удалены.
english.RemoveDataHint=Leave unchecked to keep your settings, profiles and split tunneling rules. Check to delete this data.
russian.ContinueRemoval=Удалить
english.ContinueRemoval=Uninstall
russian.CancelRemoval=Отмена
english.CancelRemoval=Cancel
russian.ServiceFailure=Не удалось обработать сетевые компоненты NovaLink. Закройте приложение через трей, убедитесь, что VPN отключён, и проверьте журнал установки.
english.ServiceFailure=Could not process NovaLink network components. Exit the app via the tray, make sure the VPN is disconnected, and review the setup log.

[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopShortcut}"; GroupDescription: "{cm:AdditionalTasks}"; Flags: unchecked

[Files]
; Do not launch executables from the user-selected app directory as SYSTEM.
Source: "{#ReleaseDir}\service\NovaLink.Service.exe"; DestName: "nl-service.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\xray.exe"; DestName: "nl-service-xray.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\wintun.dll"; DestName: "nl-service-wintun.dll"; Flags: dontcopy
Source: "{#ReleaseDir}\NovaLink.Service.DesktopBridge.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\{#AppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#ReleaseDir}\THIRD_PARTY_LICENSES.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#AppRoot}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#AppRoot}\COPYRIGHT.md"; DestDir: "{app}"; Flags: ignoreversion

[InstallDelete]
Type: files; Name: "{app}\core\xray.exe"
Type: files; Name: "{app}\core\wintun.dll"
Type: dirifempty; Name: "{app}\core"

[Icons]
Name: "{group}\NovaLink"; Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\NovaLink"; Filename: "{app}\{#AppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchNovaLink}"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent unchecked runasoriginaluser shellexec

[Code]
var
  DeleteUserData: Boolean;
  RemovalConfirmed: Boolean;

#include "Lifecycle.inc"

function PSQuote(S: String): String;
begin
  StringChangeEx(S, #39, #39#39, True);
  Result := #39 + S + #39;
end;

function RunLifecycle(const Mode, Purge: String): Boolean;
var
  Params, StageDir, AppDir: String;
  Code: Integer;
begin
  StageDir := ExpandConstant('{tmp}');
  AppDir := ExpandConstant('{app}');
  { Windows filenames cannot contain double quotes; reject before creating command. }
  if (Pos('"', StageDir) > 0) or (Pos('"', AppDir) > 0) or
     (Pos(#8216, StageDir) > 0) or (Pos(#8217, StageDir) > 0) or
     (Pos(#8216, AppDir) > 0) or (Pos(#8217, AppDir) > 0) or
     (Pos(#13, StageDir + AppDir) > 0) or (Pos(#10, StageDir + AppDir) > 0) then
  begin
    Result := False;
    Exit;
  end;
  Params := '-NoLogo -NoProfile -NonInteractive -Command "' +
    '& ([scriptblock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(' +
    PSQuote(LifecyclePayload) + ')))) ' +
    PSQuote(Mode) + ' ' + PSQuote(StageDir) + ' ' +
    PSQuote('{#ServiceHash}') + ' ' + PSQuote(AppDir) + ' ' +
    PSQuote(Purge) + '"';
  Code := -1;
  Result := ExecAndLogOutput(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    Params, ExpandConstant('{sys}'), SW_SHOWNORMAL, ewWaitUntilTerminated, Code, nil);
  Result := Result and (Code = 0);
  Log('NovaLink lifecycle: ' + Mode + ', exit=' + IntToStr(Code));
end;

function IsNovaLinkUpdate: Boolean;
begin
  Result := ExpandConstant('{param:NOVALINKUPDATE|0}') = '1';
end;

function OpenProcessForUpdate(Access: LongWord; Inherit: Boolean; ProcessId: LongWord): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForUpdateProcess(Handle: THandle; Milliseconds: LongWord): LongWord;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseUpdateHandle(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';

function UpdateCurrentProcessId: LongWord;
  external 'GetCurrentProcessId@kernel32.dll stdcall';
function OpenUpdateJob(Access: LongWord; Inherit: Boolean; Name: String): THandle;
  external 'OpenJobObjectW@kernel32.dll stdcall';
function UpdateProcessInJob(ProcessHandle, JobHandle: THandle; var InJob: LongWord): LongWord;
  external 'IsProcessInJob@kernel32.dll stdcall';
function OpenUpdateEvent(Access: LongWord; Inherit: Boolean; Name: String): THandle;
  external 'OpenEventW@kernel32.dll stdcall';
function SignalUpdateEvent(Handle: THandle): LongWord;
  external 'SetEvent@kernel32.dll stdcall';

function ValidUpdateToken(Token: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  if Length(Token) <> 32 then Exit;
  for I := 1 to Length(Token) do
    if Pos(Token[I], '0123456789abcdef') = 0 then Exit;
  Result := True;
end;

function SignalHandoffEvent(Suffix: String): Boolean;
var
  Token: String;
  E: THandle;
begin
  Result := False;
  Token := ExpandConstant('{param:NOVALINKEVENT|}');
  if not ValidUpdateToken(Token) then Exit;
  E := OpenUpdateEvent($0002, False, 'Local\NovaLink.Update.' + Token + Suffix);
  if E = 0 then
  begin
    Log('NovaLink update: cannot open handoff event ' + Suffix + ', error=' + IntToStr(DLLGetLastError));
    Exit;
  end;
  try
    Result := SignalUpdateEvent(E) <> 0;
    if not Result then Log('NovaLink update: cannot signal handoff event ' + Suffix);
  finally
    CloseUpdateHandle(E);
  end;
end;

function ConfirmUpdateWorker(ParentHandle: THandle): Boolean;
var
  Token: String;
  J, W: THandle;
  InJob: LongWord;
begin
  Result := False;
  Token := ExpandConstant('{param:NOVALINKJOB|}');
  if not ValidUpdateToken(Token) then
  begin
    Log('NovaLink update: invalid guard job token');
    Exit;
  end;
  J := OpenUpdateJob($0004, False, 'Local\NovaLink.Guard.' + Token); { JOB_OBJECT_QUERY }
  if J = 0 then
  begin
    Log('NovaLink update: cannot open guard job, error=' + IntToStr(DLLGetLastError));
    Exit;
  end;
  try
    InJob := 0;
    if UpdateProcessInJob(ParentHandle, J, InJob) = 0 then
    begin
      Log('NovaLink update: parent job query failed, error=' + IntToStr(DLLGetLastError));
      Exit;
    end;
    if InJob = 0 then
    begin
      Log('NovaLink update: parent not in named guard job');
      Exit;
    end;
    { Use a real process handle rather than a pseudo handle across the DLL ABI. }
    W := OpenProcessForUpdate($1000, False, UpdateCurrentProcessId); { PROCESS_QUERY_LIMITED_INFORMATION }
    if W = 0 then
    begin
      Log('NovaLink update: cannot open worker process, error=' + IntToStr(DLLGetLastError));
      Exit;
    end;
    try
      InJob := 1;
      if UpdateProcessInJob(W, J, InJob) = 0 then
      begin
        Log('NovaLink update: worker job query failed, error=' + IntToStr(DLLGetLastError));
        Exit;
      end;
      if InJob <> 0 then
      begin
        Log('NovaLink update: worker belongs to NovaLink guard job');
        Exit;
      end;
    finally
      CloseUpdateHandle(W);
    end;
  finally
    { Release our query handle BEFORE allowing parent to close, so its job
      retains the original kill-on-last-handle-close semantics. }
    CloseUpdateHandle(J);
  end;
  Log('NovaLink update: worker outside NovaLink guard job');
  Result := SignalHandoffEvent('');
  if Result then Log('NovaLink update: elevated worker ready');
end;

function PrepareNovaLinkUpdate(var NeedsRestart: Boolean): String;
var
  ParentPid: Integer;
  H: THandle;
  WaitResult: LongWord;
  Existing: String;
begin
  Result := '';
  if not IsNovaLinkUpdate then Exit;
  if not WizardSilent then
  begin
    Result := CustomMessage('UpdatePathFailed');
    Exit;
  end;
  if not RegQueryStringValue(HKLM64,
    'Software\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1',
    'InstallLocation', Existing) then
  begin
    Result := CustomMessage('UpdatePathFailed');
    Exit;
  end;
  if (CompareText(AddBackslash(Existing), AddBackslash(ExpandConstant('{app}'))) <> 0) or
     (not FileExists(ExpandConstant('{app}\{#AppExeName}'))) then
  begin
    Result := CustomMessage('UpdatePathFailed');
    Exit;
  end;
  ParentPid := StrToIntDef(ExpandConstant('{param:NOVALINKPID|0}'), 0);
  if ParentPid <= 0 then
  begin
    Result := CustomMessage('UpdateWaitFailed');
    Exit;
  end;
  H := OpenProcessForUpdate($00101000, False, ParentPid); { SYNCHRONIZE + PROCESS_QUERY_LIMITED_INFORMATION }
  if H = 0 then
  begin
    Log('NovaLink update: cannot open parent process, error=' + IntToStr(DLLGetLastError));
    Result := CustomMessage('UpdateWaitFailed');
    Exit;
  end;
  try
    if not ConfirmUpdateWorker(H) then
    begin
      Result := CustomMessage('UpdateWaitFailed');
      Exit;
    end;
    WaitResult := WaitForUpdateProcess(H, 60000);
    Log('NovaLink update: parent wait result=' + IntToStr(WaitResult));
    if WaitResult <> 0 then Result := CustomMessage('UpdateWaitFailed');
  finally
    CloseUpdateHandle(H);
  end;
  { Only the client that successfully completed its launch handoff creates
    this marker. This is a coordination signal, not a trust credential. }
  if (Result = '') and (not FileExists(ExpandConstant('{srcexe}') + '.ready')) then
    Result := CustomMessage('UpdateWaitFailed');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  try
    Result := PrepareNovaLinkUpdate(NeedsRestart);
    if IsNovaLinkUpdate and (Result <> '') then
    begin
      if SignalHandoffEvent('.Failed') then Log('NovaLink update: failure signaled');
    end;
  except
    if IsNovaLinkUpdate then
    begin
      if SignalHandoffEvent('.Failed') then Log('NovaLink update: exception signaled');
    end;
    RaiseException(GetExceptionMessage);
  end;
end;

procedure DeinitializeSetup;
begin
  { Also cover cancellation before PrepareToInstall. Once the parent has
    exited the event no longer exists; this is a harmless best effort. }
  if IsNovaLinkUpdate then
  begin
    if SignalHandoffEvent('.Failed') then Log('NovaLink update: setup ended before handoff completed');
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
  begin
    ExtractTemporaryFile('nl-service.exe');
    ExtractTemporaryFile('nl-service-xray.exe');
    ExtractTemporaryFile('nl-service-wintun.dll');
    if not RunLifecycle('install', 'no') then
    begin
      SuppressibleMsgBox(CustomMessage('ServiceFailure'), mbError, MB_OK, IDOK);
      Abort;
    end;
  end;
  if (CurStep = ssDone) and IsNovaLinkUpdate then
  begin
    if not RunLifecycle('relaunch', 'no') then
      MsgBox(CustomMessage('UpdateRestartFailed'), mbInformation, MB_OK);
  end;
end;

procedure InitializeWizard;
begin
  if IsNovaLinkUpdate then
  begin
    WizardForm.Caption := CustomMessage('UpdateInstalling');
    WizardForm.PageNameLabel.Caption := CustomMessage('UpdateInstalling');
  end;
  { Native controls retain all built-in path validation and keyboard behavior. }
  WizardForm.SelectDirBitmapImage.Visible := False;
  WizardForm.SelectDirLabel.Left := WizardForm.DirEdit.Left;
  WizardForm.SelectDirLabel.Width := WizardForm.SelectDirPage.ClientWidth -
    WizardForm.DirEdit.Left - ScaleX(8);
  WizardForm.SelectDirLabel.Font.Style := [fsBold];
  WizardForm.SelectDirBrowseLabel.Visible := False;
end;

procedure CurPageChanged(CurPageID: Integer);
var
  Margin, ContentWidth: Integer;
begin
  if (CurPageID = wpInstalling) and IsNovaLinkUpdate then
  begin
    WizardForm.PageNameLabel.Caption := CustomMessage('UpdateInstalling');
    WizardForm.PageDescriptionLabel.Caption := FmtMessage(CustomMessage('UpdateInstallingLabel'), ['{#AppVersion}']);
  end;
  if CurPageID = wpFinished then
  begin
    { Use the full page, not the old 164:314 illustration column. }
    Margin := ScaleX(20);
    ContentWidth := WizardForm.FinishedPage.ClientWidth - 2 * Margin;
    WizardForm.WizardBitmapImage2.Visible := False;
    WizardForm.FinishedHeadingLabel.Left := Margin;
    WizardForm.FinishedHeadingLabel.Width := ContentWidth;
    WizardForm.FinishedLabel.Left := Margin;
    WizardForm.FinishedLabel.Width := ContentWidth;
    WizardForm.RunList.Left := Margin;
    WizardForm.RunList.Width := ContentWidth;
    WizardForm.YesRadio.Left := Margin;
    WizardForm.YesRadio.Width := ContentWidth;
    WizardForm.NoRadio.Left := Margin;
    WizardForm.NoRadio.Width := ContentWidth;
  end;
end;

procedure InitializeUninstallProgressForm;
var
  F: TUninstallProgressForm;
  Page: TNewNotebookPage;
  Check: TNewCheckBox;
  Hint, SectionTitle: TNewStaticText;
  RemoveButton: TNewButton;
  SavedName, SavedDescription: String;
  SavedCancelEnabled, SavedCancelDefault, SavedCancelCancel: Boolean;
  SavedCancelResult, ModalChoice: Integer;
  SavedStatusVisible, SavedProgressVisible: Boolean;
begin
  DeleteUserData := False;
  RemovalConfirmed := False;
  { Silent uninstall must never purge user settings. }
  if UninstallSilent then
  begin
    RemovalConfirmed := True;
    Exit;
  end;

  F := UninstallProgressForm;
  SavedName := F.PageNameLabel.Caption;
  SavedDescription := F.PageDescriptionLabel.Caption;
  SavedCancelEnabled := F.CancelButton.Enabled;
  SavedCancelDefault := F.CancelButton.Default;
  SavedCancelCancel := F.CancelButton.Cancel;
  SavedCancelResult := F.CancelButton.ModalResult;

  { Reuse the native page so its background follows the actual theme.
    Do not create a notebook page with a default light background. }
  Page := F.InstallingPage;
  F.InnerNotebook.ActivePage := Page;
  SavedStatusVisible := F.StatusLabel.Visible;
  SavedProgressVisible := F.ProgressBar.Visible;
  F.StatusLabel.Visible := False;
  F.ProgressBar.Visible := False;

  SectionTitle := TNewStaticText.Create(Page);
  SectionTitle.Parent := Page;
  SectionTitle.Left := F.StatusLabel.Left;
  SectionTitle.Top := F.StatusLabel.Top + ScaleY(8);
  SectionTitle.Width := Page.ClientWidth - SectionTitle.Left - ScaleX(8);
  SectionTitle.AutoSize := False;
  SectionTitle.Height := ScaleY(22);
  SectionTitle.Font.Style := [fsBold];
  SectionTitle.Caption := CustomMessage('RemoveDataSection');

  Check := TNewCheckBox.Create(Page);
  Check.Parent := Page;
  Check.Left := F.StatusLabel.Left;
  Check.Top := SectionTitle.Top + SectionTitle.Height + ScaleY(8);
  Check.Width := Page.ClientWidth - Check.Left - ScaleX(8);
  Check.Anchors := [akLeft, akTop, akRight];
  Check.Height := ScaleY(28);
  Check.Caption := CustomMessage('RemoveDataCheck');
  Check.Checked := False;

  Hint := TNewStaticText.Create(Page);
  Hint.Parent := Page;
  Hint.Left := Check.Left;
  Hint.Top := Check.Top + Check.Height + ScaleY(8);
  Hint.Width := Check.Width;
  Hint.Anchors := [akLeft, akTop, akRight];
  Hint.AutoSize := False;
  Hint.WordWrap := True;
  Hint.ShowAccelChar := False;
  Hint.Height := ScaleY(72);
  Hint.Caption := CustomMessage('RemoveDataHint');

  RemoveButton := TNewButton.Create(F);
  RemoveButton.Parent := F.CancelButton.Parent;
  RemoveButton.Width := F.CancelButton.Width + ScaleX(24);
  RemoveButton.Height := F.CancelButton.Height;
  RemoveButton.Left := F.CancelButton.Left - RemoveButton.Width - ScaleX(8);
  RemoveButton.Top := F.CancelButton.Top;
  RemoveButton.Anchors := F.CancelButton.Anchors;
  RemoveButton.Caption := CustomMessage('ContinueRemoval');
  RemoveButton.ModalResult := mrOk;

  F.PageNameLabel.Caption := CustomMessage('RemoveDataTitle');
  F.PageDescriptionLabel.Caption := CustomMessage('RemoveDataText');
  F.CancelButton.Enabled := True;
  F.CancelButton.Cancel := True;
  F.CancelButton.Default := True;
  F.CancelButton.ModalResult := mrCancel;
  F.ActiveControl := F.CancelButton;

  { Reuse the actual progress form. Only explicit confirmation may proceed. }
  ModalChoice := F.ShowModal;
  if ModalChoice <> mrOk then Abort;

  DeleteUserData := Check.Checked;
  F.InnerNotebook.ActivePage := F.InstallingPage;
  F.PageNameLabel.Caption := SavedName;
  F.PageDescriptionLabel.Caption := SavedDescription;
  F.CancelButton.Enabled := SavedCancelEnabled;
  F.CancelButton.Default := SavedCancelDefault;
  F.CancelButton.Cancel := SavedCancelCancel;
  F.CancelButton.ModalResult := SavedCancelResult;
  RemoveButton.Free;
  Hint.Free;
  Check.Free;
  SectionTitle.Free;
  F.StatusLabel.Visible := SavedStatusVisible;
  F.ProgressBar.Visible := SavedProgressVisible;

  RemovalConfirmed := True;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Purge: String;
begin
  if CurUninstallStep = usUninstall then
  begin
    if not RemovalConfirmed then Abort;
    Purge := 'no';
    if DeleteUserData then Purge := 'yes';
    if not RunLifecycle('remove', Purge) then
    begin
      SuppressibleMsgBox(CustomMessage('ServiceFailure'), mbError, MB_OK, IDOK);
      Abort;
    end;
  end;
end;
