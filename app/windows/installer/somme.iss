; The Windows installer, made with Inno Setup by the release workflow:
;   ISCC /DAppVersion=0.7.1 /DSourceDir=<the built Somme folder> /DOutputDir=<dist> somme.iss
; It installs for the person running it, in their own programs folder, so it
; needs no administrator. Uninstalling takes Somme out of login and Open With
; and leaves the person's hosts, keys and settings where they are.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\build\installer"
#endif

[Setup]
; Never change this: Windows knows an installed Somme by it.
AppId={{3350CC40-9575-49C4-A823-4857E49B4091}
AppName=Somme
AppVersion={#AppVersion}
AppVerName=Somme {#AppVersion}
AppPublisher=Somme
AppPublisherURL=https://github.com/kahflane/Somme
AppSupportURL=https://github.com/kahflane/Somme/issues
AppUpdatesURL=https://github.com/kahflane/Somme/releases
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\Somme
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputDir}
OutputBaseFilename=Somme-{#AppVersion}-windows-x86_64-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Somme.exe
UninstallDisplayName=Somme
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
; A running Somme, its background service included, is closed first, so
; its files can be replaced.
CloseApplications=force
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Somme"; Filename: "{app}\Somme.exe"
Name: "{autodesktop}\Somme"; Filename: "{app}\Somme.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Somme.exe"; Description: "{cm:LaunchProgram,Somme}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
; Out of login and Open With; the data stays.
Filename: "{app}\Somme.exe"; Parameters: "--uninstall"; Flags: runhidden waituntilterminated; RunOnceId: "SommeUninstall"
; The background service may still run from these files.
Filename: "{sys}\taskkill.exe"; Parameters: "/F /T /IM Somme.exe"; Flags: runhidden waituntilterminated; RunOnceId: "SommeStop"
