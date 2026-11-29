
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

VersionInfoVersion=0.9.9.79
VersionInfoProductName=NovaLink
VersionInfoDescription=NovaLink Setup
VersionInfoCompany=NovaLink
VersionInfoCopyright=Copyright 2026 MaxiYuma

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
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
end;

procedure InitializeWizard;
begin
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
