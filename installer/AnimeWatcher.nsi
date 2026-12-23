; AnimeWatcher Windows installer (NSIS 3)
;
; Build with installer\build-installer.ps1, or directly:
;   makensis /DSTAGE_DIR=C:\path\to\dist\AnimeWatcher-1.0.0-win64 ^
;            /DOUT_FILE=C:\path\to\dist\AnimeWatcher-1.0.0-Setup.exe ^
;            /DICON_FILE=C:\path\to\app_icon.ico ^
;            /DAPP_VERSION=1.0.0 /DAPP_FILE_VERSION=1.0.0.0 installer\AnimeWatcher.nsi
;
; Installs the full app + bundled streaming server, creates Desktop and
; Start Menu shortcuts, registers in Add or Remove Programs, and ships an
; uninstaller. User data in %APPDATA%\AnimeDesktop is left alone on uninstall.
;
; Setup also checks for Node.js 20 or newer. If it is missing (or too old),
; Setup downloads the pinned Node.js LTS MSI from nodejs.org, verifies its
; SHA-256 hash and installs it silently before copying the app.
;
; Self-update: the app runs the downloaded Setup with `/S --updated`. In that
; mode Setup closes the running app, replaces the files and launches the new
; version again after a successful install.

Unicode True

!ifndef APP_VERSION
  !define APP_VERSION "1.0.0"
!endif
!ifndef APP_FILE_VERSION
  !define APP_FILE_VERSION "1.0.0.0"
!endif
!ifndef STAGE_DIR
  !define STAGE_DIR "..\dist\AnimeWatcher-1.0.0-win64"
!endif
!ifndef OUT_FILE
  !define OUT_FILE "..\dist\AnimeWatcher-1.0.0-Setup.exe"
!endif
!ifndef ICON_FILE
  !define ICON_FILE "..\AnimeDesktop\windows\runner\resources\app_icon.ico"
!endif

!define APP_NAME "AnimeWatcher"
!define APP_EXE "anime_desktop.exe"
!define APP_PUBLISHER "AnimeWatcher"
!define UNINST_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\AnimeWatcher"
!define APP_PATHS_KEY "Software\Microsoft\Windows\CurrentVersion\App Paths\${APP_EXE}"

; Node.js runtime installed automatically when Node 20+ is not found.
!define NODE_VERSION "24.24.0"
!define NODE_MSI_FILE "node-v${NODE_VERSION}-x64.msi"
!define NODE_URL "https://nodejs.org/dist/v${NODE_VERSION}/${NODE_MSI_FILE}"
!define NODE_SHA256 "50f26ad6f4edf20c2e85800d344addc9c8173b174c2920cb926d4514282622c6"

Name "${APP_NAME} ${APP_VERSION}"
Caption "${APP_NAME} ${APP_VERSION} Setup"
BrandingText "${APP_NAME} ${APP_VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$PROGRAMFILES64\${APP_NAME}"
InstallDirRegKey HKLM "${UNINST_KEY}" "InstallLocation"
RequestExecutionLevel admin
SetCompressor /SOLID lzma

VIProductVersion "${APP_FILE_VERSION}"
VIAddVersionKey /LANG=1033 "ProductName" "${APP_NAME}"
VIAddVersionKey /LANG=1033 "FileDescription" "${APP_NAME} Setup"
VIAddVersionKey /LANG=1033 "FileVersion" "${APP_FILE_VERSION}"
VIAddVersionKey /LANG=1033 "ProductVersion" "${APP_VERSION}"
VIAddVersionKey /LANG=1033 "CompanyName" "${APP_PUBLISHER}"
VIAddVersionKey /LANG=1033 "LegalCopyright" "${APP_PUBLISHER}"

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"
!include "WordFunc.nsh"
!include "StrFunc.nsh"
${StrTrimNewLines}
${StrStr}

Var NodeDir
Var NodeFound
Var NodeVersionOk
Var IsUpdate

!define MUI_ABORTWARNING
!define MUI_ICON "${ICON_FILE}"
!define MUI_UNICON "${ICON_FILE}"
!define MUI_COMPONENTSPAGE_SMALLDESC

!define MUI_WELCOMEPAGE_TITLE "Welcome to the ${APP_NAME} ${APP_VERSION} setup"
!define MUI_WELCOMEPAGE_TEXT "This installs ${APP_NAME} on this PC: the player, the bundled streaming server and the Supabase setup files.$\r$\n$\r$\nYou can choose any folder on the next page. Desktop and Start Menu shortcuts are created for you.$\r$\n$\r$\nSetup checks for Node.js 20 or newer. If it is missing, Setup downloads and installs Node.js automatically."

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES

