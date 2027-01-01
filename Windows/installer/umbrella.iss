#define AppName "Umbrella VPN"
#define AppNameEn "Umbrella VPN"
#define AppVersion "1.1.0-beta.2"
#define AppPublisher "Armin Soft"
#define AppExe "UmbrellaVPN.exe"
#define AppId "{{8F3D2C41-7B5E-4A19-9C6D-2E4F1A7B8C90}"
#define ReleaseDir "..\build\windows\x64\runner\Release"

[Setup]
AppId={#AppId}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL=https://user.umbrella-server.ir/
AppSupportURL=https://t.me/umbrella_support
AppUpdatesURL=https://github.com/armin-soft/Umbrella-VPN-Releases/releases
DefaultDirName={autopf}\Umbrella VPN
DefaultGroupName={#AppName}
UninstallDisplayName={#AppName}
UninstallDisplayIcon={app}\{#AppExe}
OutputDir=output
OutputBaseFilename=UmbrellaVPN-Setup-{#AppVersion}-x64
SetupIconFile=..\windows\runner\resources\app_icon.ico
WizardImageAlphaFormat=defined
WizardImageFile=wizard-image.bmp,wizard-image-200.bmp
WizardSmallImageFile=wizard-small.bmp,wizard-small-150.bmp,wizard-small-200.bmp,wizard-small-250.bmp
Compression=lzma2/fast
SolidCompression=no
WizardStyle=modern
DisableProgramGroupPage=yes
DisableWelcomePage=no
CloseApplications=force
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no
#ifdef SignTool
SignTool=signtool
SignedUninstaller=yes
#endif
MinVersion=10.0
SetupArchitecture=x64
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
VersionInfoVersion=1.1.0.0
VersionInfoCompany={#AppPublisher}
VersionInfoDescription={#AppNameEn} Setup
VersionInfoProductName={#AppNameEn}
VersionInfoProductVersion=1.1.0.0

[Languages]
Name: "english"

[Tasks]
Name: "desktopicon"
Name: "autostart"

[Files]
Source: "{#ReleaseDir}\*"
Source: "redist\VC_redist.x64.exe"

[Icons]
Name: "{group}\{#AppName}"
Name: "{group}\Uninstall {#AppNameEn}"
Name: "{autodesktop}\{#AppName}"

[Registry]
Root: HKCU

[Run]
Filename: "{tmp}\VC_redist.x64.exe"
Filename: "{app}\{#AppExe}"

[InstallDelete]
Type: filesandordirs

[UninstallDelete]
Type: filesandordirs
