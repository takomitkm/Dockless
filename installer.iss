; ============================================================
; Dockless - per-user installer (no UAC, no admin)
; ============================================================
; The installer only copies files into the current user's profile:
;   {localappdata}\Programs\Dockless        application files
;   {localappdata}\Dockless\data\...        VM disk / logs / state (runtime)
;   {localappdata}\Dockless\config          user config (runtime)
;
; It never:
;   * installs or removes a TAP driver
;   * runs gen-tap.ps1 / uninstall-tap.ps1
;   * writes HKLM (no DOCKER_HOST, no system PATH)
;   * edits the system hosts file
;   * sets RUNASADMIN
;   * requests elevation of any kind
;
; Layout installed (identical to the portable ZIP):
;   {app}\Dockless.exe
;   {app}\qemu\...
;   {app}\scripts\start_vm.bat, poweroff_vm.bat
;   {app}\kernel\vmlinuz-virt, initramfs-virt
;   {app}\guest\alpine.qcow2, guest-provision.sh
;   {app}\config.xml
; ============================================================

#ifndef SourceRoot
  #define SourceRoot "."
#endif

[Setup]
AppName=Dockless
AppVersion=1.0.2
AppPublisher=Dockless
UninstallDisplayName=Dockless
WizardStyle=modern
; Per-user install. This is what keeps the UAC prompt away.
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\Dockless
DefaultGroupName=Dockless
DisableProgramGroupPage=no
OutputDir=Output
OutputBaseFilename=Dockless_Setup
SetupIconFile={#SourceRoot}\icon.ico
LicenseFile={#SourceRoot}\LICENSE
ArchitecturesInstallIn64BitMode=x64
Compression=lzma2/max
SolidCompression=yes

[Files]
; Application + emulator + guest assets. Everything is read-only input;
; writable runtime state is created under {localappdata}\Dockless at run time.
Source: "{#SourceRoot}\Dockless.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceRoot}\qemu\*"; DestDir: "{app}\qemu"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#SourceRoot}\scripts\*"; DestDir: "{app}\scripts"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#SourceRoot}\kernel\*"; DestDir: "{app}\kernel"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#SourceRoot}\guest\*"; DestDir: "{app}\guest"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#SourceRoot}\config.xml"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceRoot}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

[Dirs]
; Runtime data directories, owned by the current user. Created before
; first launch so the app never needs write access to {app}.
Name: "{localappdata}\Dockless\data\vm"
Name: "{localappdata}\Dockless\data\disks"
Name: "{localappdata}\Dockless\data\logs"
Name: "{localappdata}\Dockless\data\state"
Name: "{localappdata}\Dockless\config"

[Icons]
; Current user's start menu and desktop only.
Name: "{userprograms}\Dockless"; Filename: "{app}\Dockless.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\Dockless"; Filename: "{app}\Dockless.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Run]
Filename: "{app}\Dockless.exe"; Description: "{cm:LaunchProgram,Dockless}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Remove runtime data owned by this per-user install. Nothing here needs admin.
Type: filesandordirs; Name: "{localappdata}\Dockless\data"
Type: filesandordirs; Name: "{localappdata}\Dockless\config"
Type: files; Name: "{localappdata}\Dockless\sshkeys_vm"

[Code]
// No CurStepChanged / CurUninstallStepChanged logic at all: the old
// implementation edited HKLM PATH and the system hosts file, both of which
// are incompatible with a per-user, no-UAC installation.