!define MUI_FINISHPAGE_RUN "$INSTDIR\${APP_EXE}"
!define MUI_FINISHPAGE_RUN_TEXT "Launch ${APP_NAME} now"
!define MUI_FINISHPAGE_LINK "Node.js download page (if automatic setup failed)"
!define MUI_FINISHPAGE_LINK_LOCATION "https://nodejs.org/en/download"
!define MUI_FINISHPAGE_SHOWREADME "$INSTDIR\README-WINDOWS.txt"
!define MUI_FINISHPAGE_SHOWREADME_TEXT "Show the Windows readme"
!define MUI_FINISHPAGE_SHOWREADME_NOTCHECKED
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

Function .onInit
  SetShellVarContext all
  SetRegView 64
  ${IfNot} ${RunningX64}
    MessageBox MB_OK|MB_ICONSTOP "${APP_NAME} is a 64-bit Windows app and needs 64-bit Windows."
    Abort
  ${EndIf}

  ; Self-update mode: the app launched Setup with `/S --updated`. Stop the
  ; running app (and let its server watchdog exit) before files are replaced.
  StrCpy $IsUpdate "0"
  ${GetParameters} $R0
  ${StrStr} $R1 $R0 "--updated"
  ${If} $R1 != ""
    StrCpy $IsUpdate "1"
  ${EndIf}
  ${If} $IsUpdate == "1"
    DetailPrint "Closing the running ${APP_NAME}..."
    nsExec::ExecToStack 'taskkill.exe /IM ${APP_EXE}'
    Pop $0
    Pop $1
    Sleep 1200
    nsExec::ExecToStack 'taskkill.exe /F /IM ${APP_EXE}'
    Pop $0
    Pop $1
    Sleep 500
  ${EndIf}

  ; Check Node.js as soon as Setup opens and tell the user what will happen.
  Call CheckNode
  ${IfNot} ${Silent}
    ${If} $NodeVersionOk != "1"
      ${If} $NodeFound == "1"
        MessageBox MB_OK|MB_ICONINFORMATION "An older Node.js was found on this PC.$\r$\n$\r$\n${APP_NAME} needs Node.js 20 or newer. Setup will upgrade to Node.js ${NODE_VERSION} automatically when you click Install."
      ${Else}
        MessageBox MB_OK|MB_ICONINFORMATION "Node.js 20 or newer was not found on this PC.$\r$\n$\r$\nSetup will download and install Node.js ${NODE_VERSION} automatically when you click Install."
      ${EndIf}
    ${EndIf}
  ${EndIf}
FunctionEnd

Function .onInstSuccess
  ; A self-update restarts the app on the version that was just installed.
  ${If} $IsUpdate == "1"
    DetailPrint "Launching ${APP_NAME}..."
    Exec '"$INSTDIR\${APP_EXE}" --updated'
  ${EndIf}
FunctionEnd

Function un.onInit
  SetShellVarContext all
  SetRegView 64
FunctionEnd

; Checks the usual Node.js places plus PATH. Sets:
;   $NodeDir       folder containing node.exe (when found in a known folder)
;   $NodeFound     1 when any node.exe could be run
;   $NodeVersionOk 1 when that node.exe is version 20 or newer
Function CheckNode
  StrCpy $NodeDir ""
  StrCpy $NodeFound "0"
  StrCpy $NodeVersionOk "0"

  ClearErrors
  ReadRegStr $0 HKLM "SOFTWARE\Node.js" "InstallPath"
  ${If} $0 == ""
    ReadRegStr $0 HKCU "SOFTWARE\Node.js" "InstallPath"
  ${EndIf}
  ${If} $0 == ""
    ${If} ${FileExists} "$PROGRAMFILES64\nodejs\node.exe"
      StrCpy $0 "$PROGRAMFILES64\nodejs"
    ${ElseIf} ${FileExists} "$PROGRAMFILES\nodejs\node.exe"
      StrCpy $0 "$PROGRAMFILES\nodejs"
    ${ElseIf} ${FileExists} "$LOCALAPPDATA\Programs\nodejs\node.exe"
      StrCpy $0 "$LOCALAPPDATA\Programs\nodejs"
    ${EndIf}
  ${EndIf}

  ${If} $0 != ""
    StrCpy $1 $0 1 -1
    ${If} $1 == "\"
      StrCpy $0 $0 -1
    ${EndIf}
    ${If} ${FileExists} "$0\node.exe"
      StrCpy $NodeDir "$0"
      Call ProbeNodeDir
    ${EndIf}
  ${EndIf}

  ; Accept a Node.js installed anywhere else as long as it is on PATH.
  ${If} $NodeVersionOk != "1"
    nsExec::ExecToStack 'node.exe -v'
    Pop $1
    Pop $2
    ${If} $1 == "0"
    ${AndIf} $2 != ""
      StrCpy $NodeFound "1"
      ${StrTrimNewLines} $2 $2
      StrCpy $3 $2 1
      ${If} $3 == "v"
        StrCpy $2 $2 "" 1
      ${EndIf}
      ${VersionCompare} "$2" "20.0" $3
      ${If} $3 == "0"
      ${OrIf} $3 == "1"
        StrCpy $NodeVersionOk "1"
      ${EndIf}
    ${EndIf}
  ${EndIf}
