[Setup]
AppName=TV Remote
AppVersion=1.0.0
DefaultDirName={autopf}\TV Remote
DefaultGroupName=TV Remote
OutputDir=installer_out
OutputBaseFilename=TVRemote-Setup
Compression=lzma
SolidCompression=yes
ArchitecturesInstallIn64BitMode=x64
PrivilegesRequired=lowest
UninstallDisplayIcon={app}\tv_remote.exe

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

Source: "vc_redist.x64.exe"; DestDir: "{tmp}"; Flags: deleteafterinstall

[Icons]
Name: "{group}\TV Remote"; Filename: "{app}\tv_remote.exe"
Name: "{autodesktop}\TV Remote"; Filename: "{app}\tv_remote.exe"

[Run]
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "Installing Microsoft Visual C++ runtime..."; Flags: waituntilterminated
Filename: "{app}\tv_remote.exe"; Description: "Launch TV Remote"; Flags: nowait postinstall skipifsilent
