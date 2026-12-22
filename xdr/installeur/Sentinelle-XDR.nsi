; =============================================================================
; Sentinelle XDR : installateur Windows 64 bits, un seul fichier pour tous les PC de la maison.
;
;   Serveur               sur UN seul PC. Lance tools\Installer-XDR.ps1, qui installe la console dans IIS
;                         (et IIS + PHP s'ils manquent), après avoir montré ce qui va changer.
;   Poste de consultation sur tous les autres. Un raccourci qui ouvre la console du serveur, et la confiance dans son
;                         certificat HTTPS une fois le code du serveur vérifié (tools\Confiance-Https.ps1).
;
; Dans les deux cas, une case ajoute l'agent (tools\Agent-Sentinelle.ps1) : il envoie l'état de ce PC à la console.
;
; Dans les textes affichés, les espaces devant : ; ? ! et » sont insécables (U+00A0).
; Construction : installeur/construire.sh (NSIS 3 ; fournit VERSION, PAQUET et SORTIE).
; Déploiement silencieux (codes de sortie : 0 réussi, 1 échec, 2 options incorrectes, 3 refusé, 4 agent non installé,
; 5 certificat de la console refusé, ce PC n'est alors pas modifié) :
;   Sentinelle-XDR-Setup.exe /S /MODE=poste /SERVEUR=http://ADRESSE/xdr/ [/CODE=1A2B-3C4D-5E6F-7081] [/AGENT=1] [/BUREAU=0]
;   Sentinelle-XDR-Setup.exe /S /MODE=serveur [/AGENT=1] [/HTTPS=0] [/PAREFEU=0] [/ADGUARD=1] [/BUREAU=0]
; Sans /AGENT=, une mise à jour silencieuse garde l'agent là où il est, et ne l'ajoute nulle part.
; Sans /CODE=, un poste ne passe en HTTPS que s'il fait déjà confiance au certificat de la console.
; =============================================================================
Unicode true
Target amd64-unicode ; en 32 bits, PowerShell et appcmd seraient ceux de SysWOW64

!ifndef VERSION | PAQUET | SORTIE
  !error "Passez par installeur/construire.sh : il fournit VERSION, PAQUET et SORTIE."
!endif
!ifndef SERVEUR_DEFAUT
  !define SERVEUR_DEFAUT ""
!endif

!define NOM "Sentinelle XDR"
!define CLE_PRODUIT "Software\Sentinelle XDR"
!define CLE_DESINSTALLATION "Software\Microsoft\Windows\CurrentVersion\Uninstall\SentinelleXDR"
!define SITE "C:\inetpub\wwwroot\xdr"
!define AGENT "$PROGRAMFILES64\${NOM}\agent" ; même dossier que dans Agent-Sentinelle.ps1
!define POWERSHELL '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass'

Name "${NOM} ${VERSION}"
OutFile "${SORTIE}"
InstallDir "$PROGRAMFILES64\${NOM}"
BrandingText "${NOM} ${VERSION}"
RequestExecutionLevel admin
ManifestDPIAware true
ManifestSupportedOS all
SetCompressor /SOLID lzma
ShowInstDetails show
ShowUninstDetails show

!include MUI2.nsh
!include LogicLib.nsh
!include nsDialogs.nsh
!include FileFunc.nsh
!include StrFunc.nsh
!include WinVer.nsh
!include WordFunc.nsh
${StrStr}

Var Role              ; serveur | poste
Var Serveur           ; adresse du serveur, pour un poste
Var OptPareFeu
Var OptAdGuard
Var OptBureau
Var OptHttps
Var OptAgent          ; 1 : installer ou mettre à jour l'agent, 0 : le retirer s'il est là, 2 : ne pas y toucher
Var CodeAgent         ; code à comparer dans la console, vide si rien n'attend un accord
Var AdresseHttps      ; adresse chiffrée que la console annonce, vide si elle n'en a pas
Var Reconnue          ; 1 si ce PC fait déjà confiance à son certificat
Var CodeSaisi         ; code du certificat saisi sur un poste, vide pour ne pas faire confiance
Var CodeCertificat    ; code à saisir sur les autres appareils (serveur)
Var ModeDonne         ; 1 si /MODE= est sur la ligne de commande
Var DejaServeur       ; 1 si ce PC héberge déjà Sentinelle
Var VersionPresente
Var ServeurCherche    ; 1 quand le réseau a déjà été interrogé
Var ServeurTrouve     ; version du serveur qui répond, vide sinon
Var Avertissements
Var PaquetExtrait
Var Processus         ; programme en cours (0 si aucun)
Var AdresseOuvrir
Var TitreFin
Var TexteFin
Var Gras
Var hServeur
Var hPoste
Var hAdresse
Var hResultat
Var hPareFeu
Var hAdGuard
Var hBureau
Var hAgent
Var hEtat
Var hBarre
Var hPlan
Var hSuivant
Var hCode

; -----------------------------------------------------------------------------
; Pages
; -----------------------------------------------------------------------------
!define MUI_ICON "sentinelle.ico"
!define MUI_UNICON "sentinelle.ico"
!define MUI_HEADERIMAGE
!define MUI_HEADERIMAGE_RIGHT
!define MUI_HEADERIMAGE_BITMAP "entete.bmp"
!define MUI_HEADERIMAGE_UNBITMAP "entete.bmp"
!define MUI_WELCOMEFINISHPAGE_BITMAP "bandeau.bmp"
!define MUI_ABORTWARNING

!define MUI_WELCOMEPAGE_TITLE "Installer ${NOM}"
!define MUI_WELCOMEPAGE_TEXT "Sentinelle XDR est la console de sécurité du réseau de la maison.$\r$\n$\r$\nCe fichier sert pour tous vos PC. Un seul devient le serveur : il surveille le réseau et garde les données. Sur les autres, l'assistant ajoute un raccourci vers ce serveur et, si vous le voulez, un agent qui lui envoie l'état du PC (antivirus, pare-feu, mises à jour).$\r$\n$\r$\nCliquez sur Suivant pour choisir le rôle de ce PC."
!insertmacro MUI_PAGE_WELCOME

Page custom PageRole QuitterRole
Page custom PageAdresse QuitterAdresse
Page custom PageConfiance QuitterConfiance
Page custom PageOptions QuitterOptions
Page custom PageAnalyse

!insertmacro MUI_PAGE_INSTFILES

!define MUI_FINISHPAGE_TITLE "$TitreFin"
!define MUI_FINISHPAGE_TEXT "$TexteFin"
!define MUI_FINISHPAGE_TEXT_LARGE
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "Ouvrir Sentinelle XDR"
!define MUI_FINISHPAGE_RUN_FUNCTION OuvrirSentinelle
!define MUI_FINISHPAGE_SHOWREADME
!define MUI_FINISHPAGE_SHOWREADME_TEXT "Lire le tutoriel « Associer ma Freebox » (PDF)"
!define MUI_FINISHPAGE_SHOWREADME_FUNCTION OuvrirTutoriel
!define MUI_PAGE_CUSTOMFUNCTION_SHOW MontrerFin
!insertmacro MUI_PAGE_FINISH

!define MUI_UNCONFIRMPAGE_TEXT_TOP "$TexteFin"
!define MUI_UNCONFIRMPAGE_TEXT_LOCATION "Programme :"
!define MUI_PAGE_CUSTOMFUNCTION_SHOW un.MontrerConfirmation
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "French"

VIProductVersion "${VERSION}.0"
VIFileVersion "${VERSION}.0"
VIAddVersionKey /LANG=${LANG_FRENCH} "ProductName" "${NOM}"
VIAddVersionKey /LANG=${LANG_FRENCH} "ProductVersion" "${VERSION}"
VIAddVersionKey /LANG=${LANG_FRENCH} "FileVersion" "${VERSION}"
VIAddVersionKey /LANG=${LANG_FRENCH} "FileDescription" "Installation de ${NOM} (serveur ou poste de consultation)"
VIAddVersionKey /LANG=${LANG_FRENCH} "CompanyName" "Projet personnel"
VIAddVersionKey /LANG=${LANG_FRENCH} "LegalCopyright" "Projet personnel, usage domestique"

!macro CopierPaquet
  File /r "${PAQUET}/*"
!macroend

; -----------------------------------------------------------------------------
; Programmes lancés sans fenêtre (communs à l'installation et à la désinstallation)
;
; Le plugin nsExec, prévu pour cela, ne convient pas : sur Windows 11 ARM, PowerShell lancé par lui s'arrête aussitôt
; (0xC0000017). La sortie du script arrive donc par le fichier progression.txt, ce qui garde aussi tous les accents.
; -----------------------------------------------------------------------------
!macro FonctionsProcessus un
; Lance la commande $R2 ; $Processus : son identifiant, 0 si elle n'a pas démarré
Function ${un}LancerCommande
  Push $0
  Push $1
  Push $2
  StrCpy $Processus 0
  ; STARTUPINFOW (104 octets en 64 bits), PROCESS_INFORMATION, puis lancement avec CREATE_NO_WINDOW
  System::Call '*(i 104, i 0, p 0, p 0, p 0, i 0, i 0, i 0, i 0, i 0, i 0, i 0, i 0, i 0, i 0, p 0, p 0, p 0, p 0) p .r0'
  System::Call '*(p 0, p 0, i 0, i 0) p .r1'
  System::Call 'kernel32::CreateProcessW(p 0, w R2, p 0, p 0, i 0, i 0x08000000, p 0, w "$PLUGINSDIR", p r0, p r1) i .r2'
  ${If} $2 <> 0
    System::Call '*$1(p .s, p .r2, i, i)'
    Pop $Processus
    System::Call 'kernel32::CloseHandle(p r2)'
  ${EndIf}
  System::Free $0
  System::Free $1
  Pop $2
  Pop $1
  Pop $0
FunctionEnd

; Attend la fin de $Processus, au plus $0 millisecondes ; $0 : son code de sortie, « attente » s'il tourne encore,
; « inconnu » s'il n'a pas démarré
Function ${un}AttendreCommande
  ${If} $Processus = 0
    StrCpy $0 "inconnu"
    Return
  ${EndIf}
  System::Call 'kernel32::WaitForSingleObject(p $Processus, i r0) i .r0'
  ${If} $0 = 258 ; WAIT_TIMEOUT
    StrCpy $0 "attente"
    Return
  ${EndIf}
  System::Call 'kernel32::GetExitCodeProcess(p $Processus, *i .r0)'
  System::Call 'kernel32::CloseHandle(p $Processus)'
  StrCpy $Processus 0
FunctionEnd

; Lance le script PowerShell $R1 (chemin entre guillemets, puis options) et montre sa progression ; $0 : code de sortie
Function ${un}ExecuterScript
  System::Call 'kernel32::CreateDirectoryW(w "$PLUGINSDIR\rapport", p 0)' ; CreateDirectory s'afficherait dans le journal
  ; ouvert ici en partage lecture et écriture (FileOpen interdirait au script d'y écrire)
  System::Call 'kernel32::CreateFileW(w "$PLUGINSDIR\rapport\progression.txt", i 0x80000000, i 3, p 0, i 2, i 0, p 0) p .R3'
  StrCpy $R2 '${POWERSHELL} -File $R1 -Rapport "$PLUGINSDIR\rapport"'
  Call ${un}LancerCommande
  ${Do}
    StrCpy $0 300
    Call ${un}AttendreCommande
    ${Do}
      ClearErrors
      FileReadUTF16LE $R3 $1
      ${If} ${Errors}
        ${ExitDo}
      ${EndIf}
      ${Do}
        StrCpy $2 $1 1 -1
        ${If} $2 != "$\r"
        ${AndIf} $2 != "$\n"
          ${ExitDo}
        ${EndIf}
        StrCpy $1 $1 -1
      ${Loop}
      ${If} $1 != ""
        DetailPrint $1
      ${EndIf}
    ${Loop}
  ${LoopWhile} $0 == "attente"
  FileClose $R3
FunctionEnd

; Retire l'agent de ce PC ; il prévient la console avant de partir
Function ${un}RetirerAgent
  ${IfNot} ${FileExists} "${AGENT}\Agent-Sentinelle.ps1"
    Return
  ${EndIf}
  StrCpy $R1 '"${AGENT}\Agent-Sentinelle.ps1" -Desinstaller'
  Call ${un}ExecuterScript
  ${If} $0 != "0" ; PowerShell bloqué : l'agent ne doit pas rester pour autant
    StrCpy $R2 '"$SYSDIR\schtasks.exe" /Delete /F /TN "Sentinelle XDR - Etat du PC"'
    Call ${un}LancerCommande
    StrCpy $0 15000
    Call ${un}AttendreCommande
    Delete "$SMPROGRAMS\État envoyé à Sentinelle.lnk"
    Delete "${AGENT}\etat\memoire.json"
    Delete "${AGENT}\etat\dernier-envoi.json"
    Delete "${AGENT}\etat\etat-envoye.txt"
    RMDir "${AGENT}\etat"
    Delete "${AGENT}\agent.json"
    Delete "${AGENT}\Agent-Sentinelle.ps1"
    RMDir "${AGENT}"
  ${EndIf}
FunctionEnd

; Ce PC ne fait plus confiance au certificat de la console. Seulement celui que Confiance-Https.ps1 a ajouté et noté.
Function ${un}RetirerConfiance
  ReadRegStr $1 HKLM "${CLE_PRODUIT}" "Autorite"
  ${If} $1 != ""
    StrCpy $R2 '"$SYSDIR\certutil.exe" -delstore Root $1'
    Call ${un}LancerCommande
    StrCpy $0 20000
    Call ${un}AttendreCommande
    ${If} $0 == "0"
      DeleteRegValue HKLM "${CLE_PRODUIT}" "Autorite"
      DetailPrint "Ce PC ne reconnaît plus le certificat de la console"
    ${Else}
      DetailPrint "Certificat de la console non retiré (code $0). S'il est encore là : certlm.msc, Autorités de certification racines de confiance, « Sentinelle XDR »"
    ${EndIf}
  ${EndIf}
FunctionEnd
!macroend
!insertmacro FonctionsProcessus ""
!insertmacro FonctionsProcessus "un."

; Déplace un contrôle des pages fournies par MUI, prévues pour des textes plus courts (unités de boîte de dialogue)
!macro PlacerControle CONTROLE GAUCHE HAUT LARGEUR HAUTEUR
  System::Call '*(i ${GAUCHE}, i ${HAUT}, i ${LARGEUR}, i ${HAUTEUR}) p .r0'
  System::Call 'user32::MapDialogRect(p $HWNDPARENT, p r0)'
  System::Call '*$0(i .r1, i .r2, i .r3, i .r4)'
  System::Free $0
  System::Call 'user32::MoveWindow(p ${CONTROLE}, i r1, i r2, i r3, i r4, i 1)'
!macroend

!macro SupprimerRaccourcis
  Delete "$DESKTOP\${NOM}.lnk"
  Delete "$DESKTOP\${NOM}.url"
  Delete "$SMPROGRAMS\${NOM}.lnk"
  Delete "$SMPROGRAMS\${NOM}.url"
  RMDir /r "$SMPROGRAMS\${NOM}"
!macroend

; -----------------------------------------------------------------------------
; Démarrage : installation existante, options de la ligne de commande
; -----------------------------------------------------------------------------
Function .onInit
  SetRegView 64
  SetShellVarContext all
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_OK|MB_ICONSTOP "Sentinelle XDR demande Windows 10 ou Windows 11 (64 bits)." /SD IDOK
    SetErrorLevel 3
    Quit
  ${EndIf}
  System::Call 'kernel32::CreateMutexW(p 0, i 0, w "Global\SentinelleXDR-Installation") p .r0 ?e'
  Pop $1
  ${If} $1 = 183 ; ERROR_ALREADY_EXISTS
    MessageBox MB_OK|MB_ICONEXCLAMATION "L'installation de Sentinelle XDR est déjà ouverte sur ce PC." /SD IDOK
    SetErrorLevel 3
    Quit
  ${EndIf}
  InitPluginsDir

  StrCpy $OptPareFeu 1
  StrCpy $OptAdGuard 0
  StrCpy $OptBureau 1
  StrCpy $OptHttps 1
  StrCpy $Processus 0
  ReadRegStr $OptAgent HKLM "${CLE_PRODUIT}" "Agent"
  ${If} $OptAgent == ""
    StrCpy $OptAgent 1 ; à l'écran, la case est proposée cochée
    ${If} ${Silent}
      StrCpy $OptAgent 2 ; en silencieux, l'agent se demande avec /AGENT=1
    ${EndIf}
  ${EndIf}

  ReadRegStr $Role HKLM "${CLE_PRODUIT}" "Role"
  ReadRegStr $Serveur HKLM "${CLE_PRODUIT}" "Serveur"
  ${If} $Serveur == ""
    StrCpy $Serveur "${SERVEUR_DEFAUT}"
  ${EndIf}
  StrCpy $DejaServeur 0
  ${If} ${FileExists} "${SITE}\app\bootstrap.php"
    StrCpy $DejaServeur 1
    StrCpy $Role "serveur"
    ReadRegStr $VersionPresente HKLM "${CLE_PRODUIT}" "Version"
  ${ElseIf} $Role == ""
    StrCpy $Role "poste" ; sans indication, le choix sans conséquence
  ${Else}
    StrCpy $ModeDonne 1 ; mise à jour silencieuse d'une installation connue
  ${EndIf}
  ${If} $DejaServeur = 1
    StrCpy $ModeDonne 1
  ${EndIf}
  Call LireOptions
FunctionEnd

; Valeur d'une option /NOM=valeur ou /NOM="valeur" de la ligne de commande, dans $R1 (vide si elle est absente).
; ${GetOptions} de NSIS ne convient pas : il couperait http://... au premier « / ».
!macro LireOption NOM_OPTION
  Push "${NOM_OPTION}"
  Call LireOption
!macroend
Function LireOption
  Exch $R1
  Push $0
  Push $1
  Push $2
  ${GetParameters} $0
  ${StrStr} $0 " $0" " $R1"
  StrLen $1 " $R1"
  StrCpy $R1 ""
  ${If} $0 != ""
    StrCpy $0 $0 "" $1
    StrCpy $2 " "
    StrCpy $1 $0 1
    ${If} $1 == '"'
      StrCpy $2 '"'
      StrCpy $0 $0 "" 1
    ${EndIf}
    ${Do}
      StrCpy $1 $0 1
      ${If} $1 == ""
      ${OrIf} $1 == $2
        ${ExitDo}
      ${EndIf}
      StrCpy $R1 "$R1$1"
      StrCpy $0 $0 "" 1
    ${Loop}
  ${EndIf}
  Pop $2
  Pop $1
  Pop $0
FunctionEnd

Function LireOptions
  !insertmacro LireOption "/MODE="
  ${If} $R1 == "serveur"
    StrCpy $Role "serveur"
    StrCpy $ModeDonne 1
  ${ElseIf} $R1 == "poste"
    StrCpy $Role "poste"
    StrCpy $ModeDonne 1
  ${ElseIf} $R1 != ""
    Goto incorrect
  ${EndIf}
  !insertmacro LireOption "/SERVEUR="
  ${If} $R1 != ""
    StrCpy $Serveur $R1
  ${EndIf}
  !insertmacro LireOption "/PAREFEU="
  ${If} $R1 == "0"
    StrCpy $OptPareFeu 0
  ${EndIf}
  !insertmacro LireOption "/HTTPS="
  ${If} $R1 == "0"
    StrCpy $OptHttps 0
  ${EndIf}
  !insertmacro LireOption "/CODE="
  ${If} $R1 != ""
    StrCpy $CodeSaisi $R1
    Call NettoyerCode
    ${If} $0 != ""
      Goto incorrect
    ${EndIf}
  ${EndIf}
  !insertmacro LireOption "/ADGUARD="
  ${If} $R1 == "1"
    StrCpy $OptAdGuard 1
  ${EndIf}
  !insertmacro LireOption "/BUREAU="
  ${If} $R1 == "0"
    StrCpy $OptBureau 0
  ${EndIf}
  !insertmacro LireOption "/AGENT="
  ${If} $R1 == "0"
  ${OrIf} $R1 == "1"
    StrCpy $OptAgent $R1
  ${ElseIf} $R1 != ""
    Goto incorrect
  ${EndIf}

  ${If} ${Silent}
    ${If} $ModeDonne != 1
      Goto incorrect
    ${EndIf}
    ${If} $Role == "poste"
      ${If} $DejaServeur = 1 ; ne jamais transformer le serveur en simple poste sans le dire
        Goto incorrect
      ${EndIf}
      Call NormaliserAdresse
      ${If} $0 != ""
        Goto incorrect
      ${EndIf}
    ${EndIf}
  ${EndIf}
  Return

  incorrect:
  MessageBox MB_OK|MB_ICONSTOP "Options incorrectes. Exemples :$\r$\n$\r$\n/S /MODE=poste /SERVEUR=http://192.168.1.10/xdr/$\r$\n/S /MODE=serveur" /SD IDOK
  SetErrorLevel 2
  Quit
FunctionEnd

; -----------------------------------------------------------------------------
; Adresse du serveur
; -----------------------------------------------------------------------------

; « 192.168.1.10 » ou « http://192.168.1.10/xdr/#/settings » deviennent « http://192.168.1.10/xdr/ » dans $Serveur.
; Rend dans $0 un message d'erreur, vide si l'adresse est utilisable.
Function NormaliserAdresse
  Push $1
  Push $2
  Push $3
  Push $4
  StrCpy $0 ""

  ${Do}
    StrCpy $1 $Serveur 1
    ${If} $1 != " "
      ${ExitDo}
    ${EndIf}
    StrCpy $Serveur $Serveur "" 1
  ${Loop}
  ${Do}
    StrCpy $1 $Serveur 1 -1
    ${If} $1 != " "
      ${ExitDo}
    ${EndIf}
    StrCpy $Serveur $Serveur -1
  ${Loop}
  ${If} $Serveur == ""
    StrCpy $0 "Indiquez l'adresse du serveur, par exemple http://192.168.1.10/xdr/"
    Goto fin
  ${EndIf}

  StrCpy $2 0
  ${Do}
    StrCpy $1 $Serveur 1 $2
    ${If} $1 == ""
      ${ExitDo}
    ${ElseIf} $1 == "#"
    ${OrIf} $1 == "?"
      StrCpy $Serveur $Serveur $2 ; page affichée ou paramètres : inutiles
      ${ExitDo}
    ${ElseIf} $1 == '"'
    ${OrIf} $1 == " "
    ${OrIf} $1 == "<"
    ${OrIf} $1 == ">"
    ${OrIf} $1 == "\"
    ${OrIf} $1 == "%"
      StrCpy $0 "Cette adresse contient un caractère interdit : $1"
      Goto fin
    ${EndIf}
    IntOp $2 $2 + 1
  ${Loop}

  ; $3 : longueur de « http:// » ou « https:// »
  StrCpy $1 $Serveur 7
  StrCpy $2 $Serveur 8
  ${If} $1 == "http://"
    StrCpy $3 7
  ${ElseIf} $2 == "https://"
    StrCpy $3 8
  ${Else}
    ${StrStr} $1 $Serveur "://"
    ${If} $1 != ""
      StrCpy $0 "L'adresse doit commencer par http:// ou https://"
      Goto fin
    ${EndIf}
    StrCpy $Serveur "http://$Serveur"
    StrCpy $3 7
  ${EndIf}

  ; $4 : le serveur seul ; $2 : position du premier « / » qui le suit
  StrCpy $2 $3
  ${Do}
    StrCpy $1 $Serveur 1 $2
    ${If} $1 == ""
    ${OrIf} $1 == "/"
      ${ExitDo}
    ${EndIf}
    IntOp $2 $2 + 1
  ${Loop}
  IntOp $1 $2 - $3
  StrCpy $4 $Serveur $1 $3
  ${If} $4 == ""
    StrCpy $0 "Il manque le nom ou l'adresse IP du serveur, par exemple http://192.168.1.10/xdr/"
    Goto fin
  ${EndIf}
  StrCpy $1 $4 9
  StrCpy $3 $4 4
  ${If} $1 == "localhost"
  ${OrIf} $3 == "127."
    StrCpy $0 "« $4 » désigne ce PC-ci. Indiquez l'adresse du PC serveur, par exemple http://192.168.1.10/xdr/"
    Goto fin
  ${EndIf}

  StrCpy $1 $Serveur "" $2
  ${If} $1 == ""
    StrCpy $Serveur "$Serveur/xdr/"
  ${ElseIf} $1 == "/"
    StrCpy $1 "xdr/"
    StrCpy $Serveur "$Serveur$1"
  ${Else}
    StrCpy $1 $Serveur "" -10
    ${If} $1 == "index.html"
      StrCpy $Serveur $Serveur -10
    ${EndIf}
    StrCpy $1 $Serveur 1 -1
    ${If} $1 != "/"
      StrCpy $Serveur "$Serveur/"
    ${EndIf}
  ${EndIf}

  fin:
  Pop $4
  Pop $3
  Pop $2
  Pop $1
FunctionEnd

; Demande à la console $R0 qui elle est, avec l'option $R1 de curl ; $R4 : sa réponse, vide si ce n'est pas Sentinelle
Function DemanderConsole
  Push $0
  Push $1
  StrCpy $R4 ""
  Delete "$PLUGINSDIR\reponse.txt"
  StrCpy $1 "api.php?action=session"
  StrCpy $R2 '"$SYSDIR\curl.exe" -s $R1 --connect-timeout 3 -m 8 -o "$PLUGINSDIR\reponse.txt" "$R0$1"'
  Call LancerCommande
  StrCpy $0 10000
  Call AttendreCommande
  ${If} $0 == "0"
    FileOpen $1 "$PLUGINSDIR\reponse.txt" r
    FileRead $1 $R4
    FileClose $1
    ${StrStr} $0 $R4 '"needs_setup"'
    ${If} $0 == ""
      StrCpy $R4 ""
    ${EndIf}
  ${EndIf}
  Pop $1
  Pop $0
FunctionEnd

; Texte qui suit $R3 dans la réponse $R4, jusqu'au premier caractère étranger à une adresse ; dans $R5
Function LireReponse
  Push $0
  Push $1
  Push $2
  StrCpy $R5 ""
  ${StrStr} $0 $R4 $R3
  StrLen $1 $R3
  ${Do}
    StrCpy $2 $0 1 $1
    ${If} $2 == ""
      ${ExitDo}
    ${EndIf}
    ${StrStr} $2 "abcdefghijklmnopqrstuvwxyz0123456789.:/_~%-" $2
    ${If} $2 == ""
      ${ExitDo}
    ${EndIf}
    StrCpy $2 $0 1 $1
    StrCpy $R5 "$R5$2"
    IntOp $1 $1 + 1
  ${Loop}
  Pop $2
  Pop $1
  Pop $0
FunctionEnd

; Adresse $R5 sans « http:// » ni ce qui suit le nom du serveur ; dans $R5
Function GarderHote
  Push $0
  Push $1
  ${StrStr} $R5 $R5 "://"
  StrCpy $R5 $R5 "" 3
  StrCpy $1 0
  ${Do}
    StrCpy $0 $R5 1 $1
    ${If} $0 == ""
    ${OrIf} $0 == ":"
    ${OrIf} $0 == "/"
      ${ExitDo}
    ${EndIf}
    IntOp $1 $1 + 1
  ${Loop}
  StrCpy $R5 $R5 $1
  Pop $1
  Pop $0
FunctionEnd

; Un serveur Sentinelle répond-il à l'adresse $Serveur ? Sa version dans $ServeurTrouve, vide sinon.
; $AdresseHttps : son adresse chiffrée, s'il en a une ; $Reconnue : 1 si ce PC fait déjà confiance à son certificat.
Function TesterServeur
  Push $0
  StrCpy $ServeurTrouve ""
  StrCpy $AdresseHttps ""
  StrCpy $Reconnue 0
  ${If} $Serveur != ""
    StrCpy $R0 $Serveur
    StrCpy $R1 "-k" ; un certificat fait maison ne doit pas empêcher de reconnaître le serveur (aucune donnée n'est envoyée)
    Call DemanderConsole
    StrCpy $R3 '"version":"'
    Call LireReponse
    StrCpy $ServeurTrouve $R5
    StrCpy $R3 '"secure":{"url":"'
    Call LireReponse
    StrCpy $0 $R5 8
    ${If} $0 == "https://"
      StrCpy $AdresseHttps $R5
      ; Rien ne prouve cette réponse : l'adresse n'est suivie sans code que si elle désigne le serveur demandé
      ; et si Windows accepte déjà son certificat.
      Call GarderHote
      StrCpy $0 $R5
      StrCpy $R5 $Serveur
      Call GarderHote
      ${If} $R5 == $0
        StrCpy $R0 $AdresseHttps
        StrCpy $R1 "--ssl-no-revoke" ; une autorité faite maison n'a pas de liste de révocation
        Call DemanderConsole
        ${If} $R4 != ""
          StrCpy $Reconnue 1
        ${EndIf}
      ${EndIf}
    ${EndIf}
  ${EndIf}
  Pop $0
FunctionEnd

; -----------------------------------------------------------------------------
; Page : rôle de ce PC
; -----------------------------------------------------------------------------
Function PageRole
  ${If} $DejaServeur = 0
  ${AndIf} $ServeurCherche != 1
    StrCpy $ServeurCherche 1
    Call NormaliserAdresse
    ${If} $0 == ""
      !insertmacro MUI_HEADER_TEXT "Rôle de ce PC" "Recherche de votre serveur Sentinelle sur le réseau..."
      System::Call 'user32::RedrawWindow(p $HWNDPARENT, p 0, p 0, i 0x185)' ; la fenêtre ne se redessine pas pendant la recherche
      Call TesterServeur
    ${EndIf}
  ${EndIf}
  !insertmacro MUI_HEADER_TEXT "Rôle de ce PC" "Un seul PC sert de serveur ; les autres ouvrent sa console."

  nsDialogs::Create 1018
  Pop $0
  ${If} $0 == error
    Abort
  ${EndIf}
  CreateFont $Gras "$(^Font)" "$(^FontSize)" 700

  ${NSD_CreateFirstRadioButton} 0 1u 100% 11u "S&erveur : un seul PC, qui reste allumé"
  Pop $hServeur
  SendMessage $hServeur ${WM_SETFONT} $Gras 1
  ${NSD_CreateLabel} 13u 14u 286u 34u "Installe la console, sa base de données et la surveillance du réseau (une analyse par minute). Ajoute IIS et PHP s'ils manquent. Avant toute modification, l'assistant vous montre ce qui va changer."
  Pop $0
  ${NSD_CreateAdditionalRadioButton} 0 54u 100% 11u "P&oste de consultation : tous les autres PC"
  Pop $hPoste
  SendMessage $hPoste ${WM_SETFONT} $Gras 1
  ${NSD_CreateLabel} 13u 67u 286u 26u "Ajoute un raccourci « Sentinelle XDR » qui ouvre la console du serveur dans sa propre fenêtre et, si vous le voulez, un agent qui lui envoie l'état de ce PC."
  Pop $0

  ${If} $DejaServeur = 1
    StrCpy $1 "Ce PC est déjà le serveur Sentinelle : il sera mis à jour vers la version ${VERSION}. Vos données et vos réglages sont conservés."
    EnableWindow $hPoste 0
  ${ElseIf} $ServeurTrouve != ""
    StrCpy $1 "Un serveur Sentinelle (version $ServeurTrouve) répond déjà à $Serveur$\r$\nPour ce PC, choisissez « Poste de consultation »."
  ${Else}
    StrCpy $1 "Première installation ? Commencez par le serveur : son adresse s'affichera à la fin, et vous la donnerez aux autres PC."
  ${EndIf}
  ${NSD_CreateLabel} 0 106u 100% 30u "$1"
  Pop $0

  ${If} $Role == "serveur"
    ${NSD_Check} $hServeur
    ${NSD_SetFocus} $hServeur
  ${Else}
    ${NSD_Check} $hPoste
    ${NSD_SetFocus} $hPoste
  ${EndIf}
  nsDialogs::Show
FunctionEnd

Function QuitterRole
  ${NSD_GetState} $hServeur $0
  ${If} $0 = ${BST_CHECKED}
    ${If} $DejaServeur = 0
    ${AndIf} $ServeurTrouve != ""
      MessageBox MB_YESNO|MB_ICONEXCLAMATION|MB_DEFBUTTON2 "Un serveur Sentinelle répond déjà à $Serveur$\r$\n$\r$\nDeux serveurs se gêneraient : horaires de coupure appliqués deux fois, alertes en double, deux bases de données différentes.$\r$\n$\r$\nInstaller quand même un second serveur sur ce PC ?" IDYES +2
      Abort
    ${EndIf}
    StrCpy $Role "serveur"
  ${Else}
    StrCpy $Role "poste"
  ${EndIf}
FunctionEnd

; Case présente sur la page de l'adresse (poste) et sur celle des options (serveur) ; la console en reprend l'intitulé
!define CASE_AGENT "En&voyer l'état de ce PC à la console"
!define TEXTE_AGENT "Un agent en lecture seule suit l'antivirus, le pare-feu et les mises à jour de ce PC. Il ne lit ni fichiers, ni messages, ni navigation, et n'obéit à aucun ordre."

; -----------------------------------------------------------------------------
; Page : adresse du serveur (poste de consultation)
; -----------------------------------------------------------------------------
Function PageAdresse
  ${If} $Role != "poste"
    Abort
  ${EndIf}
  !insertmacro MUI_HEADER_TEXT "Adresse du serveur" "Elle s'affiche à la fin de l'installation du serveur."
  nsDialogs::Create 1018
  Pop $0
  ${If} $0 == error
    Abort
  ${EndIf}
  ${NSD_CreateLabel} 0 1u 100% 10u "&Adresse du serveur Sentinelle (exemple : http://192.168.1.10/xdr/) :"
  Pop $0
  ${NSD_CreateText} 0 13u 222u 13u "$Serveur"
  Pop $hAdresse
  ${NSD_OnChange} $hAdresse EffacerResultat
  ${NSD_CreateButton} 228u 12u 72u 15u "&Tester"
  Pop $0
  ${NSD_OnClick} $0 CliquerTester
  ${NSD_CreateLabel} 0 31u 100% 18u ""
  Pop $hResultat
  ${NSD_CreateCheckbox} 0 53u 100% 11u "${CASE_AGENT}"
  Pop $hAgent
  ${If} $OptAgent = 1
    ${NSD_Check} $hAgent
  ${EndIf}
  ${NSD_CreateLabel} 13u 65u 286u 34u "${TEXTE_AGENT} Prévenez les personnes qui utilisent ce PC : ce qui part se lit dans son menu Démarrer."
  Pop $0
  ${NSD_CreateCheckbox} 0 102u 100% 11u "Ajouter aussi un raccourci sur le &Bureau"
  Pop $hBureau
  ${If} $OptBureau = 1
    ${NSD_Check} $hBureau
  ${EndIf}
  ${NSD_CreateLabel} 0 119u 100% 18u "Ce PC doit être relié au réseau de la maison (câble ou Wi-Fi). Sur un téléphone ou une tablette, ouvrez simplement cette adresse dans le navigateur et suivez la page."
  Pop $0
  GetDlgItem $hSuivant $HWNDPARENT 1
  Call NommerSuivant
  ${NSD_SetFocus} $hAdresse
  nsDialogs::Show
FunctionEnd

; Page de l'adresse : le code du certificat reste-t-il à demander, ou l'installation commence-t-elle ?
Function NommerSuivant
  ${If} $AdresseHttps != ""
  ${AndIf} $Reconnue = 0
    SendMessage $hSuivant ${WM_SETTEXT} 0 "STR:&Suivant >"
  ${Else}
    SendMessage $hSuivant ${WM_SETTEXT} 0 "STR:&Installer"
  ${EndIf}
FunctionEnd

Function EffacerResultat
  Pop $0
  ${NSD_SetText} $hResultat ""
FunctionEnd

Function CliquerTester
  Pop $0
  ${NSD_GetText} $hAdresse $Serveur
  Call NormaliserAdresse
  ${If} $0 != ""
    ${NSD_SetText} $hResultat "$0"
    Return
  ${EndIf}
  ${NSD_SetText} $hAdresse "$Serveur"
  ${NSD_SetText} $hResultat "Test en cours..."
  System::Call 'user32::UpdateWindow(p $hResultat)' ; la fenêtre ne se redessine pas pendant le test
  Call TesterServeur
  Call NommerSuivant
  ${If} $ServeurTrouve != ""
    StrCpy $0 ""
    ${If} $Reconnue = 1
      StrCpy $0 " Ce PC reconnaît déjà son certificat (HTTPS)."
    ${ElseIf} $AdresseHttps != ""
      StrCpy $0 " Le code de son certificat sera demandé à l'étape suivante."
    ${EndIf}
    ${NSD_SetText} $hResultat "Trouvé : Sentinelle XDR $ServeurTrouve répond à cette adresse.$0"
  ${Else}
    ${NSD_SetText} $hResultat "Aucune réponse de Sentinelle. Vérifiez l'adresse, que le PC serveur est allumé et que ce PC est sur le réseau de la maison."
  ${EndIf}
FunctionEnd

Function QuitterAdresse
  ${NSD_GetText} $hAdresse $Serveur
  Call NormaliserAdresse
  ${If} $0 != ""
    MessageBox MB_OK|MB_ICONEXCLAMATION "$0"
    Abort
  ${EndIf}
  ${NSD_SetText} $hAdresse "$Serveur"
  ${NSD_GetState} $hBureau $OptBureau
  ${NSD_GetState} $hAgent $OptAgent
  Call TesterServeur
  ${If} $ServeurTrouve == ""
    MessageBox MB_YESNO|MB_ICONEXCLAMATION|MB_DEFBUTTON2 "Aucun serveur Sentinelle ne répond à $Serveur$\r$\n$\r$\nVérifiez l'adresse, que le PC serveur est allumé et que ce PC est sur le réseau de la maison.$\r$\n$\r$\nCréer quand même le raccourci ? L'agent, lui, a besoin du serveur : il ne sera ni ajouté, ni modifié." IDYES +2
    Abort
    StrCpy $OptAgent 2
  ${ElseIf} $OptAgent = 1
    ${VersionCompare} "$ServeurTrouve" "1.4.0" $0
    ${If} $0 = 2
      MessageBox MB_YESNO|MB_ICONEXCLAMATION|MB_DEFBUTTON2 "Le serveur est en version $ServeurTrouve : il ne sait pas encore recevoir l'état des PC.$\r$\n$\r$\nMettez-le d'abord à jour en lançant ce même fichier sur le PC serveur, puis revenez ici.$\r$\n$\r$\nContinuer quand même, sans l'agent ?" IDYES +2
      Abort
      StrCpy $OptAgent 2
    ${EndIf}
  ${EndIf}
  ${If} $Reconnue = 1
    StrCpy $Serveur $AdresseHttps
    StrCpy $CodeSaisi ""
  ${EndIf}
FunctionEnd

; -----------------------------------------------------------------------------
; Page : code du certificat (poste de consultation, console en HTTPS que ce PC ne connaît pas encore)
; -----------------------------------------------------------------------------
Function PageConfiance
  ${If} $Role != "poste"
  ${OrIf} $AdresseHttps == ""
  ${OrIf} $Reconnue = 1
    StrCpy $CodeSaisi ""
    Abort
  ${EndIf}
  !insertmacro MUI_HEADER_TEXT "Code du certificat" "Il prouve à ce PC qu'il parle bien à votre serveur."
  nsDialogs::Create 1018
  Pop $0
  ${If} $0 == error
    Abort
  ${EndIf}
  ${NSD_CreateLabel} 0 1u 100% 26u "La console chiffre ses échanges (HTTPS) avec un certificat que votre serveur a fabriqué lui-même : ce PC ne peut pas le connaître d'avance. Il le vérifie avec le code affiché par le serveur."
  Pop $0
  ${NSD_CreateLabel} 0 32u 100% 9u "&Code du certificat (16 caractères) :"
  Pop $0
  ${NSD_CreateText} 0 43u 170u 16u "$CodeSaisi"
  Pop $hCode
  CreateFont $1 "Consolas" 12 700
  SendMessage $hCode ${WM_SETFONT} $1 1
  ${NSD_CreateLabel} 0 65u 100% 26u "Où le lire : sur le PC serveur, à la fin de l'installation ou dans Sentinelle, Paramètres > Connexion chiffrée. Il est aussi sur vos autres PC déjà passés en HTTPS : « Mes PC », bouton « Ajouter un PC »."
  Pop $0
  ${NSD_CreateLabel} 0 95u 100% 18u "Ne le prenez jamais dans un message, ni sur une page ouverte depuis ce PC-ci : c'est là qu'un intrus afficherait le sien."
  Pop $0
  ${NSD_CreateLabel} 0 119u 100% 18u "Vous ne l'avez pas ? Laissez la case vide : la console s'ouvrira sur une page d'aide, et vous pourrez relancer ce fichier plus tard."
  Pop $hEtat
  GetDlgItem $hSuivant $HWNDPARENT 1
  SendMessage $hSuivant ${WM_SETTEXT} 0 "STR:&Installer"
  ${NSD_SetFocus} $hCode
  nsDialogs::Show
FunctionEnd

; Ne garde de $CodeSaisi que ce qui peut former un code : tirets, espaces et guillemets disparaissent.
; $0 : message d'erreur, vide si le code est vide ou utilisable
Function NettoyerCode
  Push $1
  Push $2
  Push $3
  StrCpy $0 ""
  StrCpy $1 $CodeSaisi
  StrCpy $CodeSaisi ""
  ${Do}
    StrCpy $2 $1 1
    ${If} $2 == ""
      ${ExitDo}
    ${EndIf}
    StrCpy $1 $1 "" 1
    ${StrStr} $3 "0123456789ABCDEFOIL" $2 ; O, I et L : un zéro ou un un mal lus, que le script corrige
    ${If} $3 != ""
      StrCpy $CodeSaisi "$CodeSaisi$2"
    ${ElseIf} $2 != "-"
    ${AndIf} $2 != " "
    ${AndIf} $2 != ":"
      StrCpy $0 "Ce code contient « $2 ». Il ne comporte que des chiffres et les lettres A à F."
    ${EndIf}
  ${Loop}
  StrLen $1 $CodeSaisi
  ${If} $0 == ""
  ${AndIf} $1 <> 0
  ${AndIf} $1 < 16
    StrCpy $0 "Il manque une partie du code : il compte 16 caractères, et vous en avez saisi $1."
  ${EndIf}
  Pop $3
  Pop $2
  Pop $1
FunctionEnd

Function ExtraireConfiance
  SetDetailsPrint none
  SetOutPath "$PLUGINSDIR"
  File "${PAQUET}/tools/Confiance-Https.ps1"
  Delete "$PLUGINSDIR\rapport\confiance.ini"
  SetDetailsPrint both
FunctionEnd

; Résultat de Confiance-Https.ps1 ($0 : son code de sortie) ; $1 : message, $2 : adresse de la console en HTTPS
Function LireConfiance
  ReadINIStr $1 "$PLUGINSDIR\rapport\confiance.ini" "Confiance" "Message"
  ReadINIStr $2 "$PLUGINSDIR\rapport\confiance.ini" "Confiance" "Adresse"
  ${If} $1 == ""
    StrCpy $1 "Windows a empêché la vérification (code $0) : le Contrôle intelligent des applications ou une règle de sécurité bloque les scripts non signés."
  ${EndIf}
FunctionEnd

; Retour à la case du code après une erreur, son contenu sélectionné : la frappe suivante le remplace
Function RetourAuCode
  ${NSD_SetFocus} $hCode
  SendMessage $hCode ${EM_SETSEL} 0 -1
FunctionEnd

Function QuitterConfiance
  ${NSD_GetText} $hCode $CodeSaisi
  Call NettoyerCode
  ${If} $0 != ""
    MessageBox MB_OK|MB_ICONEXCLAMATION "$0"
    Call RetourAuCode
    Abort
  ${EndIf}
  ${If} $CodeSaisi == ""
    MessageBox MB_YESNO|MB_ICONEXCLAMATION|MB_DEFBUTTON2 "Continuer sans vérifier le certificat du serveur ?$\r$\n$\r$\nLe navigateur affichera un avertissement à chaque ouverture de la console, et l'état de ce PC partira sans chiffrement.$\r$\n$\r$\nPour y remédier plus tard, relancez ce fichier avec le code." IDYES sans
    Call RetourAuCode
    Abort
    sans:
    Return
  ${EndIf}
  ${NSD_SetText} $hEtat "Vérification en cours, patientez..."
  System::Call 'user32::RedrawWindow(p $HWNDPARENT, p 0, p 0, i 0x185)' ; la fenêtre ne se redessine pas pendant la vérification
  Call ExtraireConfiance
  StrCpy $R2 '${POWERSHELL} -File "$PLUGINSDIR\Confiance-Https.ps1" -Serveur "$Serveur" -Code "$CodeSaisi" -Verifier -Rapport "$PLUGINSDIR\rapport"'
  Call LancerCommande
  StrCpy $0 90000
  Call AttendreCommande
  ${NSD_SetText} $hEtat ""
  ${If} $0 != "0"
    Call LireConfiance
    MessageBox MB_OK|MB_ICONEXCLAMATION "$1$\r$\n$\r$\nRien n'a été modifié sur ce PC."
    Call RetourAuCode
    Abort
  ${EndIf}
FunctionEnd

; -----------------------------------------------------------------------------
; Page : options du serveur
; -----------------------------------------------------------------------------
Function PageOptions
  ${If} $Role != "serveur"
    Abort
  ${EndIf}
  !insertmacro MUI_HEADER_TEXT "Options du serveur" "Rien n'est modifié avant l'étape suivante, qui analyse ce PC."
  nsDialogs::Create 1018
  Pop $0
  ${If} $0 == error
    Abort
  ${EndIf}
  ${NSD_CreateCheckbox} 0 1u 100% 11u "&Limiter l'accès au réseau de la maison (recommandé)"
  Pop $hPareFeu
  ${If} $OptPareFeu = 1
    ${NSD_Check} $hPareFeu
  ${EndIf}
  ${NSD_CreateLabel} 13u 13u 286u 18u "Règle le pare-feu Windows : la console n'est joignable que depuis chez vous (et par VPN). Sans cela, Internet pourrait l'atteindre en IPv6."
  Pop $0
  ${NSD_CreateCheckbox} 0 35u 100% 11u "${CASE_AGENT}"
  Pop $hAgent
  ${If} $OptAgent = 1
    ${NSD_Check} $hAgent
  ${EndIf}
  ${NSD_CreateLabel} 13u 47u 286u 18u "${TEXTE_AGENT}"
  Pop $0
  ${NSD_CreateCheckbox} 0 69u 100% 11u "Installer aussi AdGuard &Home (gratuit)"
  Pop $hAdGuard
  ${If} $OptAdGuard = 1
    ${NSD_Check} $hAdGuard
  ${EndIf}
  ${If} ${FileExists} "$PROGRAMFILES64\AdGuardHome\AdGuardHome.exe"
    StrCpy $1 "Déjà installé sur ce PC."
    ${NSD_Uncheck} $hAdGuard
    EnableWindow $hAdGuard 0
  ${Else}
    StrCpy $1 "Nécessaire à l'onglet Enfants : il montre les applications utilisées et filtre par le DNS. Vous pourrez l'ajouter plus tard en relançant ce fichier."
  ${EndIf}
  ${NSD_CreateLabel} 13u 81u 286u 18u "$1"
  Pop $0
  ${NSD_CreateCheckbox} 0 103u 100% 11u "Ajouter un raccourci sur le &Bureau"
  Pop $hBureau
  ${If} $OptBureau = 1
    ${NSD_Check} $hBureau
  ${EndIf}
  ${If} $DejaServeur = 1
    StrCpy $1 "La console reste dans ${SITE}, et vos données dans leur dossier actuel."
  ${Else}
    StrCpy $1 "La console va dans ${SITE}, les données dans C:\SentinelleDonnees. Pour d'autres dossiers, utilisez la version ZIP et INSTALLER.cmd."
  ${EndIf}
  ${NSD_CreateLabel} 0 120u 100% 18u "$1"
  Pop $0
  GetDlgItem $hSuivant $HWNDPARENT 1
  SendMessage $hSuivant ${WM_SETTEXT} 0 "STR:&Analyser >"
  nsDialogs::Show
FunctionEnd

Function QuitterOptions
  ${NSD_GetState} $hPareFeu $OptPareFeu
  ${NSD_GetState} $hAdGuard $OptAdGuard
  ${NSD_GetState} $hAgent $OptAgent
  ${NSD_GetState} $hBureau $OptBureau
FunctionEnd

; Options du script PowerShell, dans $R1
Function OptionsScript
  StrCpy $R1 ""
  ${If} $OptPareFeu != 1
    StrCpy $R1 "-SansPareFeu "
  ${EndIf}
  ${If} $OptHttps != 1
    StrCpy $R1 "$R1-SansHttps "
  ${EndIf}
  ${If} $OptAdGuard = 1
    StrCpy $R1 "$R1-AdGuard"
  ${Else}
    StrCpy $R1 "$R1-SansAdGuard"
  ${EndIf}
FunctionEnd

; -----------------------------------------------------------------------------
; Page : analyse du PC (le script tourne en simulation, sans fenêtre, et rend la liste des changements)
; -----------------------------------------------------------------------------
Function PageAnalyse
  ${If} $Role != "serveur"
    Abort
  ${EndIf}
  !insertmacro MUI_HEADER_TEXT "Ce qui va changer sur ce PC" "Rien n'est encore modifié."
  nsDialogs::Create 1018
  Pop $0
  ${If} $0 == error
    Abort
  ${EndIf}
  ${NSD_CreateLabel} 0 0 100% 18u "Analyse de ce PC en cours, patientez..."
  Pop $hEtat
  nsDialogs::CreateControl "msctls_progress32" ${DEFAULT_STYLES}|0x08 0 0 20u 100% 7u ""
  Pop $hBarre
  SendMessage $hBarre ${PBM_SETMARQUEE} 1 40
  nsDialogs::CreateControl "EDIT" ${DEFAULT_STYLES}|${WS_VSCROLL}|${WS_TABSTOP}|${ES_MULTILINE}|${ES_READONLY}|${ES_AUTOVSCROLL} ${WS_EX_CLIENTEDGE} 0 20u 100% 119u ""
  Pop $hPlan
  ShowWindow $hPlan ${SW_HIDE}
  GetDlgItem $hSuivant $HWNDPARENT 1
  EnableWindow $hSuivant 0

  Call LancerAnalyse
  ${NSD_CreateTimer} SuivreAnalyse 400
  nsDialogs::Show
  ; page quittée (Précédent ou Annuler) pendant l'analyse : elle ne fait que lire, on peut l'arrêter
  ${If} $Processus <> 0
    System::Call 'kernel32::TerminateProcess(p $Processus, i 1)'
    System::Call 'kernel32::CloseHandle(p $Processus)'
    StrCpy $Processus 0
  ${EndIf}
FunctionEnd

Function LancerAnalyse
  ${If} $PaquetExtrait != 1
    SetOutPath "$PLUGINSDIR\paquet"
    !insertmacro CopierPaquet
    StrCpy $PaquetExtrait 1
  ${EndIf}
  SetOutPath "$PLUGINSDIR"
  RMDir /r "$PLUGINSDIR\analyse"
  Call OptionsScript
  StrCpy $R2 '${POWERSHELL} -File "$PLUGINSDIR\paquet\tools\Installer-XDR.ps1" -Simulation -Oui -DossierJournal "$PLUGINSDIR" -Rapport "$PLUGINSDIR\analyse" $R1'
  Call LancerCommande
FunctionEnd

Function SuivreAnalyse
  StrCpy $0 0
  Call AttendreCommande
  ${If} $0 == "attente"
    Return
  ${EndIf}
  StrCpy $1 $0
  ${NSD_KillTimer} SuivreAnalyse

  ShowWindow $hBarre ${SW_HIDE}
  ShowWindow $hPlan ${SW_SHOW}
  ClearErrors
  FileOpen $2 "$PLUGINSDIR\analyse\plan.txt" r
  ${If} ${Errors}
    StrCpy $1 "sans résultat ($1)"
    SendMessage $hPlan ${EM_REPLACESEL} 0 "STR:PowerShell s'est arrêté $1.$\r$\n$\r$\nCauses possibles : une règle de sécurité de ce PC bloque les scripts, ou un antivirus. Pour voir le message exact, utilisez la version ZIP et INSTALLER.cmd."
  ${Else}
    StrCpy $4 ""
    ${If} $1 == "0"
      ${If} $OptAgent = 1
        StrCpy $4 "ajouter l'agent"
        ${If} ${FileExists} "${AGENT}\agent.json"
          StrCpy $4 "mettre à jour l'agent"
        ${EndIf}
        StrCpy $4 "$\r$\n  - $4 : tous les quarts d'heure, une tâche planifiée lit l'état de ce PC et l'envoie à la console$\r$\n"
      ${ElseIf} ${FileExists} "${AGENT}\agent.json"
        StrCpy $4 "$\r$\n  - retirer l'agent : l'état de ce PC ne sera plus suivi$\r$\n"
      ${EndIf}
    ${EndIf}
    ${Do}
      ClearErrors
      FileReadUTF16LE $2 $3
      ${If} ${Errors}
        ${ExitDo}
      ${EndIf}
      SendMessage $hPlan ${EM_REPLACESEL} 0 "STR:$3$4" ; $4 suit la première ligne, qui est le titre de la liste
      StrCpy $4 ""
    ${Loop}
    FileClose $2
  ${EndIf}
  SendMessage $hPlan ${EM_SETSEL} 0 0
  SendMessage $hPlan ${EM_SCROLLCARET} 0 0
  ${If} $1 == "0"
    ${NSD_SetText} $hEtat "Voici ce que l'installation va changer. Cliquez sur Installer pour l'appliquer, ou sur Annuler : rien n'a été modifié."
    EnableWindow $hSuivant 1
    ${NSD_SetFocus} $hSuivant
  ${Else}
    ${NSD_SetText} $hEtat "L'installation ne peut pas continuer. Corrigez le point ci-dessous, puis cliquez sur Précédent et relancez l'analyse. Rien n'a été modifié."
  ${EndIf}
FunctionEnd

; -----------------------------------------------------------------------------
; Installation
; -----------------------------------------------------------------------------
Section "Sentinelle XDR"
  SetRegView 64
  SetShellVarContext all
  ${If} $Role == "serveur"
    Call InstallerServeur
  ${Else}
    Call InstallerPoste
  ${EndIf}
SectionEnd

; Icône, désinstallation et entrée dans « Applications installées »
Function EnregistrerProgramme
  SetOutPath "$INSTDIR"
  File "sentinelle.ico"
  WriteUninstaller "$INSTDIR\Desinstaller.exe"
  WriteRegStr HKLM "${CLE_PRODUIT}" "Role" "$Role"
  WriteRegStr HKLM "${CLE_PRODUIT}" "Version" "${VERSION}"
  WriteRegStr HKLM "${CLE_PRODUIT}" "Serveur" "$Serveur"
  ${If} $Role == "serveur"
    WriteRegStr HKLM "${CLE_DESINSTALLATION}" "DisplayName" "${NOM} (serveur)"
  ${Else}
    WriteRegStr HKLM "${CLE_DESINSTALLATION}" "DisplayName" "${NOM} (poste de consultation)"
  ${EndIf}
  WriteRegStr HKLM "${CLE_DESINSTALLATION}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKLM "${CLE_DESINSTALLATION}" "DisplayIcon" "$INSTDIR\sentinelle.ico"
  WriteRegStr HKLM "${CLE_DESINSTALLATION}" "Publisher" "Projet personnel"
  WriteRegStr HKLM "${CLE_DESINSTALLATION}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${CLE_DESINSTALLATION}" "UninstallString" '"$INSTDIR\Desinstaller.exe"'
  WriteRegStr HKLM "${CLE_DESINSTALLATION}" "QuietUninstallString" '"$INSTDIR\Desinstaller.exe" /S'
  WriteRegDWORD HKLM "${CLE_DESINSTALLATION}" "NoModify" 1
  WriteRegDWORD HKLM "${CLE_DESINSTALLATION}" "NoRepair" 1
  SetDetailsPrint none
  ; dossier de départ des raccourcis : le nôtre serait occupé, donc impossible à retirer, tant que la console est ouverte
  SetOutPath "$WINDIR"
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2 ; affiche sinon son décompte, en anglais
  SetDetailsPrint both
  WriteRegDWORD HKLM "${CLE_DESINSTALLATION}" "EstimatedSize" $0
FunctionEnd

; Edge ou Chrome, qui savent ouvrir une adresse dans sa propre fenêtre ; $0 vide s'il n'y a ni l'un ni l'autre
Function TrouverNavigateur
  ReadRegStr $0 HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe" ""
  ${IfNot} ${FileExists} "$0"
    ReadEnvStr $0 "ProgramFiles(x86)"
    StrCpy $0 "$0\Microsoft\Edge\Application\msedge.exe"
  ${EndIf}
  ${IfNot} ${FileExists} "$0"
    ReadRegStr $0 HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe" ""
  ${EndIf}
  ${IfNot} ${FileExists} "$0"
    StrCpy $0 ""
  ${EndIf}
FunctionEnd

; Raccourci $R0 (chemin sans extension) vers $AdresseOuvrir
Function CreerRaccourci
  Call TrouverNavigateur
  ${If} $0 != ""
    CreateShortCut "$R0.lnk" "$0" '--app="$AdresseOuvrir"' "$INSTDIR\sentinelle.ico" 0 SW_SHOWNORMAL "" "Console de sécurité du réseau de la maison"
  ${Else}
    WriteINIStr "$R0.url" "InternetShortcut" "URL" "$AdresseOuvrir"
    WriteINIStr "$R0.url" "InternetShortcut" "IconFile" "$INSTDIR\sentinelle.ico"
    WriteINIStr "$R0.url" "InternetShortcut" "IconIndex" "0"
  ${EndIf}
FunctionEnd

; Installe, met à jour ou retire l'agent, selon $OptAgent. La console de ce PC est à l'adresse $AdresseOuvrir.
Function GererAgent
  StrCpy $CodeAgent ""
  ${If} $OptAgent = 0
    Call RetirerAgent
    WriteRegStr HKLM "${CLE_PRODUIT}" "Agent" "0"
  ${ElseIf} $OptAgent = 1
    DetailPrint "Agent de ce PC"
    SetDetailsPrint none
    SetOutPath "${AGENT}"
    File "${PAQUET}/tools/Agent-Sentinelle.ps1"
    SetOutPath "$WINDIR"
    Delete "$PLUGINSDIR\rapport\agent.ini"
    SetDetailsPrint both
    StrCpy $R1 '"${AGENT}\Agent-Sentinelle.ps1" -Installer -Serveur "$AdresseOuvrir"'
    Call ExecuterScript
    ReadINIStr $1 "$PLUGINSDIR\rapport\agent.ini" "Agent" "Message"
    ReadINIStr $2 "$PLUGINSDIR\rapport\agent.ini" "Agent" "Resultat"
    ${If} $0 != "0"
      ${If} $1 == ""
        StrCpy $1 "Windows empêche l'agent de fonctionner (code $0) : le Contrôle intelligent des applications ou une règle de sécurité bloque les scripts non signés."
      ${EndIf}
      ${IfNot} ${FileExists} "${AGENT}\agent.json" ; première installation : rien ne doit rester
        Delete "${AGENT}\Agent-Sentinelle.ps1"
        RMDir "${AGENT}"
      ${EndIf}
      MessageBox MB_OK|MB_ICONEXCLAMATION "L'agent n'a pas pu être installé ou mis à jour :$\r$\n$\r$\n$1$\r$\n$\r$\nLe reste de l'installation est terminé. Pour réessayer, relancez ce fichier." /SD IDOK
      SetErrorLevel 4
    ${Else}
      WriteRegStr HKLM "${CLE_PRODUIT}" "Agent" "1"
      ${If} $2 = 10
        ReadINIStr $CodeAgent "$PLUGINSDIR\rapport\agent.ini" "Agent" "Code"
      ${ElseIf} $2 <> 0
        MessageBox MB_OK|MB_ICONEXCLAMATION "L'agent est installé, mais son premier envoi n'a pas abouti :$\r$\n$\r$\n$1$\r$\n$\r$\nIl réessaiera tous les quarts d'heure." /SD IDOK
      ${EndIf}
    ${EndIf}
  ${EndIf}
FunctionEnd

; Passe à l'adresse chiffrée de la console, après avoir vérifié le code de son certificat
Function EtablirConfiance
  ${If} ${Silent} ; aucune page n'a interrogé le serveur
    Call TesterServeur
    ${If} $Reconnue = 1
      StrCpy $Serveur $AdresseHttps
    ${EndIf}
  ${EndIf}
  ${If} $CodeSaisi != ""
    DetailPrint "Certificat de la console"
    Call ExtraireConfiance
    StrCpy $R1 '"$PLUGINSDIR\Confiance-Https.ps1" -Serveur "$Serveur" -Code "$CodeSaisi"'
    Call ExecuterScript
    Call LireConfiance
    ${If} $0 != "0"
      MessageBox MB_OK|MB_ICONEXCLAMATION "$1$\r$\n$\r$\nL'installation s'arrête ici, sans rien modifier sur ce PC. Pour vous passer du HTTPS, relancez ce fichier et laissez la case du code vide." /SD IDOK
      SetErrorLevel 5
      Abort "Installation interrompue."
    ${EndIf}
    StrCpy $Serveur $2
    StrCpy $Reconnue 1
  ${ElseIf} $AdresseHttps != ""
  ${AndIf} $Reconnue = 0
    DetailPrint "Certificat de la console non vérifié : aucun code n'a été donné"
  ${EndIf}
FunctionEnd

Function InstallerPoste
  Call EtablirConfiance
  StrCpy $AdresseOuvrir $Serveur
  Call EnregistrerProgramme
  !insertmacro SupprimerRaccourcis
  StrCpy $R0 "$SMPROGRAMS\${NOM}"
  Call CreerRaccourci
  StrCpy $TexteFin "Le raccourci « ${NOM} » est dans le menu Démarrer"
  ${If} $OptBureau = 1
    StrCpy $R0 "$DESKTOP\${NOM}"
    Call CreerRaccourci
    StrCpy $TexteFin "$TexteFin et sur le Bureau"
  ${EndIf}
  DetailPrint "Raccourci créé vers $AdresseOuvrir"
  Call GererAgent
  StrCpy $TitreFin "Ce PC est prêt"
  StrCpy $TexteFin "$TexteFin.$\r$\n$\r$\nIl ouvre la console du serveur :$\r$\n$AdresseOuvrir$\r$\n$\r$\nConnectez-vous avec le mot de passe choisi sur le serveur."
  ${If} $AdresseHttps != ""
  ${AndIf} $Reconnue = 0
    StrCpy $TitreFin "Il reste une étape"
    StrCpy $TexteFin "Ce PC n'a pas vérifié le certificat du serveur : le raccourci « ${NOM} » ouvrira une page d'aide, et le navigateur affichera un avertissement.$\r$\n$\r$\nPour terminer, relancez ce fichier avec le code du certificat (sur le serveur : Paramètres > Connexion chiffrée)."
  ${EndIf}
FunctionEnd

Function InstallerServeur
  DetailPrint "Copie des fichiers dans $INSTDIR"
  SetDetailsPrint none
  RMDir /r "$INSTDIR\paquet"
  SetOutPath "$INSTDIR\paquet"
  !insertmacro CopierPaquet
  CreateDirectory "$INSTDIR\journaux"
  SetDetailsPrint both
  StrCpy $Serveur ""
  Call RetirerConfiance ; ce PC était le poste d'un autre serveur
  Call EnregistrerProgramme

  Call OptionsScript
  StrCpy $R1 '"$INSTDIR\paquet\tools\Installer-XDR.ps1" -Oui -DossierJournal "$INSTDIR\journaux" $R1'
  Call ExecuterScript
  ${If} $0 != "0"
    ReadINIStr $1 "$PLUGINSDIR\rapport\resume.ini" "Resultat" "Erreur"
    ${If} $1 == ""
      StrCpy $1 "PowerShell s'est arrêté (code $0)."
    ${EndIf}
    MessageBox MB_OK|MB_ICONEXCLAMATION "L'installation du serveur s'est arrêtée :$\r$\n$\r$\n$1$\r$\n$\r$\nVos données n'ont pas été touchées. Corrigez ce point puis relancez ce fichier : il reprend là où il faut.$\r$\n$\r$\nJournal complet : $INSTDIR\journaux" /SD IDOK
    SetErrorLevel 1
    Abort "Installation interrompue. Journal complet : $INSTDIR\journaux"
  ${EndIf}

  ReadINIStr $AdresseOuvrir "$PLUGINSDIR\rapport\resume.ini" "Resultat" "AdresseLocale"
  ReadINIStr $Serveur "$PLUGINSDIR\rapport\resume.ini" "Resultat" "AdresseMaison"
  ReadINIStr $CodeCertificat "$PLUGINSDIR\rapport\resume.ini" "Resultat" "CodeHttps"
  ReadINIStr $3 "$PLUGINSDIR\rapport\resume.ini" "Resultat" "AdresseGuide"
  ReadINIStr $Avertissements "$PLUGINSDIR\rapport\resume.ini" "Resultat" "Avertissements"
  ${If} $AdresseOuvrir == ""
    StrCpy $AdresseOuvrir "http://localhost/xdr/"
  ${EndIf}
  WriteRegStr HKLM "${CLE_PRODUIT}" "Serveur" "$Serveur"
  ReadINIStr $1 "$PLUGINSDIR\rapport\resume.ini" "Resultat" "Donnees"
  WriteRegStr HKLM "${CLE_PRODUIT}" "Donnees" "$1"

  !insertmacro SupprimerRaccourcis
  CreateDirectory "$SMPROGRAMS\${NOM}"
  StrCpy $R0 "$SMPROGRAMS\${NOM}\${NOM}"
  Call CreerRaccourci
  CreateShortCut "$SMPROGRAMS\${NOM}\Tutoriel - Associer la Freebox.lnk" "$INSTDIR\paquet\docs\Tutoriel-Associer-Freebox.pdf"
  CreateShortCut "$SMPROGRAMS\${NOM}\Tutoriel - AdGuard Home.lnk" "$INSTDIR\paquet\docs\Tutoriel-AdGuard-Home.pdf"
  CreateShortCut "$SMPROGRAMS\${NOM}\Tutoriel - Passer en HTTPS.lnk" "$INSTDIR\paquet\docs\Tutoriel-HTTPS.pdf"
  CreateShortCut "$SMPROGRAMS\${NOM}\Journaux d'installation.lnk" "$INSTDIR\journaux"
  ${If} $OptBureau = 1
    StrCpy $R0 "$DESKTOP\${NOM}"
    Call CreerRaccourci
  ${EndIf}

  Call GererAgent
  StrCpy $TitreFin "Le serveur est en service"
  ${If} $CodeCertificat != "" ; quatre à six lignes au plus : deux codes s'affichent dessous
    StrCpy $TexteFin "Autres PC : lancez ce même fichier, « Poste de consultation ».$\r$\nTéléphones, tablettes : ouvrez $3"
    ${If} $DejaServeur != 1
      StrCpy $TexteFin "D'abord sur CE PC : ouvrez Sentinelle et choisissez le mot de passe, il ne se choisit qu'ici.$\r$\n$TexteFin"
    ${EndIf}
  ${Else}
    StrCpy $TexteFin "Sur les autres PC, lancez ce même fichier, choisissez « Poste de consultation » et indiquez :$\r$\n$Serveur"
    ${If} $DejaServeur != 1
      StrCpy $TexteFin "$TexteFin$\r$\n$\r$\nOuvrez d'abord Sentinelle sur CE PC : le mot de passe se choisit uniquement ici."
    ${EndIf}
  ${EndIf}
  ${If} $Avertissements > 0
    StrCpy $TexteFin "$TexteFin$\r$\n$\r$\n$Avertissements point(s) à regarder : menu Démarrer > ${NOM} > Journaux d'installation."
  ${EndIf}
FunctionEnd

; -----------------------------------------------------------------------------
; Dernière page
; -----------------------------------------------------------------------------
; Un code en grand sous son explication, à la hauteur HAUT (unités de boîte de dialogue)
!macro MontrerCode HAUT TEXTE HAUTEUR_TEXTE CODE
  ${NSD_CreateLabel} 120u ${HAUT}u 195u ${HAUTEUR_TEXTE}u "${TEXTE}"
  Pop $0
  SetCtlColors $0 "" "${MUI_BGCOLOR}"
  IntOp $1 ${HAUT} + ${HAUTEUR_TEXTE}
  ${NSD_CreateLabel} 120u $1u 195u 15u "${CODE}"
  Pop $0
  SetCtlColors $0 "" "${MUI_BGCOLOR}"
  CreateFont $1 "Consolas" 14 700
  SendMessage $0 ${WM_SETFONT} $1 1
!macroend

Function MontrerFin
  ${If} $CodeCertificat != "" ; serveur en HTTPS : le code que les autres appareils demanderont
    !insertmacro PlacerControle $mui.FinishPage.Title 120 10 195 18
    ${If} $CodeAgent != ""
      !insertmacro PlacerControle $mui.FinishPage.Text 120 30 195 72
      !insertmacro MontrerCode 103 "Code du certificat, à saisir sur les autres appareils :" 9 "$CodeCertificat"
      !insertmacro MontrerCode 129 "Code de CE PC, à accepter dans « Mes PC » :" 9 "$CodeAgent"
      !insertmacro PlacerControle $mui.FinishPage.Run 120 156 195 10
      !insertmacro PlacerControle $mui.FinishPage.ShowReadme 120 170 195 10
    ${Else}
      !insertmacro PlacerControle $mui.FinishPage.Text 120 36 195 82
      !insertmacro MontrerCode 121 "Code du certificat, à saisir sur les autres appareils :" 9 "$CodeCertificat"
      !insertmacro PlacerControle $mui.FinishPage.Run 120 152 195 10
      !insertmacro PlacerControle $mui.FinishPage.ShowReadme 120 167 195 10
    ${EndIf}
  ${ElseIf} $CodeAgent != "" ; le code à comparer dans la console s'affiche en grand
    !insertmacro PlacerControle $mui.FinishPage.Text 120 40 195 78
    !insertmacro MontrerCode 120 "Pour suivre l'état de ce PC, ouvrez « Mes PC » dans la console et acceptez-le s'il y porte ce code :" 18 "$CodeAgent"
    !insertmacro PlacerControle $mui.FinishPage.Run 120 158 195 10
    !insertmacro PlacerControle $mui.FinishPage.ShowReadme 120 172 195 10
  ${ElseIf} $Role == "serveur"
    !insertmacro PlacerControle $mui.FinishPage.Text 120 45 195 88
    !insertmacro PlacerControle $mui.FinishPage.Run 120 139 195 10
    !insertmacro PlacerControle $mui.FinishPage.ShowReadme 120 156 195 10
  ${EndIf}
  ${If} $Role != "serveur"
  ${OrIf} $DejaServeur = 1
    ${NSD_Uncheck} $mui.FinishPage.ShowReadme
    ShowWindow $mui.FinishPage.ShowReadme ${SW_HIDE}
  ${EndIf}
FunctionEnd

; Par l'Explorateur : le navigateur s'ouvre avec les droits de l'utilisateur, pas ceux de l'installateur
Function OuvrirSentinelle
  StrCpy $R0 "$SMPROGRAMS\${NOM}"
  ${If} $Role == "serveur"
    StrCpy $R0 "$SMPROGRAMS\${NOM}\${NOM}"
  ${EndIf}
  ${If} ${FileExists} "$R0.lnk"
    Exec '"$WINDIR\explorer.exe" "$R0.lnk"'
  ${Else}
    Exec '"$WINDIR\explorer.exe" "$R0.url"'
  ${EndIf}
FunctionEnd

Function OuvrirTutoriel
  Exec '"$WINDIR\explorer.exe" "$INSTDIR\paquet\docs\Tutoriel-Associer-Freebox.pdf"'
FunctionEnd

; -----------------------------------------------------------------------------
; Désinstallation
; -----------------------------------------------------------------------------
Function un.onInit
  SetRegView 64
  SetShellVarContext all
  InitPluginsDir
  ReadRegStr $Role HKLM "${CLE_PRODUIT}" "Role"
  ${If} $Role == "serveur"
    ReadRegStr $0 HKLM "${CLE_PRODUIT}" "Donnees"
    ${If} $0 == ""
      StrCpy $0 "C:\SentinelleDonnees"
    ${EndIf}
    StrCpy $TexteFin "La console, son certificat HTTPS, ses tâches planifiées et ses raccourcis seront retirés : le réseau ne sera plus surveillé et les horaires de coupure ne seront plus appliqués.$\r$\n$\r$\nSont conservés : vos données ($0), IIS, PHP, AdGuard Home et les autres règles du pare-feu."
  ${Else}
    StrCpy $TexteFin "Le raccourci vers la console sera retiré de ce PC, et le certificat du serveur n'y sera plus reconnu. Le serveur n'est pas modifié."
  ${EndIf}
  ${If} ${FileExists} "${AGENT}\Agent-Sentinelle.ps1"
    StrCpy $TexteFin "$TexteFin$\r$\n$\r$\nL'agent sera retiré aussi : l'état de ce PC ne sera plus suivi."
  ${EndIf}
FunctionEnd

Function un.MontrerConfirmation
  ${If} $Role == "serveur"
    !insertmacro PlacerControle $mui.UnConfirmPage.Text 0 0 300 84
    !insertmacro PlacerControle $mui.UnConfirmPage.DirectoryText 0 98 60 8
    !insertmacro PlacerControle $mui.UnConfirmPage.Directory 65 96 234 12
  ${EndIf}
FunctionEnd

Section "Uninstall"
  Call un.RetirerAgent
  ${If} $Role == "serveur"
    StrCpy $R1 '"$INSTDIR\paquet\tools\Installer-XDR.ps1" -Oui -Desinstaller -DossierJournal "$TEMP"'
    Call un.ExecuterScript
    ${If} $0 != "0"
      MessageBox MB_YESNO|MB_ICONEXCLAMATION "La console n'a pas pu être retirée d'IIS (voir les détails dans cette fenêtre).$\r$\n$\r$\nRetirer quand même le programme de la liste des applications ?" /SD IDNO IDYES suite
      SetErrorLevel 1
      Abort "Désinstallation interrompue."
    ${EndIf}
  ${EndIf}
  suite:
  Call un.RetirerConfiance
  !insertmacro SupprimerRaccourcis
  RMDir /r "$INSTDIR\paquet"
  RMDir /r "$INSTDIR\journaux"
  Delete "$INSTDIR\sentinelle.ico"
  Delete "$INSTDIR\Desinstaller.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKLM "${CLE_DESINSTALLATION}"
  DeleteRegKey HKLM "${CLE_PRODUIT}"
SectionEnd