FunctionEnd

Function ProbeNodeDir
  nsExec::ExecToStack '"$NodeDir\node.exe" -v'
  Pop $0
  Pop $1
  ${If} $0 == "0"
  ${AndIf} $1 != ""
    StrCpy $NodeFound "1"
    ${StrTrimNewLines} $1 $1
    StrCpy $2 $1 1
    ${If} $2 == "v"
      StrCpy $1 $1 "" 1
    ${EndIf}
    ${VersionCompare} "$1" "20.0" $2
    ${If} $2 == "0"
    ${OrIf} $2 == "1"
      StrCpy $NodeVersionOk "1"
    ${EndIf}
  ${EndIf}
FunctionEnd

; Downloads the pinned Node.js LTS MSI, verifies its SHA-256 and installs it
; silently. Never aborts Setup: if anything fails the user gets a clear
; message and the app itself is still installed so they can retry later.
Function InstallNode
  StrCpy $R1 "$TEMP\AnimeWatcher-${NODE_MSI_FILE}"
  Delete "$R1"

  ${If} $NodeFound == "1"
    DetailPrint "Upgrading Node.js to ${NODE_VERSION}..."
  ${Else}
    DetailPrint "Node.js 20 or newer was not found. Downloading Node.js ${NODE_VERSION}..."
  ${EndIf}

  nsExec::ExecToStack '"$SYSDIR\curl.exe" -L --fail --silent --show-error --connect-timeout 30 --retry 2 --output "$R1" "${NODE_URL}"'
  Pop $0
  Pop $2
  ${If} $0 != "0"
  ${OrIfNot} ${FileExists} "$R1"
    DetailPrint "Trying the PowerShell downloader..."
    nsExec::ExecToStack `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "$$ProgressPreference='SilentlyContinue'; try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; Invoke-WebRequest -UseBasicParsing -Uri '${NODE_URL}' -OutFile '$R1'; exit 0 } catch { exit 1 }"`
    Pop $0
    Pop $2
  ${EndIf}

  ${If} $0 != "0"
  ${OrIfNot} ${FileExists} "$R1"
    DetailPrint "Node.js download failed."
    MessageBox MB_OK|MB_ICONEXCLAMATION "Node.js could not be downloaded automatically.$\r$\n$\r$\nCheck your internet connection and install Node.js 20 or newer from https://nodejs.org, then open ${APP_NAME} again."
    Return
  ${EndIf}

  DetailPrint "Verifying the Node.js download..."
  nsExec::ExecToStack `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "(Get-FileHash -Algorithm SHA256 -LiteralPath '$R1').Hash"`
  Pop $0
  Pop $2
  ${StrTrimNewLines} $2 $2
  ${If} $0 != "0"
  ${OrIf} $2 != "${NODE_SHA256}"
    DetailPrint "The Node.js download failed verification."
    Delete "$R1"
    MessageBox MB_OK|MB_ICONEXCLAMATION "The Node.js download could not be verified, so it was not installed.$\r$\n$\r$\nInstall Node.js 20 or newer manually from https://nodejs.org and then open ${APP_NAME}."
    Return
  ${EndIf}

  DetailPrint "Installing Node.js ${NODE_VERSION}. This can take a minute..."
  nsExec::ExecToStack 'msiexec.exe /i "$R1" /qn /norestart /l*v "$TEMP\AnimeWatcher-Node-Install.log"'
  Pop $0
  Pop $2
  Delete "$R1"

  ${If} $0 == "0"
  ${OrIf} $0 == "3010"
  ${OrIf} $0 == "1641"
    DetailPrint "Node.js ${NODE_VERSION} installed."
    Call CheckNode
    ${If} $NodeVersionOk != "1"
      DetailPrint "Node.js finished installing but was not detected yet; a restart may be needed."
      MessageBox MB_OK|MB_ICONINFORMATION "Node.js finished installing but was not detected yet. If streaming does not start, restart your PC."
    ${EndIf}
  ${Else}
    DetailPrint "Node.js installation failed with code $0."
    MessageBox MB_OK|MB_ICONEXCLAMATION "Node.js could not be installed automatically (error $0).$\r$\n$\r$\nInstall Node.js 20 or newer from https://nodejs.org and then open ${APP_NAME}."
  ${EndIf}
