; Інсталятор Pulse (Inno Setup 6).
; Збірка: спочатку `flutter build windows --release`, потім
;   iscc installer\pulse.iss
; Результат: build\installer\Pulse-Setup-<версія>.exe

#define AppName "Pulse"
#define AppVersion "0.4.3"
#define AppPublisher "Pulse"
#define AppExe "pulse.exe"
#define BuildDir "..\build\windows\x64\runner\Release"

[Setup]
AppId={{6C1E7A52-3F0B-4C1B-9E52-8B5A0F1D2C77}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
; Встановлення без прав адміністратора (у профіль користувача), але можна обрати для всіх.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir=..\build\installer
OutputBaseFilename=Pulse-Setup-{#AppVersion}
SetupIconFile=..\assets\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2/ultra
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Pulse може ховатися в трей і не закриватися на прохання Restart Manager —
; тому закриваємо його самі (див. [Code]), а стандартний механізм вимикаємо.
CloseApplications=no

[Languages]
Name: "ukrainian"; MessagesFile: "compiler:Languages\Ukrainian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

; Бібліотека користувача (%APPDATA%\Pulse) навмисно НЕ видаляється при деінсталяції,
; щоб не втратити музику й плейлисти.

[Code]
// Закриває запущений Pulse (навіть якщо він згорнутий у трей) перед встановленням/видаленням.
procedure ClosePulse();
var
  Code: Integer;
  ExePath: String;
begin
  ExePath := ExpandConstant('{app}\{#AppExe}');
  // 1) Ввічливо: запущена копія отримає --quit, збереже стан і завершиться.
  if FileExists(ExePath) then
  begin
    Exec(ExePath, '--quit', '', SW_HIDE, ewWaitUntilTerminated, Code);
    Sleep(2500);
  end;
  // 2) Якщо не завершився — примусово.
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM {#AppExe}', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(500);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  ClosePulse();
  Result := '';
end;

function InitializeUninstall(): Boolean;
begin
  ClosePulse();
  Result := True;
end;
