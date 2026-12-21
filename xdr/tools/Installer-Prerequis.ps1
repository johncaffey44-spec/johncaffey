<#
    Prérequis de Sentinelle XDR : IIS avec FastCGI, bibliothèques Visual C++ et PHP.

    Chargé par Installer-XDR.ps1 (ne se lance pas seul) : il en utilise l'affichage, Invoke-Natif, Invoke-Appcmd et
    les fonctions qui lisent et modifient php.ini. Reprend le déroulement du tutoriel « Serveur web IIS + PHP » :
      - IIS avec CGI/FastCGI et le filtrage des demandes ;
      - Visual C++ x64 de Microsoft, signature numérique vérifiée ;
      - PHP officiel x64 « non thread-safe » (celui que FastCGI demande), empreinte SHA-256 vérifiée ;
      - php.ini-production complété ; dossier de PHP modifiable par les seuls administrateurs ;
      - PHP relié à IIS (application FastCGI et gestionnaire *.php).

    Rien de ce qui existe n'est remplacé : ni un IIS déjà réglé, ni un PHP, ni un php.ini.
    Les téléchargements sont faits et vérifiés AVANT de modifier Windows.
#>

$script:BranchePhp = '8.5'
$script:SourcesPhp = @('https://downloads.php.net/~windows/releases/', 'https://windows.php.net/downloads/releases/')
$script:UrlVisualC = 'https://aka.ms/vs/17/release/vc_redist.x64.exe'
# PHP 8.5 pour Windows est compilé avec Visual C++ 14.44 : il refuse de démarrer avec des bibliothèques plus anciennes
$script:VisualCMin = New-Object System.Version(14, 44)
$script:NomGestionnairePhp = 'PHP-FastCGI-Sentinelle'

# Activé sur un PC sans IIS (DISM /All ajoute les fonctionnalités parentes)
$script:FonctionsIis = @('IIS-WebServer', 'IIS-DefaultDocument', 'IIS-StaticContent', 'IIS-HttpErrors', 'IIS-CGI',
    'IIS-RequestFiltering', 'IIS-HttpLogging', 'IIS-HttpCompressionStatic', 'IIS-ManagementConsole')
# Sur un IIS existant, seulement ce dont Sentinelle ne peut pas se passer (fichier du module, fonctionnalité Windows)
$script:ModulesIis = @(
    @('iisfcgi.dll', 'IIS-CGI'),
    @('modrqflt.dll', 'IIS-RequestFiltering'),
    @('static.dll', 'IIS-StaticContent'),
    @('defdoc.dll', 'IIS-DefaultDocument')
)

function Test-IisPresent {
    $service = Get-Service -Name 'W3SVC' -ErrorAction SilentlyContinue
    return ($null -ne $service -and (Test-Path -LiteralPath $script:Appcmd))
}

# Version des bibliothèques Visual C++ 2015-2022 x64 installées (0.0 si absentes)
function Get-VersionVisualC {
    $cle = 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\X64'
    if (Test-Path -LiteralPath $cle) {
        $v = Get-ItemProperty -LiteralPath $cle
        if ([int]$v.Installed -eq 1) { return (New-Object System.Version([int]$v.Major, [int]$v.Minor)) }
    }
    return (New-Object System.Version(0, 0))
}

# php-cgi.exe déclaré dans IIS (réglage FastCGI du serveur), '' si aucun
function Get-PhpCgiIis {
    if (-not (Test-Path -LiteralPath $script:Appcmd)) { return '' }
    $r = Invoke-Appcmd 'list config /section:system.webServer/fastCgi'
    if ($r.Texte -match '(?i)fullPath="([^"]*php-cgi\.exe)"') { return (Get-CheminComplet $Matches[1]) }
    return ''
}

# Dossier de PHP : celui qui est demandé, sinon celui qu'IIS utilise déjà, sinon C:\PHP
function Get-DossierPhp([string]$PhpCgiIis) {
    if ($DossierPHP -ne '') { return (Get-CheminComplet $DossierPHP) }
    if ($PhpCgiIis -ne '') { return (Split-Path -Parent $PhpCgiIis) }
    return 'C:\PHP'
}

