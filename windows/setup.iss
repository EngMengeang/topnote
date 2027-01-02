; The installer. It needs no administrator: TopNote goes into the user's own folder.
[Setup]
AppId={{6D7A1E0B-3B7B-4C39-9C55-7F0B1C8E2A41}
AppName=TopNote
AppVersion=2.7.1
AppPublisher=EngMengeang
AppPublisherURL=https://github.com/EngMengeang/topnote
DefaultDirName={localappdata}\Programs\TopNote
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\build
OutputBaseFilename=TopNote-Setup
SetupIconFile=icon.ico
UninstallDisplayIcon={app}\TopNote.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
AppMutex=TopNote.app.one
[InstallDelete]
Type: filesandordirs; Name: "{app}\app"
Type: filesandordirs; Name: "{app}\python"
[Files]
Source: "..\build\TopNote\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion
[Icons]
Name: "{autoprograms}\TopNote"; Filename: "{app}\TopNote.exe"
Name: "{autodesktop}\TopNote"; Filename: "{app}\TopNote.exe"
[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "TopNote"; Flags: uninsdeletevalue dontcreatekey
[Run]
Filename: "{app}\TopNote.exe"; Parameters: "--prepare"; StatusMsg: "Getting TopNote ready..."; Flags: runhidden
Filename: "{app}\TopNote.exe"; Description: "Open TopNote"; Flags: nowait postinstall skipifsilent
