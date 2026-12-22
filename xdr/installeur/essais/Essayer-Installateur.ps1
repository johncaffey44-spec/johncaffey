<#
    Essai complet de l'installateur sur un vrai Windows, lancé par .github/workflows/sentinelle-installateur.yml.

    Il installe, met à jour et retire un serveur entier (IIS, PHP, AdGuard Home, pare-feu) : il refuse donc de tourner
    ailleurs que sur les machines jetables de GitHub Actions.
#>
param(
    [Parameter(Mandatory = $true)][string]$Dossier,   # contient le .exe et le .zip construits
    [string]$Resultats = 'resultats'                  # photos des pages et journaux
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Essai réservé à GitHub Actions : il modifie Windows en profondeur.' }
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$setup = (Get-ChildItem (Join-Path $Dossier 'Sentinelle-XDR-Setup-*.exe'))[0].FullName
$zip = (Get-ChildItem (Join-Path $Dossier 'Sentinelle-XDR-*.zip'))[0].FullName
$version = $setup -replace '^.*-(\d+\.\d+\.\d+)\.exe$', '$1'
$programme = Join-Path $env:ProgramFiles 'Sentinelle XDR'
$desinstaller = Join-Path $programme 'Desinstaller.exe'
$menu = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'
$bureau = Join-Path $env:PUBLIC 'Desktop'
$cleProduit = 'HKLM:\Software\Sentinelle XDR'
$cleDesinstallation = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\SentinelleXDR'
$appcmd = Join-Path $env:windir 'System32\inetsrv\appcmd.exe'
$base = 'http://localhost/xdr/'
$dossierDonnees = 'C:\SentinelleDonnees'
New-Item -ItemType Directory -Path $Resultats -Force | Out-Null
$Resultats = (Resolve-Path $Resultats).Path
. (Join-Path $PSScriptRoot 'Assistant-Ecran.ps1')
$script:DossierPhotos = $Resultats
$script:Echecs = New-Object 'System.Collections.Generic.List[string]'

function Titre([string]$Texte) { Write-Host ''; Write-Host ('=== ' + $Texte + ' ===') }
function Verifier([string]$Quoi, $Vrai, $Constat = '') {
    if ($Vrai) { Write-Host ('  OK      ' + $Quoi); return }
    Write-Host ('::error::' + $Quoi + ' [' + ([string]$Constat -replace '\s+', ' ') + ']')
    $script:Echecs.Add($Quoi)
}
function Lancer([string]$Programme, [string]$Arguments) {
    $chrono = [System.Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath $Programme -ArgumentList $Arguments -Wait -PassThru
    Write-Host ('  > ' + (Split-Path -Leaf $Programme) + ' ' + $Arguments + ' : code ' + $p.ExitCode + ', ' + [int]$chrono.Elapsed.TotalSeconds + ' s')
    return $p.ExitCode
}
function Natif([string]$Programme, [string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    return ((& $Programme @Arguments 2>&1 | ForEach-Object { [string]$_ }) -join "`n")
}
function Demander([string]$Url, [hashtable]$Options = @{}) {
    try {
        $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 90 @Options
        return [pscustomobject]@{ Code = [int]$r.StatusCode; Texte = [string]$r.Content }
    } catch {
        $code = 0
        if ($null -ne $_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
        return [pscustomobject]@{ Code = $code; Texte = [string]$_.Exception.Message }
    }
}
function Donnees([string]$Action) {
    $r = Demander ($base + 'api.php?action=' + $Action)
    try { return ($r.Texte | ConvertFrom-Json).data } catch { return $null }
}
# Montre le dernier journal d'installation ; son texte reste dans $script:Journal
function Montrer-Journal {
    $script:Journal = ''
    $j = Get-ChildItem (Join-Path $programme 'journaux') -Filter '*.txt' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
    if ($null -eq $j) { Write-Host '  (aucun journal)'; return }
    Copy-Item $j.FullName $Resultats -Force
    $script:Journal = [System.IO.File]::ReadAllText($j.FullName)
    Write-Host ('::group::' + $j.Name); Write-Host $script:Journal; Write-Host '::endgroup::'
}
function Raccourci([string]$Fichier) {
    if (-not (Test-Path -LiteralPath $Fichier)) { return $null }
    return (New-Object -ComObject WScript.Shell).CreateShortcut($Fichier)
}

# Installe ou met à jour le serveur à l'écran, comme le ferait une personne, depuis la page du rôle.
# Rend $true si la dernière page annonce le succès.
function Installer-Ecran([string]$Photo) {
    [void](Push-Bouton '^Suivant')
    Verifier 'options' ($null -ne (Wait-Texte '^Options du serveur$')); Save-Photo ($Photo + '-1-options')
    [void](Push-Bouton '^Analyser')
    Verifier 'analyse' ($null -ne (Wait-Texte '^Ce qui va changer sur ce PC$')); Save-Photo ($Photo + '-2-analyse')
    Verifier 'liste des changements' ($null -ne (Wait-Texte '^Voici ce que l.installation va changer' 120)); Start-Sleep -Seconds 1; Save-Photo ($Photo + '-3-plan')
    $chrono = [System.Diagnostics.Stopwatch]::StartNew()
    [void](Push-Bouton '^Installer')
    Verifier 'progression du script affichée' ($null -ne (Wait-Texte '^\s*(\[\d|OK )' 120))
    Start-Sleep -Seconds 4; Save-Photo ($Photo + '-4-installation')
    $fin = Wait-Texte '^(Le serveur est en service|L.installation du serveur s.est arrêtée)' 900
    Save-Photo ($Photo + '-5-fin')
    $reussi = $null -ne $fin -and $fin.Texte -match 'en service'
    Verifier ('installation terminée en ' + [int]$chrono.Elapsed.TotalSeconds + ' s') $reussi $fin.Texte
    Montrer-Journal
    [void](Push-Bouton '^Ouvrir Sentinelle' 3); [void](Push-Bouton '^Lire le tutoriel' 3); [void](Push-Bouton '^(Fermer|OK)$')
    Verifier 'fermeture de l''assistant' ($script:Assistant.WaitForExit(30000) -and $script:Assistant.ExitCode -eq 0) $script:Assistant.ExitCode
    return $reussi
}
# Le désinstallateur continue depuis un dossier temporaire : son lancement rend la main avant la fin
function Retirer-EnSilence {
    [void](Lancer $desinstaller '/S')
    $limite = (Get-Date).AddSeconds(90)
    while ((Test-Path $programme) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
    Verifier 'désinstallation en silence' (-not (Test-Path $programme) -and -not (Test-Path 'C:\inetpub\wwwroot\xdr') -and -not (Test-Path $cleProduit))
}
function Conclure {
    Titre 'Bilan'
    if ($script:Echecs.Count -eq 0) { Write-Host '  Tous les contrôles sont réussis.'; exit 0 }
    Write-Host ('  ' + $script:Echecs.Count + ' contrôle(s) en échec :')
    $script:Echecs | ForEach-Object { Write-Host ('   - ' + $_) }
    exit 1
}

# Tout ce qui doit être vrai d'un serveur installé.
function Controler-Serveur([bool]$MotDePasseACreer) {
    $sante = Demander ($base + 'api.php?action=health')
    $d = $null
    try { $d = ($sante.Texte | ConvertFrom-Json).data } catch { }
    Verifier 'Sentinelle répond' ($sante.Code -eq 200 -and $null -ne $d) ([string]$sante.Code + ' ' + $sante.Texte)
    if ($null -eq $d) { return }
    Write-Host ('          version ' + $d.version + ', PHP ' + $d.php + ', pool ' + $d.pool + ', données ' + $d.data_dir)
    Verifier 'version installée' ($d.version -eq $version) $d.version
    Verifier 'données hors du site, écriture possible' ($d.writable -and $d.data_dir -eq $dossierDonnees) $d.data_dir
    Verifier 'dossier des données connu du désinstallateur' ((Get-ItemProperty $cleProduit -ErrorAction SilentlyContinue).Donnees -eq $dossierDonnees)
    Verifier 'pool d''applications à part' ($d.pool -eq 'SentinelleXDR') $d.pool
    Verifier 'aucune extension PHP manquante' (@($d.missing).Count -eq 0) (@($d.missing) -join ',')
    $s = Donnees 'session'
    if ($MotDePasseACreer) { Verifier 'mot de passe à créer' $s.needs_setup }
    else { Verifier 'mot de passe et données conservés' (-not $s.needs_setup) }
    foreach ($interne in @('config/installeur.php', 'app/bootstrap.php', 'tools/setup.php', 'certs/freebox-ca.pem', 'config/config.sample.php')) {
        $r = Demander ($base + $interne)
        Verifier ('invisible depuis un navigateur : ' + $interne) ($r.Code -eq 404) $r.Code
    }
    Verifier 'page d''accueil et script servis' ((Demander $base).Texte -match 'Sentinelle' -and (Demander ($base + 'assets/app.js')).Code -eq 200)

    $acl = Get-Acl -LiteralPath $dossierDonnees
    $comptes = @($acl.Access | ForEach-Object { [string]$_.IdentityReference }) | Sort-Object -Unique
    Verifier 'données réservées au pool, au système et aux administrateurs' ($acl.AreAccessRulesProtected -and $comptes.Count -eq 3 -and (@($comptes) -match 'SentinelleXDR').Count -eq 1) ($comptes -join ', ')
    $limite = (Get-Date).AddSeconds(100)
    do { Start-Sleep -Seconds 4; $tache = Get-ScheduledTaskInfo -TaskName 'Sentinelle XDR' } until ($tache.LastTaskResult -eq 0 -or (Get-Date) -gt $limite)
    Verifier 'analyse programmée chaque minute, dernier résultat 0' ($tache.LastTaskResult -eq 0) $tache.LastTaskResult
    $larges = @(Get-NetFirewallPortFilter | Where-Object { $_.Protocol -eq 'TCP' -and @($_.LocalPort) -contains '80' } | Get-NetFirewallRule |
        Where-Object { [string]$_.Direction -eq 'Inbound' -and [string]$_.Action -eq 'Allow' -and [string]$_.Enabled -eq 'True' -and @(($_ | Get-NetFirewallAddressFilter).RemoteAddress) -contains 'Any' })
    Verifier 'port 80 ouvert au seul réseau de la maison' ($larges.Count -eq 0) (@($larges | ForEach-Object { $_.DisplayName }) -join ', ')
    $config = Natif $appcmd @('list', 'config', '/section:system.webServer/fastCgi')
    Verifier 'une seule déclaration de PHP dans IIS' ([regex]::Matches($config, 'php-cgi\.exe').Count -eq 1) $config
    $console = Raccourci (Join-Path $menu 'Sentinelle XDR\Sentinelle XDR.lnk')
    Verifier 'raccourci du menu Démarrer' ($null -ne $console -and $console.Arguments -eq ('--app="' + $base + '"')) $console.Arguments
    Verifier 'le raccourci n''occupe pas le dossier du programme' ($null -ne $console -and $console.WorkingDirectory -notlike '*Sentinelle*') $console.WorkingDirectory
}

# =============================================================================
Titre 'Ce PC'
$os = Get-CimInstance Win32_OperatingSystem
Write-Host ('  ' + $os.Caption + ' ' + $os.Version + ', ' + $env:PROCESSOR_ARCHITECTURE + ', PowerShell ' + $PSVersionTable.PSVersion + ', ' + (Get-Culture).Name)
$iisAuDepart = $null -ne (Get-Service W3SVC -ErrorAction SilentlyContinue)
$cleVisualC = 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\X64'
Write-Host ('  IIS présent : ' + $iisAuDepart + ', C:\PHP présent : ' + (Test-Path 'C:\PHP') + ', Visual C++ : ' + (Get-ItemProperty $cleVisualC -ErrorAction SilentlyContinue).Version)
Write-Host ('  Port 80 : ' + (@(Get-NetTCPConnection -LocalPort 80 -State Listen -ErrorAction SilentlyContinue).Count) + ' programme(s) à l''écoute')
# comme sur un PC neuf : l'installateur doit télécharger Visual C++, vérifier sa signature et l'installer
Remove-Item $cleVisualC -ErrorAction SilentlyContinue

Titre 'Syntaxe des scripts (analyseur de Windows PowerShell)'
$racine = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
foreach ($f in @(Get-ChildItem (Join-Path $racine 'tools\*.ps1')) + @(Get-ChildItem (Join-Path $PSScriptRoot '*.ps1'))) {
    $jetons = $null; $erreurs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$jetons, [ref]$erreurs)
    Verifier $f.Name (@($erreurs).Count -eq 0) (@($erreurs | ForEach-Object { [string]$_.Extent.StartLineNumber + ' ' + $_.Message }) -join ' ; ')
}

Titre 'Version ZIP : simulation sur un PC neuf'
$dossierZip = Join-Path $env:RUNNER_TEMP 'zip (1)'
Expand-Archive -LiteralPath $zip -DestinationPath $dossierZip
$rapport = Join-Path $env:RUNNER_TEMP 'rapport'
$code = Lancer 'powershell.exe' ('-NoProfile -ExecutionPolicy Bypass -File "' + $dossierZip + '\xdr\tools\Installer-XDR.ps1" -Simulation -Oui -AdGuard -Rapport "' + $rapport + '"')
$plan = [System.IO.File]::ReadAllText((Join-Path $rapport 'plan.txt'))
Write-Host $plan
Verifier 'simulation réussie' ($code -eq 0) $code
$motifIis = 'activer IIS, le serveur web'
if ($iisAuDepart) { $motifIis = 'activer les fonctionnalités d.IIS qui manquent' }
Verifier 'le plan annonce IIS, PHP, Visual C++ et AdGuard Home' ($plan -match $motifIis -and $plan -match 'PHP 8\.5' -and $plan -match 'Visual C\+\+' -and $plan -match 'AdGuard Home')
Verifier 'rien n''a été modifié' (-not (Test-Path 'C:\PHP') -and -not (Test-Path 'C:\SentinelleDonnees') -and ($null -ne (Get-Service W3SVC -ErrorAction SilentlyContinue)) -eq $iisAuDepart)

# =============================================================================
Titre 'Poste de consultation, en silence'
Verifier 'sans adresse : refusé' ((Lancer $setup '/S /MODE=poste') -eq 2)
Verifier 'adresse de ce PC : refusée' ((Lancer $setup '/S /MODE=poste /SERVEUR=http://localhost/xdr/') -eq 2)
Verifier 'installation' ((Lancer $setup '/S /MODE=poste /SERVEUR=http://192.168.1.10/xdr/#/settings') -eq 0)
foreach ($fichier in @((Join-Path $menu 'Sentinelle XDR.lnk'), (Join-Path $bureau 'Sentinelle XDR.lnk'))) {
    $l = Raccourci $fichier
    Verifier ('raccourci ' + $fichier) ($null -ne $l -and $l.TargetPath -match 'msedge\.exe$' -and $l.Arguments -eq '--app="http://192.168.1.10/xdr/"') ($l.TargetPath + ' ' + $l.Arguments)
}
$fiche = Get-ItemProperty $cleDesinstallation
Verifier 'présent dans « Applications installées »' ($fiche.DisplayName -eq 'Sentinelle XDR (poste de consultation)' -and $fiche.DisplayVersion -eq $version) $fiche.DisplayName
Verifier 'ni IIS, ni PHP, ni données sur un poste' (-not (Test-Path 'C:\PHP') -and -not (Test-Path 'C:\SentinelleDonnees'))
[void](Lancer $desinstaller '/S')
Verifier 'désinstallation sans trace' (-not (Test-Path $programme) -and -not (Test-Path $cleProduit) -and -not (Test-Path $cleDesinstallation) -and @(Get-ChildItem $menu, $bureau -Filter 'Sentinelle*').Count -eq 0)

Titre 'Poste de consultation, à l''écran'
$ip = [string](@(Get-NetIPConfiguration | Where-Object { $null -ne $_.IPv4DefaultGateway })[0].IPv4Address[0].IPAddress)
$fauxServeur = 'http://' + $ip + ':8099/xdr/'
$ecoute = Start-Job {
    $h = New-Object System.Net.HttpListener
    $h.Prefixes.Add('http://+:8099/'); $h.Start()
    $reponse = [System.Text.Encoding]::UTF8.GetBytes('{"ok":true,"data":{"needs_setup":false,"setup_allowed":false,"authenticated":false,"version":"1.2.2"}}')
    while ($true) { $c = $h.GetContext(); $c.Response.ContentType = 'application/json'; $c.Response.OutputStream.Write($reponse, 0, $reponse.Length); $c.Response.Close() }
}
$limite = (Get-Date).AddSeconds(60)
while ((Demander $fauxServeur).Code -ne 200 -and (Get-Date) -lt $limite) { Start-Sleep -Seconds 1 }

Open-Assistant $setup
Verifier 'accueil' ($null -ne (Wait-Texte '^Installer Sentinelle XDR$')); Save-Photo '01-accueil'
[void](Push-Bouton '^Suivant')
Verifier 'choix du rôle' ($null -ne (Wait-Texte '^Rôle de ce PC$')); Save-Photo '02-role'
[void](Push-Bouton '^Poste de consultation'); [void](Push-Bouton '^Suivant')
Verifier 'adresse du serveur' ($null -ne (Wait-Texte '^Adresse du serveur$'))
Set-Champ '192.168.254.10'; [void](Push-Bouton '^Tester')
Verifier 'serveur absent : dit clairement' ($null -ne (Wait-Texte '^Aucune réponse de Sentinelle')); Save-Photo '03-adresse-absent'
[void](Push-Bouton '^Installer'); [void](Wait-Texte '^Aucun serveur Sentinelle ne répond'); Save-Photo '04-question'
[void](Push-Bouton '^(Non|No)$')
Set-Champ ($fauxServeur + '#/devices'); [void](Push-Bouton '^Tester')
Verifier 'serveur présent : trouvé, avec sa version' ($null -ne (Wait-Texte '^Trouvé : Sentinelle XDR 1\.2\.2')); Save-Photo '05-adresse-trouvee'
[void](Push-Bouton '^Installer')
Verifier 'poste installé' ($null -ne (Wait-Texte '^Ce PC est prêt$')); Save-Photo '06-poste-fin'
[void](Push-Bouton '^Ouvrir Sentinelle' 3); [void](Push-Bouton '^Fermer$')
Verifier 'fermeture de l''assistant' ($script:Assistant.WaitForExit(15000) -and $script:Assistant.ExitCode -eq 0) $script:Assistant.ExitCode
$l = Raccourci (Join-Path $bureau 'Sentinelle XDR.lnk')
Verifier 'raccourci vers ce serveur' ($null -ne $l -and $l.Arguments -eq ('--app="' + $fauxServeur + '"')) $l.Arguments

Open-Assistant $setup
[void](Wait-Texte '^Installer Sentinelle XDR$'); [void](Push-Bouton '^Suivant')
Verifier 'un serveur existe déjà : signalé' ($null -ne (Wait-Texte '^Un serveur Sentinelle \(version 1\.2\.2\) répond déjà')); Save-Photo '07-serveur-existant'
[void](Push-Bouton '^Serveur'); [void](Push-Bouton '^Suivant')
Verifier 'second serveur : question' ($null -ne (Wait-Texte '^Un serveur Sentinelle répond déjà')); Save-Photo '08-second-serveur'
[void](Push-Bouton '^(Non|No)$'); [void](Push-Bouton '^Annuler$'); Start-Sleep -Seconds 1; [void](Push-Bouton '^(Oui|Yes)$')
Verifier 'annulation propre' ($script:Assistant.WaitForExit(15000))
Stop-Job $ecoute; Remove-Job $ecoute -Force

Open-Desinstallateur $desinstaller
Verifier 'désinstallation du poste' ($null -ne (Wait-Texte '^Le raccourci vers la console sera retiré')); Save-Photo '09-poste-desinstallation'
[void](Push-Bouton '^Désinstaller'); [void](Wait-Texte '^Désinstallation terminée' 60); [void](Push-Bouton '^Fermer$'); [void]$script:Assistant.WaitForExit(15000)
Verifier 'aucune trace' (-not (Test-Path $programme) -and -not (Test-Path $cleProduit) -and @(Get-ChildItem $menu, $bureau -Filter 'Sentinelle*').Count -eq 0)

# =============================================================================
Titre 'Serveur : dossier C:\PHP occupé par autre chose'
New-Item -ItemType Directory 'C:\PHP' | Out-Null; Set-Content 'C:\PHP\autre.txt' 'fichier étranger'
Verifier 'refus' ((Lancer $setup '/S /MODE=serveur') -eq 1)
Montrer-Journal
Verifier 'la raison est dans le journal' ($script:Journal -match 'existe mais php\.exe')
Verifier 'fichier étranger intact, Windows non modifié' ((Test-Path 'C:\PHP\autre.txt') -and ($null -ne (Get-Service W3SVC -ErrorAction SilentlyContinue)) -eq $iisAuDepart)
Remove-Item 'C:\PHP' -Recurse -Force

Titre 'Serveur, à l''écran, sur un PC sans IIS ni PHP'
Open-Assistant $setup
[void](Wait-Texte '^Installer Sentinelle XDR$'); [void](Push-Bouton '^Suivant')
[void](Wait-Texte '^Rôle de ce PC$'); [void](Push-Bouton '^Serveur')
if (-not (Installer-Ecran '10-serveur')) { Conclure } # rien de ce qui suit n'aurait de sens
Controler-Serveur $true

Titre 'PHP installé'
Write-Host (Natif 'C:\PHP\php.exe' @('-v'))
Verifier 'PHP démarre sans avertissement' ((Natif 'C:\PHP\php.exe' @('-v')) -notmatch 'Warning|Deprecated')
$reglages = Natif 'C:\PHP\php.exe' @('-r', 'echo ini_get(''date.timezone''),''|'',ini_get(''expose_php''),''|'',ini_get(''session.save_path''),''|'',ini_get(''error_log''),''|'',ini_get(''display_errors'');')
Verifier 'php.ini réglé' ($reglages -match '^Europe/Paris\|(0)?\|C:\\PHP\\temp\|C:\\PHP\\logs\\php_errors\.log\|(0|Off)?$') $reglages
Verifier 'php.ini : fastcgi.impersonate = 1' ([System.IO.File]::ReadAllText('C:\PHP\php.ini') -match '(?m)^\s*fastcgi\.impersonate\s*=\s*1') # inconnu de php.exe
foreach ($chemin in @('C:\PHP', 'C:\PHP\php.ini', 'C:\PHP\ext')) {
    $droits = @((Get-Acl $chemin).Access | Where-Object { [string]$_.IdentityReference -notmatch '\\(SYSTEM|Administrators)$' })
    Verifier ($chemin + ' modifiable par les seuls administrateurs') ($droits.Count -ge 3 -and @($droits | Where-Object { [string]$_.FileSystemRights -ne 'ReadAndExecute, Synchronize' }).Count -eq 0) (Natif 'icacls.exe' @($chemin))
}

Titre 'Utilisation'
$script:SessionWeb = New-Object Microsoft.PowerShell.Commands.WebRequestSession
$r = Demander ($base + 'api.php?action=setup') @{ Method = 'Post'; ContentType = 'application/json'; Body = '{"password":"essai-automatique-42"}'; WebSession = $script:SessionWeb }
Verifier 'création du mot de passe' ($r.Code -eq 200) ([string]$r.Code + ' ' + $r.Texte)
foreach ($action in @('overview', 'devices', 'traffic', 'alerts', 'access', 'exposure', 'wifi', 'box', 'player', 'perf', 'tv', 'news', 'kids')) {
    $r = Demander ($base + 'api.php?action=' + $action) @{ WebSession = $script:SessionWeb }
    Verifier ('page ' + $action) ($r.Code -eq 200 -and $r.Texte -match '^\{"ok":true') ([string]$r.Code + ' ' + $r.Texte)
}
$adresse = (Get-ItemProperty $cleProduit).Serveur
Verifier ('depuis le réseau : ' + $adresse) ($adresse -match '^http://\d+\.\d+\.\d+\.\d+/xdr/$' -and (Demander ($adresse + 'api.php?action=session')).Texte -match '"setup_allowed":false') $adresse
Verifier 'contrôle interne refusé depuis le réseau' ((Demander ($adresse + 'api.php?action=health')).Code -eq 403)

Titre 'Mise à jour en silence, sans aucune option de rôle'
$iniAvant = (Get-FileHash 'C:\PHP\php.ini').Hash
Verifier 'mise à jour' ((Lancer $setup '/S') -eq 0)
Montrer-Journal
Controler-Serveur $false
Verifier 'php.ini inchangé' ((Get-FileHash 'C:\PHP\php.ini').Hash -eq $iniAvant -and @(Get-ChildItem 'C:\PHP\php.ini.avant-*').Count -eq 0)
Verifier 'le serveur ne devient pas un simple poste' ((Lancer $setup '/S /MODE=poste /SERVEUR=http://192.168.1.10/xdr/') -eq 2)

Titre 'AdGuard Home'
Verifier 'installation' ((Lancer $setup '/S /ADGUARD=1') -eq 0)
Montrer-Journal
Start-Sleep -Seconds 5
$service = Get-Service AdGuardHome -ErrorAction SilentlyContinue
Verifier 'service AdGuard Home démarré' ($null -ne $service -and $service.Status -eq 'Running')
Verifier 'page de réglage sur le port 3000' ((Demander 'http://127.0.0.1:3000/').Code -eq 200)

# =============================================================================
Titre 'Désinstallation du serveur, à l''écran'
Open-Desinstallateur $desinstaller
Verifier 'ce qui est retiré et conservé' ($null -ne (Wait-Texte 'Sont conservés')); Save-Photo '11-desinstallation'
[void](Push-Bouton '^Désinstaller'); [void](Wait-Texte '^Désinstallation terminée' 120); Save-Photo '12-desinstallation-fin'
[void](Push-Bouton '^Fermer$'); [void]$script:Assistant.WaitForExit(15000)
Verifier 'console retirée' ((Demander $base).Code -eq 404 -and -not (Test-Path 'C:\inetpub\wwwroot\xdr'))
Verifier 'tâche planifiée retirée' ($null -eq (Get-ScheduledTask -TaskName 'Sentinelle XDR' -ErrorAction SilentlyContinue))
Verifier 'pool retiré' ((Natif $appcmd @('list', 'apppool')) -notmatch 'SentinelleXDR')
Verifier 'programme et raccourcis retirés' (-not (Test-Path $programme) -and -not (Test-Path $cleDesinstallation) -and @(Get-ChildItem $menu, $bureau -Filter 'Sentinelle*').Count -eq 0)
Verifier 'données, IIS et PHP conservés' ((Test-Path 'C:\SentinelleDonnees\xdr.sqlite') -and (Get-Service W3SVC).Status -eq 'Running' -and (Test-Path 'C:\PHP\php-cgi.exe'))

Titre 'Réinstallation : les données sont retrouvées'
Verifier 'installation' ((Lancer $setup '/S /MODE=serveur /BUREAU=0') -eq 0)
Montrer-Journal
Controler-Serveur $false
Verifier 'pas de raccourci sur le Bureau' (-not (Test-Path (Join-Path $bureau 'Sentinelle XDR.lnk')))
Retirer-EnSilence

# =============================================================================
Titre 'Serveur déjà en service : PHP posé à la main, site ouvert en écriture, autres applications, ancienne Sentinelle installée par le ZIP'
Remove-Item 'C:\SentinelleDonnees' -Recurse -Force
# PHP décompressé à la main dans C:\PHP, comme dans la plupart des tutoriels : Windows donne ses propres droits au dossier
Stop-Service WAS -Force
Get-Process php-cgi -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2
Rename-Item 'C:\PHP' 'PHP-installe'
New-Item -ItemType Directory 'C:\PHP' | Out-Null
Copy-Item 'C:\PHP-installe\*' 'C:\PHP' -Recurse
[void](Natif 'icacls.exe' @('C:\inetpub\wwwroot', '/grant', '*S-1-5-32-568:(OI)(CI)M', '*S-1-5-17:(OI)(CI)M'))
Start-Service W3SVC
Write-Host (Natif 'icacls.exe' @('C:\PHP', '/T', '/C', '/Q') | ForEach-Object { ($_ -split "`n" | Select-Object -First 24) -join "`n" })

$page = @'
<?php
$chemin = $_GET['chemin'] ?? '';
if (isset($_GET['ecrire'])) { $ok = @file_put_contents($chemin, 'x') !== false; if ($ok) { unlink($chemin); } exit($ok ? 'possible' : 'refuse'); }
if (isset($_GET['modifier'])) { exit(@fopen($chemin, 'a') === false ? 'refuse' : 'possible'); }
if (isset($_GET['lire'])) { exit(@file_get_contents($chemin) === false ? 'refuse' : 'possible'); }
session_start();
$_SESSION['visites'] = ($_SESSION['visites'] ?? 0) + 1;
echo basename(__DIR__), ' ', $_SERVER['APP_POOL_ID'], ' ', $_SESSION['visites'];
'@
foreach ($appli in @('boussole', 'missions')) {
    New-Item -ItemType Directory ('C:\inetpub\wwwroot\' + $appli) | Out-Null
    Set-Content ('C:\inetpub\wwwroot\' + $appli + '\index.php') $page
}
[void](Natif $appcmd @('add', 'app', '/site.name:Default Web Site', '/path:/missions', '/physicalPath:C:\inetpub\wwwroot\missions'))
# Deux visites : la seconde retrouve la session, donc PHP a pu l'écrire
function Controler-Autres([string]$Quand) {
    foreach ($appli in @('boussole', 'missions')) {
        $visiteur = New-Object Microsoft.PowerShell.Commands.WebRequestSession
        [void](Demander ('http://localhost/' + $appli + '/index.php') @{ WebSession = $visiteur })
        $r = Demander ('http://localhost/' + $appli + '/index.php') @{ WebSession = $visiteur }
        Verifier ($appli + ' fonctionne ' + $Quand) ($r.Texte -eq ($appli + ' DefaultAppPool 2')) ([string]$r.Code + ' ' + $r.Texte)
    }
}
# Ce qu'une autre application web du PC obtient en essayant d'« ecrire », de « modifier » ou de « lire » un fichier
function Verifier-Depuis([string]$Action, [string]$Chemin, [string]$Attendu) {
    $r = Demander ('http://localhost/boussole/index.php?' + $Action + '=1&chemin=' + [System.Uri]::EscapeDataString($Chemin))
    Verifier ('autre application : ' + $Action + ' ' + $Chemin + ' ' + $Attendu) ($r.Texte -eq $Attendu) ([string]$r.Code + ' ' + $r.Texte)
}
Controler-Autres 'au départ'
# La 1.2.2 telle qu'elle a été livrée, tant que l'historique git la contient ; sinon la version actuelle, renommée
$ancienne = Join-Path $env:RUNNER_TEMP 'ancienne'
New-Item -ItemType Directory $ancienne | Out-Null
$historique = Natif 'git.exe' @('-C', $racine, 'log', '--format=%H', '--reverse', '-SXDR_VERSION = ''1.2.2''', '--', 'app/bootstrap.php')
if ($historique -match '^([0-9a-f]{40})') {
    Write-Host ('  1.2.2 d''origine, commit ' + $Matches[1])
    Write-Host (Natif 'git.exe' @('-C', (Split-Path -Parent $racine), 'archive', '--format=zip', '-o', ($ancienne + '\ancienne.zip'), $Matches[1], 'xdr'))
    Expand-Archive -LiteralPath ($ancienne + '\ancienne.zip') -DestinationPath $ancienne
} else {
    Write-Host '  1.2.2 absente de l''historique : version actuelle, renommée'
    Expand-Archive -LiteralPath $zip -DestinationPath $ancienne
    $f = $ancienne + '\xdr\app\bootstrap.php'
    [System.IO.File]::WriteAllText($f, ([System.IO.File]::ReadAllText($f) -replace "XDR_VERSION = '[0-9.]+'", "XDR_VERSION = '1.2.2'"))
}
$dossierDonnees = 'C:\Données d''essai\Sentinelle' # la version ZIP permet de choisir : la mise à jour doit retrouver ce dossier
Verifier 'installation de la 1.2.2' ((Lancer 'powershell.exe' ('-NoProfile -ExecutionPolicy Bypass -File "' + $ancienne + '\xdr\tools\Installer-XDR.ps1" -Oui -SansAdGuard -DossierDonnees "' + $dossierDonnees + '"')) -eq 0)
Set-Content 'C:\Données d''essai\temoin.txt' 'x'
$s = Donnees 'session'
Verifier 'la 1.2.2 est en service' ($s.version -eq '1.2.2' -and $s.needs_setup) $s.version
$motDePasse = @{ Method = 'Post'; ContentType = 'application/json'; Body = '{"password":"essai-automatique-43"}' }
Verifier 'mot de passe créé dans la 1.2.2' ((Demander ($base + 'api.php?action=setup') $motDePasse).Code -eq 200)
Verifier-Depuis 'ecrire' 'C:\PHP\essai.txt' 'possible'
Verifier-Depuis 'ecrire' 'C:\inetpub\wwwroot\xdr\essai.txt' 'possible'
Verifier-Depuis 'lire' 'C:\Données d''essai\temoin.txt' 'possible' # le chemin est bien compris
Verifier-Depuis 'lire' ($dossierDonnees + '\xdr.sqlite') 'refuse'
[void](Natif 'icacls.exe' @('C:\inetpub\wwwroot\xdr', '/grant', 'IIS AppPool\SentinelleXDR:(OI)(CI)M')) # droits élargis à la main lors d'un dépannage

Titre 'Mise à jour de cette ancienne version, à l''écran'
Open-Assistant $setup
[void](Wait-Texte '^Installer Sentinelle XDR$'); [void](Push-Bouton '^Suivant')
Verifier 'reconnue comme serveur' ($null -ne (Wait-Texte '^Ce PC est déjà le serveur Sentinelle')); Save-Photo '13-mise-a-jour-role'
[void](Installer-Ecran '14-mise-a-jour')
Controler-Serveur $false
$r = Demander ($base + 'api.php?action=login') $motDePasse
Verifier 'le mot de passe choisi dans la 1.2.2 est accepté' ($r.Code -eq 200) ([string]$r.Code + ' ' + $r.Texte)
Controler-Autres 'après la mise à jour'
Verifier-Depuis 'ecrire' 'C:\inetpub\wwwroot\xdr\essai.txt' 'refuse'
Verifier-Depuis 'modifier' 'C:\inetpub\wwwroot\xdr\api.php' 'refuse'
Verifier-Depuis 'lire' ($dossierDonnees + '\xdr.sqlite') 'refuse'
Verifier 'pas de nouvelle base dans C:\SentinelleDonnees' (-not (Test-Path 'C:\SentinelleDonnees'))
$droits = @((Get-Acl 'C:\inetpub\wwwroot\xdr').Access | Where-Object { [string]$_.IdentityReference -match 'SentinelleXDR' } | ForEach-Object { [string]$_.FileSystemRights })
Verifier 'Sentinelle lit ses propres fichiers sans pouvoir les modifier' (($droits -join ' ; ') -eq 'ReadAndExecute, Synchronize') ($droits -join ' ; ')
Verifier-Depuis 'ecrire' 'C:\inetpub\wwwroot\boussole\essai.txt' 'possible' # ses propres droits n'ont pas changé
Verifier 'C:\PHP ouvert aux autres applications : signalé, avec le chemin du guide' ($script:Journal -match 'C:\\PHP est modifiable par «[^\r\n]*\\paquet\\README\.md,' -and (Test-Path (Join-Path $programme 'paquet\README.md')))
Verifier-Depuis 'ecrire' 'C:\PHP\essai.txt' 'possible' # signalé, mais pas modifié : ce PHP est commun

Titre 'README.md : réserver le dossier de PHP aux administrateurs'
$guide = @([System.IO.File]::ReadAllLines((Join-Path $racine 'README.md')) | Where-Object { $_ -match '^icacls C:\\(PHP| /restore)' })
$proteger = @($guide | Where-Object { $_ -notmatch '/restore' })
$revenir = @($guide | Where-Object { $_ -match '/restore' })
Verifier 'commandes trouvées dans le guide' ($proteger.Count -eq 5 -and $revenir.Count -eq 1) $guide.Count
function Controler-PhpFerme([string]$Quand) {
    foreach ($chemin in @('C:\PHP\essai.txt', 'C:\PHP\ext\essai.txt')) { Verifier-Depuis 'ecrire' $chemin 'refuse' }
    Verifier-Depuis 'modifier' 'C:\PHP\php.ini' 'refuse'
    Verifier-Depuis 'ecrire' 'C:\PHP\temp\essai.txt' 'possible'
    Verifier-Depuis 'ecrire' 'C:\PHP\logs\essai.txt' 'possible'
    Controler-Autres $Quand
}
foreach ($c in $proteger) { Write-Host ('  PS> ' + $c); Invoke-Expression $c | Out-Host; Verifier 'commande réussie' ($LASTEXITCODE -eq 0) $LASTEXITCODE }
Controler-PhpFerme 'après les commandes du guide'
Verifier 'nouvelle mise à jour' ((Lancer $setup '/S') -eq 0)
Montrer-Journal
Verifier 'plus rien à signaler sur PHP' ($script:Journal -notmatch 'est modifiable par' -and $script:Journal -match 'ne peuvent pas modifier PHP')
foreach ($c in $revenir) { Write-Host ('  PS> ' + $c); Invoke-Expression $c | Out-Host }
Verifier-Depuis 'ecrire' 'C:\PHP\essai.txt' 'possible'
foreach ($c in $proteger) { Write-Host ('  cmd> ' + $c); cmd.exe /d /c $c | Out-Host }
Controler-PhpFerme 'après les mêmes commandes dans cmd'

Titre 'Sentinelle rangée dans un autre dossier : pas de seconde installation à côté'
function Deplacer-Console([string]$De, [string]$Vers) {
    Stop-Service WAS -Force
    Get-Process php-cgi -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
    Rename-Item ('C:\inetpub\wwwroot\' + $De) $Vers
    [void](Natif $appcmd @('set', 'vdir', 'Default Web Site/xdr/', ('/physicalPath:C:\inetpub\wwwroot\' + $Vers)))
    Start-Service W3SVC
}
Deplacer-Console 'xdr' 'console'
Verifier 'Sentinelle répond depuis cet autre dossier' ((Donnees 'session').version -eq $version)
Verifier 'installation refusée' ((Lancer $setup '/S /MODE=serveur') -eq 1)
Montrer-Journal
Verifier 'la raison et la commande à lancer sont données' ($script:Journal -match 'est déjà installée sur ce PC, dans C:\\inetpub\\wwwroot\\console ' -and $script:Journal -match 'INSTALLER\.cmd -DossierSite "C:\\inetpub\\wwwroot\\console"')
Verifier 'rien n''a été installé à côté' (-not (Test-Path 'C:\inetpub\wwwroot\xdr') -and (Donnees 'session').version -eq $version)
Deplacer-Console 'console' 'xdr'

Titre 'Retrait de Sentinelle, à côté des autres applications'
Retirer-EnSilence
Verifier 'données conservées' (Test-Path -LiteralPath ($dossierDonnees + '\xdr.sqlite'))
Controler-Autres 'après la désinstallation'

Conclure
