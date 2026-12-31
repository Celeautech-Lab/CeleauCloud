; Windows installer, built by CI:  ISCC /DAppVersion=x.y.z installer\celeaucloud.iss
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{6F1C9B52-3E0A-4D8E-9C41-7B2A5D90E3F8}
AppName=CeleauCloud
AppVersion={#AppVersion}
AppPublisher=Celeautech Lab
DefaultDirName={autopf}\CeleauCloud
DisableProgramGroupPage=yes
; Per-user installation: no administrator rights needed.
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
CloseApplications=yes
ChangesAssociations=yes
Compression=lzma2
SolidCompression=yes
OutputDir=..
OutputBaseFilename=CeleauCloud-windows-x64-setup
UninstallDisplayIcon={app}\celeau_cloud.exe

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\CeleauCloud"; Filename: "{app}\celeau_cloud.exe"
Name: "{autodesktop}\CeleauCloud"; Filename: "{app}\celeau_cloud.exe"; Tasks: desktopicon

[Registry]
; Exported settings: their icon, and a double-click offers to import them.
Root: HKA; Subkey: "Software\Classes\.celeaucloud"; ValueType: string; ValueData: "CeleauCloud.settings"; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKA; Subkey: "Software\Classes\CeleauCloud.settings"; ValueType: string; ValueData: "CeleauCloud settings"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\CeleauCloud.settings\DefaultIcon"; ValueType: string; ValueData: "{app}\celeau_cloud.exe,0"
Root: HKA; Subkey: "Software\Classes\CeleauCloud.settings\shell\open\command"; ValueType: string; ValueData: """{app}\celeau_cloud.exe"" ""%1"""

[Run]
Filename: "{app}\celeau_cloud.exe"; Description: "Launch CeleauCloud"; Flags: nowait postinstall skipifsilent