# Ce qui manque sur ce PC (lecture seule).
function Get-Prerequis {
    $etat = [pscustomobject]@{ IisAbsent = $false; Fonctions = @(); DossierPhp = ''; Php = $false; VisualC = $false; Liaison = $false; Plan = @() }

    if (Test-IisPresent) {
        foreach ($module in $script:ModulesIis) {
            if (-not (Test-Path -LiteralPath (Join-Path $env:windir ('System32\inetsrv\' + $module[0])))) { $etat.Fonctions += $module[1] }
        }
    } else {
        $etat.IisAbsent = $true
        $etat.Fonctions = $script:FonctionsIis
    }

    $cgiIis = ''
    if (-not $etat.IisAbsent) { $cgiIis = Get-PhpCgiIis }
    $etat.DossierPhp = Get-DossierPhp $cgiIis
    $cgi = Join-Path $etat.DossierPhp 'php-cgi.exe'
    if (-not (Test-Path -LiteralPath $cgi) -or -not (Test-Path -LiteralPath (Join-Path $etat.DossierPhp 'php.exe'))) {
        if (Test-RacineDisque $etat.DossierPhp) { Stop-Installation ('Choisissez un sous-dossier pour PHP, pas la racine d''un disque : ' + $etat.DossierPhp) }
        if (Test-Path -LiteralPath $etat.DossierPhp) {
            $autres = @(Get-ChildItem -LiteralPath $etat.DossierPhp -Force | Where-Object { @('logs', 'temp') -notcontains $_.Name })
            if ($autres.Count -gt 0) { Stop-Installation ('Le dossier ' + $etat.DossierPhp + ' existe mais php.exe ou php-cgi.exe y manque : PHP incomplet, ou dossier utilisé par autre chose. Videz-le, ou précisez -DossierPHP.') }
        }
        $etat.Php = $true
    }

    # Sans vcruntime140.dll, lancer PHP ouvrirait une fenêtre d'erreur de Windows : on regarde le fichier d'abord
    if ($etat.Php) { $etat.VisualC = ((Get-VersionVisualC) -lt $script:VisualCMin) }
    elseif (-not (Test-Path -LiteralPath (Join-Path $env:windir 'System32\vcruntime140.dll'))) { $etat.VisualC = $true }
    else { $etat.VisualC = ((Invoke-Natif $cgi @('-n', '-v')).Texte -notmatch 'PHP \d') }

    if ($etat.IisAbsent -or $cgiIis -eq '') { $etat.Liaison = $true }
    else {
        # configuration effective du site : le gestionnaire *.php a pu être déclaré au niveau du serveur ou du site
        $r = Invoke-Appcmd ('list config ' + (Q ($NomSite + '/')) + ' /section:system.webServer/handlers')
        if ($r.Code -ne 0) { $r = Invoke-Appcmd 'list config /section:system.webServer/handlers' }
        $etat.Liaison = ($r.Texte -notmatch 'path="\*\.php"')
    }

    if ($etat.IisAbsent) { $etat.Plan += 'activer IIS, le serveur web de Windows, avec FastCGI et le filtrage des demandes (1 à 5 minutes)' }
    elseif ($etat.Fonctions.Count -gt 0) { $etat.Plan += ('activer les fonctionnalités d''IIS qui manquent : ' + ($etat.Fonctions -join ', ')) }
    if ($etat.VisualC) { $etat.Plan += 'installer ou mettre à jour les bibliothèques Visual C++ 2015-2022 x64 de Microsoft, dont PHP a besoin' }
    if ($etat.Php) { $etat.Plan += ('télécharger PHP ' + $script:BranchePhp + ' sur le site officiel (php.net) et l''installer dans ' + $etat.DossierPhp) }
    if ($etat.Liaison) { $etat.Plan += 'relier PHP à IIS (FastCGI, fichiers .php)' }
    return $etat
}

# Télécharge un fichier en HTTPS ; rend $true si le fichier est arrivé en entier.
function Get-Fichier([string]$Url, [string]$Destination) {
    $script:ErreurReseau = ''
    if (Test-Path -LiteralPath $script:Curl) {
        $r = Invoke-Natif $script:Curl @('-f', '-s', '-S', '-L', '--proto', '=https', '--proto-redir', '=https', '--retry', '3', '--connect-timeout', '20', '-m', '900', '-o', $Destination, $Url)
        if ($r.Code -eq 0 -and (Test-Path -LiteralPath $Destination) -and (Get-Item -LiteralPath $Destination).Length -gt 0) { return $true }
        $script:ErreurReseau = Get-Debut $r.Texte
    }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -TimeoutSec 900 -ErrorAction Stop | Out-Null
        if ((Get-Item -LiteralPath $Destination).Length -gt 0) { return $true }
    } catch { $script:ErreurReseau = [string]$_.Exception.Message }
    return $false
}

function Test-Empreinte([string]$Fichier, [string]$Sha256) {
    return ((Get-FileHash -LiteralPath $Fichier -Algorithm SHA256).Hash -ieq $Sha256)
}

# Visual C++ : lien permanent de Microsoft ; la signature numérique doit être celle de Microsoft.
function Get-VisualC([string]$Travail) {
    $exe = Join-Path $Travail 'vc_redist.x64.exe'
    Write-Info 'Téléchargement de Visual C++ 2015-2022 x64 (Microsoft)...'
    if (-not (Get-Fichier $script:UrlVisualC $exe)) { Stop-Installation ('Téléchargement de Visual C++ impossible (' + $script:ErreurReseau + '). Ce PC a-t-il accès à Internet ? Rien n''a été modifié.') }
    $signature = Get-AuthenticodeSignature -LiteralPath $exe
    if ([string]$signature.Status -ne 'Valid' -or [string]$signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
        Stop-Installation ('La signature de Visual C++ n''est pas valide (' + $signature.Status + ') : fichier refusé. Rien n''a été modifié.')
    }
    Write-Ok 'Visual C++ téléchargé, signature de Microsoft vérifiée'
    return $exe
}

# PHP : le catalogue officiel donne le nom exact de la dernière version et son empreinte.
function Get-ArchivePhp([string]$Travail) {
    $fichierCatalogue = Join-Path $Travail 'releases.json'
    $fiche = $null
    $source = ''
    foreach ($adresse in $script:SourcesPhp) {
        if (-not (Get-Fichier ($adresse + 'releases.json') $fichierCatalogue)) { continue }
        try {
            $catalogue = [System.IO.File]::ReadAllText($fichierCatalogue) | ConvertFrom-Json
            $variante = $catalogue.($script:BranchePhp).PSObject.Properties | Where-Object { $_.Name -match '^nts-.*-x64$' } | Select-Object -First 1
            if ($null -ne $variante) { $fiche = $variante.Value.zip; $source = $adresse; break }
        } catch { $script:ErreurReseau = [string]$_.Exception.Message }
    }
    if ($null -eq $fiche) { Stop-Installation ('Catalogue officiel de PHP illisible (' + $script:ErreurReseau + '). Ce PC a-t-il accès à Internet ? Rien n''a été modifié.') }
    $nomZip = [string]$fiche.path
    $empreinte = [string]$fiche.sha256
    if ($nomZip -notmatch '^php-\d+\.\d+\.\d+-nts-Win32-vs\d+-x64\.zip$' -or $empreinte -notmatch '^[0-9a-fA-F]{64}$') {
        Stop-Installation ('Catalogue officiel de PHP inattendu (' + $nomZip + ') : installation refusée. Rien n''a été modifié.')
    }
    $zip = Join-Path $Travail $nomZip
    Write-Info ('Téléchargement de ' + $nomZip + ' (environ 35 Mo)...')
    if (-not (Get-Fichier ($source + $nomZip) $zip)) { Stop-Installation ('Téléchargement de PHP impossible (' + $script:ErreurReseau + '). Rien n''a été modifié.') }
    if (-not (Test-Empreinte $zip $empreinte)) { Stop-Installation ('L''empreinte SHA-256 de ' + $nomZip + ' ne correspond pas au catalogue officiel : fichier refusé. Rien n''a été modifié.') }
    Write-Ok ($nomZip + ' téléchargé, empreinte SHA-256 vérifiée')
    return $zip
}

function Install-VisualC([string]$Exe) {
    $processus = Start-Process -FilePath $Exe -ArgumentList @('/install', '/quiet', '/norestart') -Wait -PassThru
    # 1638 : une version plus récente est déjà là ; 3010 et 1641 : installé, redémarrage conseillé
    if (@(0, 1638, 3010, 1641) -notcontains [int]$processus.ExitCode) { Stop-Installation ('L''installation de Visual C++ a échoué (code ' + $processus.ExitCode + ').') }
    Write-Ok 'Bibliothèques Visual C++ installées'
}

function Enable-Iis([string[]]$Fonctions) {
    Write-Info 'Activation d''IIS par Windows : patientez, cela peut prendre quelques minutes...'
    $arguments = @('/Online', '/Enable-Feature', '/All', '/NoRestart', '/Quiet')
    foreach ($fonction in $Fonctions) { $arguments += ('/FeatureName:' + $fonction) }
    $r = Invoke-Natif (Join-Path $env:windir 'System32\dism.exe') $arguments
    if (@(0, 3010) -notcontains $r.Code) {
        Stop-Installation ('Windows n''a pas pu activer IIS (DISM, code 0x' + ('{0:X8}' -f $r.Code) + ') : ' + (Get-Debut $r.Texte) + ' Détails : C:\Windows\Logs\DISM\dism.log')
    }
    if (-not (Test-IisPresent)) {
        if ($r.Code -eq 3010) { Stop-Installation 'IIS est activé, mais Windows doit redémarrer pour finir. Redémarrez ce PC, puis relancez l''installation : elle reprendra ici.' }
        Stop-Installation 'IIS a été activé, mais son service (W3SVC) est introuvable. Redémarrez ce PC, puis relancez l''installation.'
    }
    if ((Get-Service -Name 'W3SVC').Status -ne 'Running') { Start-Service -Name 'W3SVC' }
    Write-Ok 'IIS activé (avec FastCGI)'
}

function Install-Php([string]$Zip, [string]$Dossier) {
    if (-not (Test-Path -LiteralPath $Dossier)) { New-Item -ItemType Directory -Path $Dossier -Force | Out-Null }
    # Un dossier créé à la racine de C: est modifiable par tous les comptes : on réserve l'écriture aux administrateurs.
    # Windows 11 y copie ces droits au lieu de les faire hériter : il faut donc aussi les retirer (Utilisateurs authentifiés, Tout le monde).
    $r = Invoke-Natif $script:Icacls @($Dossier, '/inheritance:r', '/grant:r', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-18:(OI)(CI)F', '*S-1-5-32-545:(OI)(CI)RX', '*S-1-5-32-568:(OI)(CI)RX', '*S-1-5-17:(OI)(CI)RX', '/C', '/Q')
    if ($r.Code -eq 0) { $r = Invoke-Natif $script:Icacls @($Dossier, '/remove:g', '*S-1-5-11', '*S-1-1-0', '/C', '/Q') }
    if ($r.Code -ne 0) { Stop-Installation ('Droits du dossier ' + $Dossier + ' : ' + $r.Texte) }
    Add-Type -AssemblyName 'System.IO.Compression.FileSystem'
    [System.IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Dossier)
    foreach ($sousDossier in @('logs', 'temp')) {
        $chemin = Join-Path $Dossier $sousDossier
        if (-not (Test-Path -LiteralPath $chemin)) { New-Item -ItemType Directory -Path $chemin -Force | Out-Null }
        $r = Invoke-Natif $script:Icacls @($chemin, '/grant', '*S-1-5-32-568:(OI)(CI)M', '*S-1-5-17:(OI)(CI)M', '/C', '/Q')
        if ($r.Code -ne 0) { Write-Attention ('Droits de ' + $chemin + ' : ' + $r.Texte) }
    }

    $ini = Join-Path $Dossier 'php.ini'
    if (-not (Test-Path -LiteralPath $ini)) {
        $latin1 = [System.Text.Encoding]::GetEncoding(28591)
        $texte = $latin1.GetString([System.IO.File]::ReadAllBytes((Join-Path $Dossier 'php.ini-production')))
        $temp = '"' + (Join-Path $Dossier 'temp') + '"'
        $reglages = @(
            @('extension_dir', ('"' + (Join-Path $Dossier 'ext') + '"')),
            @('date.timezone', 'Europe/Paris'),
            @('expose_php', 'Off'),
            @('cgi.force_redirect', '0'),
            @('fastcgi.impersonate', '1'),
            @('fastcgi.logging', '0'),
            @('upload_max_filesize', '64M'),
            @('post_max_size', '72M'),
            @('memory_limit', '256M'),
            @('max_execution_time', '120'),
            @('error_log', ('"' + (Join-Path $Dossier 'logs\php_errors.log') + '"')),
            @('sys_temp_dir', $temp),
            @('upload_tmp_dir', $temp),
            @('session.save_path', $temp)
        )
        foreach ($reglage in $reglages) { $texte = Set-DirectiveIni $texte $reglage[0] $reglage[1] }
        foreach ($extension in @('curl', 'fileinfo', 'mbstring', 'openssl', 'pdo_sqlite')) { $texte = Enable-ExtensionIni $texte $extension }
        [System.IO.File]::WriteAllBytes($ini, $latin1.GetBytes($texte))
    }
    $r = Invoke-Natif (Join-Path $Dossier 'php-cgi.exe') @('-v')
    if ($r.Texte -notmatch 'PHP (\d+\.\d+\.\d+)') { Stop-Installation ('PHP est installé dans ' + $Dossier + ' mais ne démarre pas : ' + (Get-Debut $r.Texte)) }
    Write-Ok ('PHP ' + $Matches[1] + ' installé dans ' + $Dossier)
}

# Déclare PHP dans IIS (formes d'appcmd du manuel de PHP). Les guillemets permettent un chemin avec des espaces.
function Connect-PhpIis([string]$Dossier) {
    $cgi = Join-Path $Dossier 'php-cgi.exe'
    if ((Get-PhpCgiIis) -eq '') {
        $commandes = @(
            ('/+' + (Q ('[fullPath=''' + $cgi + ''',instanceMaxRequests=''10000'',monitorChangesTo=''' + (Join-Path $Dossier 'php.ini') + ''']'))),
            ('/+' + (Q ('[fullPath=''' + $cgi + '''].environmentVariables.[name=''PHP_FCGI_MAX_REQUESTS'',value=''10000'']'))),
            ('/+' + (Q ('[fullPath=''' + $cgi + '''].environmentVariables.[name=''PHPRC'',value=''' + $Dossier + ''']')))
        )
        foreach ($commande in $commandes) {
            $r = Invoke-Appcmd ('set config /section:system.webServer/fastCgi ' + $commande + ' /commit:apphost')
            if ($r.Code -ne 0) { Stop-Installation ('Déclaration de PHP dans IIS impossible (FastCGI) : ' + $r.Texte) }
        }
    }
    $r = Invoke-Appcmd ('list config ' + (Q ($NomSite + '/')) + ' /section:system.webServer/handlers')
    if ($r.Texte -notmatch 'path="\*\.php"') {
        # nom propre à Sentinelle : une application qui déclare déjà « PHP_via_FastCGI » dans son web.config n'est pas gênée
        $r = Invoke-Appcmd ('set config /section:system.webServer/handlers /+' + (Q ('[name=''' + $script:NomGestionnairePhp + ''',path=''*.php'',verb=''*'',modules=''FastCgiModule'',scriptProcessor=''' + $cgi + ''',resourceType=''Either'']')) + ' /commit:apphost')
        if ($r.Code -ne 0) { Stop-Installation ('Déclaration des fichiers .php dans IIS impossible : ' + $r.Texte) }
    }
    Write-Ok 'PHP relié à IIS (FastCGI, fichiers .php)'
}

# Installe ce que Get-Prerequis a trouvé manquant.
function Install-Prerequis($Etat, [string]$Marque) {
    $exeVisualC = ''
    $zipPhp = ''
    # Program Files n'est modifiable que par les administrateurs : personne ne peut remplacer un fichier entre sa vérification et son usage
    $travail = Join-Path $env:ProgramFiles ('SentinelleXDR-telechargements-' + $Marque)
    New-Item -ItemType Directory -Path $travail -Force | Out-Null
    try {
        if ($Etat.VisualC) { $exeVisualC = Get-VisualC $travail }
        if ($Etat.Php) { $zipPhp = Get-ArchivePhp $travail }
        if ($Etat.VisualC) { Install-VisualC $exeVisualC }
        if ($Etat.Fonctions.Count -gt 0) { Enable-Iis $Etat.Fonctions }
        if ($Etat.Php) { Install-Php $zipPhp $Etat.DossierPhp }
        if ($Etat.Liaison) { Connect-PhpIis $Etat.DossierPhp }
    } finally {
        Remove-Item -LiteralPath $travail -Recurse -Force -ErrorAction SilentlyContinue
    }
}
