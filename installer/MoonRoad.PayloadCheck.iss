; MR-06C1: compile-only packaging checkpoint. No installation permitted.
#define AppName "MoonRoad"
#define AppVersion "0.9.10"
#define AppRoot AddBackslash(SourcePath) + ".."
#define ReleaseDir AppRoot + "\build\windows\x64\runner\Release"
#define ServiceHash GetSHA256OfFile(ReleaseDir + "\service\MoonRoad.Service.exe")
#define XrayHash GetSHA256OfFile(ReleaseDir + "\core\xray.exe")
#define WintunHash GetSHA256OfFile(ReleaseDir + "\core\wintun.dll")

[Setup]
AppId=MoonRoad.MR06C1.PayloadCheck
AppName={#AppName} Payload Check
AppVersion={#AppVersion}
AppPublisher=MoonRoad
DefaultDirName={localappdata}\MoonRoad-MR06C1-PayloadCheck
DisableProgramGroupPage=yes
UsePreviousAppDir=no
OutputDir={#AppRoot}\build\mr06c1
OutputBaseFilename=MoonRoad-PayloadCheck-0.9.10-x64
SetupIconFile={#AppRoot}\windows\runner\resources\app_icon.ico
Compression=lzma2/max
SolidCompression=yes
SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0
PrivilegesRequired=lowest
Uninstallable=no
CreateUninstallRegKey=no
CloseApplications=no
RestartApplications=no

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
; Service binaries will only be extracted by a future verified lifecycle.
Source: "{#ReleaseDir}\service\MoonRoad.Service.exe"; DestName: "mr-service.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\xray.exe"; DestName: "mr-service-xray.exe"; Flags: dontcopy
Source: "{#ReleaseDir}\core\wintun.dll"; DestName: "mr-service-wintun.dll"; Flags: dontcopy
Source: "{#ReleaseDir}\MoonRoad.Service.DesktopBridge.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\MoonRoad.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#ReleaseDir}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#ReleaseDir}\THIRD_PARTY_LICENSES.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#AppRoot}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#AppRoot}\COPYRIGHT.md"; DestDir: "{app}"; Flags: ignoreversion

[Code]
function InitializeSetup(): Boolean;
begin
  { No switch or argument can enable installation in this checkpoint. }
  Result := False;
end;
