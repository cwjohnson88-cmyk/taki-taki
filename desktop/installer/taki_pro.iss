; Inno Setup script — Taki·Taki Desktop Pro installer.
; Produces a single signed .exe installer customers double-click. Build with the
; free Inno Setup compiler (https://jrsoftware.org/isinfo.php):
;   "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" taki_pro.iss
; See BUILD_INSTALLER.md for the full pipeline (build app -> freeze engines ->
; compile -> sign).

#define AppName "Taki·Taki Desktop Pro"
#define AppVersion "1.2.0"
#define Publisher "Practical Path"
#define AppExe "translation_app.exe"

; --- Paths (relative to this .iss) -----------------------------------------
; Flutter release bundle: exe + DLLs + data\ (built by `flutter build windows --release`).
#define ReleaseDir "..\..\app\build\windows\x64\runner\Release"
; Offline engine servers + launcher + (frozen) runtime. See BUILD_INSTALLER.md.
#define EnginesDir "..\dist_engines"

[Setup]
AppId={{7E1C4B9A-2F3D-4A67-9B1E-TAKI0PRO0001}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#Publisher}
AppPublisherURL=https://practicalpathpdfs.com
DefaultDirName={autopf}\TakiTaki Pro
DefaultGroupName=Taki·Taki Pro
DisableProgramGroupPage=yes
OutputBaseFilename=TakiTakiPro-Setup-{#AppVersion}
OutputDir=output
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
; Per-machine install (company-wide) needs admin; the offline license is entered
; in-app on first run.
PrivilegesRequired=admin

; --- Code signing (uncomment once you have a cert; see BUILD_INSTALLER.md) ---
; SignTool=signtool $f
; SignedUninstaller=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"

[Files]
; The Flutter app (whole Release folder, recursively).
; Exclude dev-only artifacts that the whisper SDK leaves in the bundle (C++
; headers + import libs + cmake) — customers never need them.
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion; Excludes: "\include\*,\lib\*"
; The offline engines + launcher (populated by the build pipeline).
Source: "{#EnginesDir}\*"; DestDir: "{app}\engines"; Flags: recursesubdirs createallsubdirs ignoreversion; Check: DirExists(ExpandConstant('{#EnginesDir}'))

; NOTE (v1 = app-only, cloud-powered): shortcuts launch the app directly. When
; the offline engine pack is bundled (embeddable Python + models under
; dist_engines), switch these to launch "{app}\engines\Taki-Taki.vbs" via
; wscript so the local MT/STT/TTS servers start first.
[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
; FIREWALL: Phone Link binds a TCP listener + UDP beacon so phones on the same
; Wi-Fi can find the counter. Without an inbound rule, Windows Defender pops a
; prompt on first use — and if the operator isn't a local admin (or clicks
; Cancel) the socket stays blocked: phones SEE the host in their list and every
; connect silently times out. The installer already runs elevated, so add the
; rule here. runasoriginaluser is deliberately NOT used — netsh needs admin.
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""{#AppName}"" dir=in action=allow program=""{app}\{#AppExe}"" enable=yes profile=private,domain"; Flags: runhidden; StatusMsg: "Allowing Phone Link through the firewall..."
Filename: "{app}\{#AppExe}"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
; Leave no orphan rule behind.
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""{#AppName}"""; Flags: runhidden
