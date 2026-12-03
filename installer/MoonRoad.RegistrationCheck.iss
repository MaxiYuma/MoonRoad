; MR-06C6C: isolated per-user registration/shortcut fixture. Not a product installer.
#include "MoonRoad.Identity.inc"
#define AppRoot AddBackslash(SourcePath) + ".."
[Setup]
AppId={#MRFixtureAppId}
AppName={#MRFixtureName}
AppVersion={#MRProductVersion}
AppPublisher={#MRPublisher}
AppPublisherURL={#MRProductURL}
AppSupportURL={#MRProductURL}/issues
AppUpdatesURL={#MRProductURL}/releases
DefaultDirName={localappdata}\{#MRFixtureName}
DefaultGroupName={#MRFixtureName}
DisableProgramGroupPage=yes
DisableDirPage=yes
UsePreviousAppDir=no
UsePreviousGroup=no
UsePreviousTasks=no
PrivilegesRequired=lowest
SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0
OutputDir={#AppRoot}\build\mr06c6c
OutputBaseFilename=MoonRoad-RegistrationCheck-0.9.10-x64
SetupIconFile={#AppRoot}\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\moonroad.ico
UninstallDisplayName={#MRFixtureName}
Uninstallable=yes
CreateUninstallRegKey=yes
CloseApplications=no
RestartApplications=no
AllowCancelDuringInstall=no
SetupLogging=yes
Compression=lzma2
[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"
[CustomMessages]
russian.DesktopShortcut=Создать тестовый ярлык на рабочем столе
english.DesktopShortcut=Create a test desktop shortcut
[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopShortcut}"; Flags: unchecked
[Files]
Source: "{#AppRoot}\windows\runner\resources\app_icon.ico"; DestDir: "{app}"; DestName: "moonroad.ico"; Flags: ignoreversion
Source: "{#AppRoot}\installer\MoonRoad.RegistrationFixture.txt"; DestDir: "{app}"; DestName: "RegistrationFixture.txt"; Flags: ignoreversion
[Icons]
Name: "{userprograms}\{#MRFixtureName}\MoonRoad Registration Check"; Filename: "{app}\RegistrationFixture.txt"; WorkingDir: "{app}"; IconFilename: "{app}\moonroad.ico"
Name: "{userdesktop}\{#MRFixtureName}"; Filename: "{app}\RegistrationFixture.txt"; WorkingDir: "{app}"; IconFilename: "{app}\moonroad.ico"; Tasks: desktopicon
[Code]
function InitializeSetup(): Boolean;
begin
  Result := (not IsAdmin) and (ExpandConstant('{param:MRCHECK|0}') = '1');
end;
function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := 'MR-06C6C fixture destination or registration is not clean.';
  if CompareText(ExpandConstant('{app}'), ExpandConstant('{localappdata}\{#MRFixtureName}')) <> 0 then Exit;
  if DirExists(ExpandConstant('{app}')) or FileExists(ExpandConstant('{app}')) then Exit;
  if RegKeyExists(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{#MRFixtureAppId}_is1') then Exit;
  if DirExists(ExpandConstant('{userprograms}\{#MRFixtureName}')) then Exit;
  if FileExists(ExpandConstant('{userdesktop}\{#MRFixtureName}.lnk')) then Exit;
  Result := '';
end;
