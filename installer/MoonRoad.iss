; Production installer project (integration gate closed). Generated explicit
; payload list replaces the marker below. Build via Build-MoonRoadInstaller.ps1.
; Do not publish the resulting candidate or remove InitializeSetup's refusal.
#include "MoonRoad.Identity.inc"
[Setup]
AppId={#MRProductionAppId}
AppName={#MRProductName}
AppVersion={#MRReleaseVersion}
AppPublisher={#MRPublisher}
AppPublisherURL={#MRProductURL}
AppSupportURL={#MRProductURL}/issues
AppUpdatesURL={#MRProductURL}/releases
DefaultDirName={autopf}\MoonRoad
DefaultGroupName=MoonRoad
DisableProgramGroupPage=yes
UsePreviousAppDir=no
UsePreviousGroup=no
UsePreviousTasks=no
PrivilegesRequired=admin
SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0
OutputDir=.
OutputBaseFilename=MoonRoad-Setup-Candidate-1.0.0-x64
SetupIconFile=app_icon.ico
UninstallDisplayIcon={app}\{#MRExeName}
UninstallDisplayName={#MRProductName}
Uninstallable=yes
; Registration belongs to the protected coordinator, not native setup.
CreateUninstallRegKey=no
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
VersionInfoVersion=1.0.0.82
VersionInfoProductName=MoonRoad
VersionInfoDescription=MoonRoad Setup
VersionInfoCompany=MoonRoad
[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"
[CustomMessages]
russian.DesktopShortcut=Создать ярлык на рабочем столе
english.DesktopShortcut=Create a desktop shortcut
russian.InstallationBlocked=Установка пока недоступна: интеграция миграции не завершена.
english.InstallationBlocked=Installation is disabled: migration integration is incomplete.
russian.RemoveDataTitle=Удаление MoonRoad
english.RemoveDataTitle=Uninstall MoonRoad
russian.RemoveDataText=MoonRoad и его компоненты будут удалены с компьютера.
english.RemoveDataText=MoonRoad and its components will be removed from your computer.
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
russian.ServiceFailure=Не удалось обработать сетевые компоненты MoonRoad. Закройте приложение через трей, убедитесь, что VPN отключён, и проверьте журнал установки.
english.ServiceFailure=Could not process MoonRoad network components. Exit the app via the tray, make sure the VPN is disconnected, and review the setup log.
[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopShortcut}"; Flags: unchecked
[Files]
; @MR_PAYLOAD_ENTRIES@
[Icons]
Name: "{group}\MoonRoad"; Filename: "{app}\{#MRExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\MoonRoad"; Filename: "{app}\{#MRExeName}"; WorkingDir: "{app}"; Tasks: desktopicon
[Code]
var
  DeleteUserData: Boolean;
  RemovalConfirmed: Boolean;
#include "MoonRoad.UninstallPayload.inc"
function InitializeSetup(): Boolean;
begin
  { No argument enables installation. Shared AppId must not be changed yet. }
  Result := False;
  Log('MoonRoad: permanent install blocked; joint commit and uninstall takeover pending.');
end;


function MRPSQuote(S: String): String;
begin
  StringChangeEx(S, #39, #39#39, True);
  Result := #39 + S + #39;
end;

function RunMoonRoadUninstall(const Purge: String): Boolean;
var
  Params, AppDir, Uninstaller: String;
  Code: Integer;
begin
  Result := False;
  AppDir := ExpandConstant('{app}');
  Uninstaller := ExpandConstant('{uninstallexe}');
  if (Pos('"', AppDir + Uninstaller) > 0) or
     (Pos(#8216, AppDir + Uninstaller) > 0) or (Pos(#8217, AppDir + Uninstaller) > 0) or
     (Pos(#13, AppDir + Uninstaller) > 0) or (Pos(#10, AppDir + Uninstaller) > 0) then Exit;
  Params := '-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -Command "' +
    '$ms=[IO.MemoryStream]::new([Convert]::FromBase64String(' + MRPSQuote(MRUninstallPayload) + '));' +
    '$gz=[IO.Compression.GZipStream]::new($ms,[IO.Compression.CompressionMode]::Decompress);' +
    '$sr=[IO.StreamReader]::new($gz,[Text.Encoding]::UTF8);' +
    '& ([scriptblock]::Create($sr.ReadToEnd())) ' + MRPSQuote(AppDir) + ' ' + MRPSQuote(Uninstaller) + ' ' +
    MRPSQuote(MRUninstallServiceHash) + ' ' + MRPSQuote(MRUninstallAppHash) + ' ' + MRPSQuote(Purge) + '"';
  Code := -1;
  Result := ExecAndLogOutput(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    Params, ExpandConstant('{sys}'), SW_HIDE, ewWaitUntilTerminated, Code, nil);
  Result := Result and (Code = 0);
  Log('MoonRoad uninstall worker exit=' + IntToStr(Code));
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
  { Silent removal defaults to preserving data; explicit MR frontend consent may opt in. }
  if UninstallSilent then
  begin
    DeleteUserData := CompareText(ExpandConstant('{param:MRPURGE|no}'), 'yes') = 0;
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
    if not RunMoonRoadUninstall(Purge) then
    begin
      SuppressibleMsgBox(CustomMessage('ServiceFailure'), mbError, MB_OK, IDOK);
      Abort;
    end;
  end;
  if CurUninstallStep = usPostUninstall then
  begin
    if not RunMoonRoadUninstall('finalize') then
      SuppressibleMsgBox(CustomMessage('ServiceFailure'), mbError, MB_OK, IDOK);
  end;
end;
