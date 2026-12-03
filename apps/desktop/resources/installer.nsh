!ifndef BUILD_UNINSTALLER
  !define MUI_PAGE_CUSTOMFUNCTION_LEAVE LumiereApplyDefaultInstallDir
!endif

!macro customHeader
  ManifestDPIAware true

  !ifndef BUILD_UNINSTALLER
    Function LumiereApplyDefaultInstallDir
      Push $R0
      Push $R1
      Push $R2
      Push $R3
      Push $R4
      Push $R5

      ; Respect explicit /D= command-line override.
      !insertmacro GetDParameter $R0
      ${If} $R0 != ""
        Goto done
      ${EndIf}

      ; Preserve existing installation paths for upgrades and reinstalls.
      ${If} $installMode == "all"
        !ifdef INSTALL_MODE_PER_ALL_USERS_REQUIRED
          ${If} $perMachineInstallationFolder != ""
            Goto done
          ${EndIf}
        !endif
      ${Else}
        !ifndef INSTALL_MODE_PER_ALL_USERS
          ${If} $perUserInstallationFolder != ""
            Goto done
          ${EndIf}
        !endif
      ${EndIf}

      ; Pick the first non-system fixed drive (e.g. D:\Lumiere); fall back to default if none exists.
      StrCpy $R5 $WINDIR 1
      StrCpy $R1 "DEFGHIJKLMNOPQRSTUVWXYZ"
      StrCpy $R2 0

      loop:
        StrCpy $R3 $R1 1 $R2
        ${If} $R3 == ""
          Goto done
        ${EndIf}
        ${If} $R3 != $R5
          System::Call 'kernel32::GetDriveTypeW(w "$R3:\")i.R4'
          ${If} $R4 == 3
            StrCpy $INSTDIR "$R3:\Lumiere"
            Goto done
          ${EndIf}
        ${EndIf}
        IntOp $R2 $R2 + 1
        Goto loop

      done:
        Pop $R5
        Pop $R4
        Pop $R3
        Pop $R2
        Pop $R1
        Pop $R0
    FunctionEnd
  !endif
!macroend

!ifndef BUILD_UNINSTALLER
  !macro customInit
    Call LumiereApplyDefaultInstallDir
  !macroend
!endif
