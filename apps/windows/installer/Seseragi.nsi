; Per-user installer for Seseragi for Windows. Installs into %LOCALAPPDATA%\Programs\Seseragi, so it
; needs no admin rights and shows no UAC prompt. Builds on Linux too (apt install nsis):
;   makensis -DVERSION=0.3.0 -DSOURCE_DIR=../dist/Seseragi -DOUT_FILE=../dist/Seseragi-Setup-0.3.0.exe installer/Seseragi.nsi
; scripts/build.sh --installer and scripts\build.ps1 -Installer pass these for you. SOURCE_DIR must be a
; self-contained build, so the app runs without the .NET runtime installed.

Unicode true

!ifndef VERSION
  !define VERSION "0.0.0"
!endif
; Windows' version fields only take numbers: 0.3.0-dev.5 is 0.3.0 there.
!ifndef NUMERIC_VERSION
  !define NUMERIC_VERSION "${VERSION}"
!endif
!ifndef SOURCE_DIR
  !define SOURCE_DIR "../dist/Seseragi"
!endif
!ifndef OUT_FILE
  !define OUT_FILE "../dist/Seseragi-Setup-${VERSION}.exe"
!endif

!define APP_NAME "Seseragi"
!define EXE "Seseragi.exe"
!define CLI_EXE "SeseragiCli.exe"
!define PUBLISHER "Wouter van Marrum"
!define URL "https://github.com/wotta/seseragi"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Seseragi"
!define RUN_KEY "Software\Microsoft\Windows\CurrentVersion\Run"
; The same value the app's own "Start with Windows" checkbox writes, so the two stay in step.
!define RUN_VALUE "Seseragi"

Name "${APP_NAME}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\Seseragi"
RequestExecutionLevel user
SetCompressor /SOLID lzma
ManifestDPIAware true
BrandingText "${APP_NAME} ${VERSION} by ${PUBLISHER}"

VIProductVersion "${NUMERIC_VERSION}.0"
VIAddVersionKey "ProductName" "${APP_NAME}"
VIAddVersionKey "CompanyName" "${PUBLISHER}"
VIAddVersionKey "LegalCopyright" "Copyright (c) 2026 ${PUBLISHER}"
VIAddVersionKey "FileDescription" "${APP_NAME} installer"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "Comments" "${URL}"

!include "MUI2.nsh"
!include "Sections.nsh"

!define MUI_ICON "../src/Seseragi/Assets/Seseragi.ico"
!define MUI_UNICON "../src/Seseragi/Assets/Seseragi.ico"
!define MUI_WELCOMEPAGE_TEXT "This installs ${APP_NAME} ${VERSION}, a system tray app that loops background sounds, with a focus timer.$\r$\n$\r$\nMade by ${PUBLISHER}.$\r$\n${URL}$\r$\n$\r$\nThe installer is not code-signed, which is why Windows showed a warning before it started."
!define MUI_COMPONENTSPAGE_NODESC
!define MUI_FINISHPAGE_RUN "$INSTDIR\${EXE}"
!define MUI_FINISHPAGE_RUN_PARAMETERS "--show"
!define MUI_FINISHPAGE_RUN_TEXT "Start ${APP_NAME} now"
!define MUI_FINISHPAGE_LINK "${URL}"
!define MUI_FINISHPAGE_LINK_LOCATION "${URL}"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "../../../LICENSE"
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

; The running app holds its files open, so stop it before replacing or removing them. taskkill only
; reaches processes of the current user, which is the only user this per-user install serves.
!macro StopApp
  nsExec::Exec 'taskkill /F /IM "${EXE}"'
  Pop $0
  Sleep 500
!macroend

; Adds or removes $INSTDIR\bin on the user's PATH. Done in PowerShell rather than NSIS, whose strings
; are cut off at 1024 characters: a long PATH would be truncated.
!macro SetPathEntry ADD
  nsExec::Exec `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "$$bin = '$INSTDIR\bin'; $$parts = @([Environment]::GetEnvironmentVariable('Path', 'User') -split ';' | Where-Object { $$_ -and ($$_.TrimEnd('\') -ne $$bin) }); if (${ADD}) { $$parts += $$bin }; [Environment]::SetEnvironmentVariable('Path', ($$parts -join ';'), 'User')"`
  Pop $0
!macroend

Section "${APP_NAME}" SectionApp
  SectionIn RO

  !insertmacro StopApp

  ; Replace the whole folder: files a newer .NET no longer ships mustn't linger.
  RMDir /r "$INSTDIR"
  SetOutPath "$INSTDIR"
  File /r /x install.ps1 "${SOURCE_DIR}/*"
  WriteUninstaller "$INSTDIR\uninstall.exe"

  CreateShortcut "$SMPROGRAMS\${APP_NAME}.lnk" "$INSTDIR\${EXE}"

  ; Cleared here and set again by the sections below, so unticking one on an update turns it off.
  DeleteRegValue HKCU "${RUN_KEY}" "${RUN_VALUE}"
  !insertmacro SetPathEntry "$$false"

  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "${APP_NAME}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "Publisher" "${PUBLISHER}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "URLInfoAbout" "${URL}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "HelpLink" "${URL}/issues"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\${EXE}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${UNINSTALL_KEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
SectionEnd

Section "The seseragi command (for seseragi todo)" SectionPath
  !insertmacro SetPathEntry "$$true"
  ; Keep an installed Claude Code skill in step with this version.
  nsExec::Exec '"$INSTDIR\${CLI_EXE}" skill update-if-installed'
  Pop $0
SectionEnd

Section /o "Start with Windows" SectionAutostart
  WriteRegStr HKCU "${RUN_KEY}" "${RUN_VALUE}" '"$INSTDIR\${EXE}"'
SectionEnd

; An update keeps "Start with Windows" as it was: the option starts ticked when it's on now, whether
; an earlier setup or the app's own checkbox turned it on. Also for silent installs (/S).
Function .onInit
  ReadRegStr $0 HKCU "${RUN_KEY}" "${RUN_VALUE}"
  ; A label, not a relative jump: SelectSection expands to several instructions.
  StrCmp $0 "" autostartDone
    !insertmacro SelectSection ${SectionAutostart}
  autostartDone:
FunctionEnd

; Leaves %APPDATA%\Seseragi (the sounds, the checklist and the settings) alone, so a reinstall picks
; them up again.
Section "Uninstall"
  !insertmacro StopApp

  !insertmacro SetPathEntry "$$false"
  Delete "$SMPROGRAMS\${APP_NAME}.lnk"
  DeleteRegValue HKCU "${RUN_KEY}" "${RUN_VALUE}"
  DeleteRegKey HKCU "${UNINSTALL_KEY}"
  RMDir /r "$INSTDIR"
SectionEnd
