; SPDX-License-Identifier: MIT
; Windows installer for a RedDV vocoder plugin (NSIS 3).
;
; One script serves every plugin in this repository. Each plugin's Makefile runs makensis with
; these defines (make installer):
;
;   PLUGIN_ID     plugin id, the same as the manifest's "id" (folder name under plugins\)
;   PLUGIN_NAME   display name, e.g. "RedDV IMBE plugin"
;   PLUGIN_EXE    the plugin's executable, e.g. reddv-imbe.exe (checked for being in use)
;   VERSION       version shown to the user, e.g. 1.0.1 or 1.0.1-staging
;   VERSION_NUM   numeric file version, four parts, e.g. 1.0.0.0
;   PUBLISHER     shown in Apps & features
;   URL           project page
;   STAGE         folder holding exactly the files to install (no sub-folders)
;   LICENSE_FILE  licence text shown before installing
;   OUTFILE       installer to write
;
; What it does (RedDV's plugin-installer rules):
;   - finds RedDV from HKLM\Software\RedDV\InstallDir (64-bit view), falling back to
;     $PROGRAMFILES64\RedDV, and checks reddv.exe is there; otherwise asks for the folder
;   - installs into <RedDV>\plugins\<id>\ only, creating plugins\ if it is missing
;   - upgrades in place; if RedDV is running the plugin (its executable can't be opened for
;     writing), asks the user to close RedDV and retry
;   - registers RedDV-plugin-<id> in Apps & features; the uninstaller, in the plugin's folder,
;     removes that folder and nothing else
;
; Silent use: installer /S installs, upgrades or fails with an exit code:
;   0 installed, 2 cancelled or plugin in use, 3 RedDV not found, 4 not 64-bit Windows.
;   uninstall.exe /S removes the plugin (exit code 2 if the plugin is in use).

; A native 64-bit installer: RedDV and its plugins are 64-bit only, and a 64-bit installer sees
; the real Program Files and the 64-bit registry. The explicit SetRegView 64 and $PROGRAMFILES64
; below keep it right even if the target is ever changed back to x86.
Target amd64-unicode
ManifestDPIAware true
RequestExecutionLevel admin
SetCompressor /SOLID lzma
!pragma warning error all

!include MUI2.nsh
!include LogicLib.nsh
!include FileFunc.nsh
!include x64.nsh

!define UNINST_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\RedDV-plugin-${PLUGIN_ID}"
!define PLUGIN_SUBDIR "plugins\${PLUGIN_ID}"

Name "${PLUGIN_NAME} ${VERSION}"
OutFile "${OUTFILE}"
InstallDir "$PROGRAMFILES64\RedDV"
BrandingText "${PLUGIN_NAME} ${VERSION}"
ShowInstDetails show
ShowUninstDetails show

VIProductVersion "${VERSION_NUM}"
VIFileVersion "${VERSION_NUM}"
VIAddVersionKey "ProductName" "${PLUGIN_NAME}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "FileDescription" "${PLUGIN_NAME} setup"
VIAddVersionKey "CompanyName" "${PUBLISHER}"
VIAddVersionKey "LegalCopyright" "Free software; see the licence"

Var RedDVFound

; ---------------------------------------------------------------- pages

!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TEXT "This installs ${PLUGIN_NAME} ${VERSION} into RedDV's plugins folder, for every user of this PC.$\r$\n$\r$\nRedDV must already be installed. If it is running, close it before you continue.$\r$\n$\r$\n$_CLICK"
!insertmacro MUI_PAGE_WELCOME

; The licence is free-software terms, not an agreement: Next, not "I agree".
!define MUI_PAGE_HEADER_TEXT "Licence"
!define MUI_PAGE_HEADER_SUBTEXT "${PLUGIN_NAME} is free software."
!define MUI_LICENSEPAGE_TEXT_TOP "You don't need to accept this licence to use the plugin."
!define MUI_LICENSEPAGE_BUTTON "$(^NextBtn)"
!define MUI_LICENSEPAGE_TEXT_BOTTOM "Click Next to continue."
!insertmacro MUI_PAGE_LICENSE "${LICENSE_FILE}"

; Shown only when RedDV wasn't found where its installer records it.
!define MUI_PAGE_HEADER_TEXT "Where is RedDV?"
!define MUI_PAGE_HEADER_SUBTEXT "Choose the folder RedDV is installed in."
!define MUI_DIRECTORYPAGE_TEXT_TOP "RedDV wasn't found where its installer records it. Choose the folder that holds reddv.exe. The plugin goes in its plugins\${PLUGIN_ID} folder.$\r$\n$\r$\nIf RedDV isn't installed yet, cancel, install RedDV first and run this setup again."
!define MUI_DIRECTORYPAGE_TEXT_DESTINATION "RedDV folder"
!define MUI_PAGE_CUSTOMFUNCTION_PRE DirectoryPre
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE DirectoryLeave
!insertmacro MUI_PAGE_DIRECTORY

!insertmacro MUI_PAGE_INSTFILES

!define MUI_FINISHPAGE_TITLE "${PLUGIN_NAME} is installed"
!define MUI_FINISHPAGE_TEXT "The plugin is in $INSTDIR\${PLUGIN_SUBDIR}.$\r$\n$\r$\nRestart RedDV so it picks up the plugin. You can remove the plugin later from Apps && features (Settings) as $\"${PLUGIN_NAME}$\"."
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

; ---------------------------------------------------------------- helpers

; Sets $0 to 1 if the plugin executable in folder $1 exists and can't be opened for writing,
; which is what happens while RedDV is running it.
!macro PLUGIN_IN_USE UN
Function ${UN}PluginInUse
    StrCpy $0 0
    ${If} ${FileExists} "$1\${PLUGIN_EXE}"
        ClearErrors
        FileOpen $2 "$1\${PLUGIN_EXE}" a
        ${If} ${Errors}
            StrCpy $0 1
        ${Else}
            FileClose $2
        ${EndIf}
    ${EndIf}
FunctionEnd

; Waits until the plugin in folder $1 is free: asks the user to close RedDV and retry, or
; quits with exit code 2 (silently when /S).
Function ${UN}WaitUntilFree
    ${Do}
        Call ${UN}PluginInUse
        ${If} $0 == 0
            Return
        ${EndIf}
        ${If} ${Silent}
            SetErrorLevel 2
            Quit
        ${EndIf}
        MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "RedDV is using ${PLUGIN_NAME}, so its files can't be replaced.$\r$\n$\r$\nClose RedDV, then click Retry." /SD IDCANCEL IDRETRY retry
        SetErrorLevel 2
        Quit
        retry:
    ${Loop}
FunctionEnd
!macroend
!insertmacro PLUGIN_IN_USE ""
!insertmacro PLUGIN_IN_USE "un."

; ---------------------------------------------------------------- install

Function .onInit
    ${IfNot} ${RunningX64}
        MessageBox MB_OK|MB_ICONSTOP "${PLUGIN_NAME} needs 64-bit Windows." /SD IDOK
        SetErrorLevel 4
        Quit
    ${EndIf}
    ; RedDV is a 64-bit program: its registry entries and folder are in the 64-bit views.
    SetRegView 64

    StrCpy $RedDVFound 0
    ReadRegStr $0 HKLM "Software\RedDV" "InstallDir"
    ${If} $0 == ""
        StrCpy $0 "$PROGRAMFILES64\RedDV"
    ${EndIf}
    StrCpy $INSTDIR $0
    ${If} ${FileExists} "$INSTDIR\reddv.exe"
        StrCpy $RedDVFound 1
    ${ElseIf} ${Silent}
        SetErrorLevel 3
        Quit
    ${EndIf}
FunctionEnd

Function DirectoryPre
    ${If} $RedDVFound == 1
        Abort   ; skip the page: RedDV is where it should be
    ${EndIf}
FunctionEnd

Function DirectoryLeave
    ${IfNot} ${FileExists} "$INSTDIR\reddv.exe"
        MessageBox MB_OK|MB_ICONEXCLAMATION "There is no reddv.exe in$\r$\n$INSTDIR$\r$\n$\r$\nChoose the folder RedDV is installed in. If RedDV isn't installed yet, install it first."
        Abort   ; stay on the page
    ${EndIf}
FunctionEnd

Section "Install"
    StrCpy $1 "$INSTDIR\${PLUGIN_SUBDIR}"
    Call WaitUntilFree

    ; Creates plugins\ too if it is missing, and nothing else outside the plugin's folder.
    CreateDirectory "$1"
    SetOutPath "$1"
    SetOverwrite on
    File "${STAGE}\*.*"
    WriteUninstaller "$1\uninstall.exe"

    ${GetSize} "$1" "/S=0K" $3 $4 $5
    WriteRegStr   HKLM "${UNINST_KEY}" "DisplayName" "${PLUGIN_NAME}"
    WriteRegStr   HKLM "${UNINST_KEY}" "DisplayVersion" "${VERSION}"
    WriteRegStr   HKLM "${UNINST_KEY}" "Publisher" "${PUBLISHER}"
    WriteRegStr   HKLM "${UNINST_KEY}" "URLInfoAbout" "${URL}"
    WriteRegStr   HKLM "${UNINST_KEY}" "InstallLocation" "$1"
    WriteRegStr   HKLM "${UNINST_KEY}" "UninstallString" '"$1\uninstall.exe"'
    WriteRegStr   HKLM "${UNINST_KEY}" "QuietUninstallString" '"$1\uninstall.exe" /S'
    WriteRegDWORD HKLM "${UNINST_KEY}" "EstimatedSize" $3
    WriteRegDWORD HKLM "${UNINST_KEY}" "NoModify" 1
    WriteRegDWORD HKLM "${UNINST_KEY}" "NoRepair" 1
SectionEnd

; ---------------------------------------------------------------- uninstall

Function un.onInit
    SetRegView 64
    ; $INSTDIR is the folder uninstall.exe is in. Refuse to run from anywhere but a plugin
    ; folder of this id, so the folder removal below can never hit anything else.
    StrLen $0 "\${PLUGIN_SUBDIR}"
    IntOp $0 0 - $0
    StrCpy $1 "$INSTDIR" "" $0
    ${If} $1 != "\${PLUGIN_SUBDIR}"
    ${OrIfNot} ${FileExists} "$INSTDIR\reddv-plugin.json"
        MessageBox MB_OK|MB_ICONSTOP "This uninstaller isn't in a RedDV plugins\${PLUGIN_ID} folder, so it won't remove anything." /SD IDOK
        SetErrorLevel 2
        Quit
    ${EndIf}
FunctionEnd

Section "Uninstall"
    StrCpy $1 "$INSTDIR"
    Call un.WaitUntilFree

    ; Only this plugin's folder. plugins\ itself belongs to RedDV, and the plugin's settings
    ; live in RedDV's own settings, so both stay.
    RMDir /r "$INSTDIR"
    DeleteRegKey HKLM "${UNINST_KEY}"
SectionEnd