FunctionEnd

Section "Node.js 20+ runtime (installed if missing)" SEC_NODE
  SectionIn RO
  Call CheckNode
  ${If} $NodeVersionOk == "1"
    DetailPrint "Node.js 20 or newer is already installed."
  ${Else}
    Call InstallNode
  ${EndIf}
SectionEnd

Section "AnimeWatcher app (required)" SEC_APP
  SectionIn RO
  SetShellVarContext all
  SetOutPath "$INSTDIR"
  SetOverwrite on

  ; The complete staged release: player, Flutter runtime, streaming server,
  ; providers, node_modules, Supabase SQL and readme.
  File /r "${STAGE_DIR}\*.*"
  File "/oname=app_icon.ico" "${ICON_FILE}"
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  ; Add or Remove Programs entry (all users).
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayName" "${APP_NAME}"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKLM "${UNINST_KEY}" "Publisher" "${APP_PUBLISHER}"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayIcon" "$INSTDIR\app_icon.ico"
  WriteRegStr HKLM "${UNINST_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${UNINST_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKLM "${UNINST_KEY}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKLM "${UNINST_KEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNINST_KEY}" "NoRepair" 1
  WriteRegStr HKLM "${UNINST_KEY}" "URLInfoAbout" "https://github.com/PiyushKaushik01/AnimeWatcherPersonal"

  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKLM "${UNINST_KEY}" "EstimatedSize" "$0"

  ; So typing anime_desktop in Run (Win+R) or starting it by name finds the app.
  WriteRegStr HKLM "${APP_PATHS_KEY}" "" "$INSTDIR\${APP_EXE}"
  WriteRegStr HKLM "${APP_PATHS_KEY}" "Path" "$INSTDIR"
SectionEnd

Section "Desktop shortcut" SEC_DESKTOP
  SetShellVarContext all
  CreateShortCut "$DESKTOP\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\app_icon.ico" 0 SW_SHOWNORMAL "" "Watch anime and host watch parties"
SectionEnd

Section "Start Menu shortcut" SEC_STARTMENU
  SetShellVarContext all
  CreateDirectory "$SMPROGRAMS\${APP_NAME}"
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\app_icon.ico" 0 SW_SHOWNORMAL "" "Watch anime and host watch parties"
  CreateShortCut "$SMPROGRAMS\${APP_NAME}\Uninstall ${APP_NAME}.lnk" "$INSTDIR\Uninstall.exe" "" "$INSTDIR\Uninstall.exe" 0 SW_SHOWNORMAL "" "Uninstall ${APP_NAME}"
SectionEnd

LangString DESC_SEC_NODE ${LANG_ENGLISH} "Node.js 20 or newer for the bundled streaming server. If it is missing or older, Setup downloads and installs it automatically."
LangString DESC_SEC_APP ${LANG_ENGLISH} "The AnimeWatcher player, its bundled streaming server and Supabase setup files."
LangString DESC_SEC_DESKTOP ${LANG_ENGLISH} "Put an AnimeWatcher shortcut on the Desktop."
LangString DESC_SEC_STARTMENU ${LANG_ENGLISH} "Put AnimeWatcher and its uninstaller in the Start Menu."

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_NODE} $(DESC_SEC_NODE)
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_APP} $(DESC_SEC_APP)
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_DESKTOP} $(DESC_SEC_DESKTOP)
  !insertmacro MUI_DESCRIPTION_TEXT ${SEC_STARTMENU} $(DESC_SEC_STARTMENU)
!insertmacro MUI_FUNCTION_DESCRIPTION_END

Section "Uninstall"
  SetShellVarContext all

  ; Close the app if it is still running so its files can be removed.
  nsExec::ExecToLog 'taskkill /IM ${APP_EXE} /F'
  Pop $0

  Delete "$DESKTOP\${APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${APP_NAME}\${APP_NAME}.lnk"
  Delete "$SMPROGRAMS\${APP_NAME}\Uninstall ${APP_NAME}.lnk"
  RMDir "$SMPROGRAMS\${APP_NAME}"

  DeleteRegKey HKLM "${UNINST_KEY}"
  DeleteRegKey HKLM "${APP_PATHS_KEY}"

  ; User profiles and settings in %APPDATA%\AnimeDesktop are kept on purpose.
  RMDir /r "$INSTDIR"
SectionEnd
