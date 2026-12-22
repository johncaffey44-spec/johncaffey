<#
    Essai du HTTPS de la console, lancé par .github/workflows/sentinelle-installateur.yml sur des machines jetables :
    un PC apprend à reconnaître le serveur (code absent, faux, juste ; certificats piégés), puis le vrai serveur fabrique son
    certificat, passe au suivant, le refait quand il change d'adresse et le retire, sans toucher aux autres sites.
#>
param(
    [Parameter(Mandatory = $true)][string]$Dossier,   # contient le .exe et le .zip construits
    [string]$Resultats = 'resultats'                  # photos des pages et journaux
)
. (Join-Path $PSScriptRoot 'Outils-Essais.ps1')
. (Join-Path $PSScriptRoot 'Assistant-Ecran.ps1')
$script:DossierPhotos = $Resultats
$racine = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$confiance = Join-Path $racine 'tools\Confiance-Https.ps1'
. (Join-Path $racine 'tools\Installer-Https.ps1') # le faux serveur a des certificats fabriqués comme les vrais
# les fonctions de l'installateur dont ce fichier a besoin
$arbre = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $racine 'tools\Installer-XDR.ps1'), [ref]$null, [ref]$null)
foreach ($fonction in $arbre.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and @('Invoke-Natif', 'Invoke-Appcmd', 'Q', 'Invoke-Http', 'Get-DerniereLigne', 'Get-Debut') -contains $_.Name }) {
    . ([scriptblock]::Create($fonction.Extent.Text))
}
$script:Curl = Join-Path $env:windir 'System32\curl.exe'

$ip = (Lire-Reseau).Adresse
$raccourci = Join-Path $menu 'Sentinelle XDR.lnk'
$edge = @(@(${env:ProgramFiles(x86)}, $env:ProgramFiles) | ForEach-Object { Join-Path $_ 'Microsoft\Edge\Application\msedge.exe' } | Where-Object { Test-Path $_ })[0]

# Lance Confiance-Https.ps1 ; rend son code de sortie, ce qu'il a dit reste dans $script:Dit
function Faire-Confiance([string]$Serveur, [string]$Code, [string]$Options = '') {
    $rapport = Join-Path $env:TEMP 'rapport-confiance'
    $sortie = Lancer 'powershell.exe' ('-NoProfile -ExecutionPolicy Bypass -File "' + $confiance + '" -Serveur ' + $Serveur + ' -Code ' + $Code + ' ' + $Options + ' -Rapport "' + $rapport + '"')
    $script:Dit = ([System.IO.File]::ReadAllText((Join-Path $rapport 'progression.txt')) -replace '\s+', ' ').Trim()
    Write-Host ('          ' + $script:Dit)
    return $sortie
}
function Donner-Code([byte[]]$Certificat) { return (Get-CodeHttps ([pscustomobject]@{ RawData = $Certificat })) }
function Relier-Certificat([int]$Port, [string]$Empreinte) {
    $verbe = 'add'
    if (@(Get-LiaisonsCertificat | Where-Object { $_.Port -eq $Port }).Count -gt 0) { $verbe = 'update' }
    Write-Host ('  netsh : ' + (Natif 'netsh.exe' @('http', $verbe, 'sslcert', ('ipport=0.0.0.0:' + $Port), ('certhash=' + $Empreinte), ('appid=' + $script:HttpsAppid), 'certstorename=MY')).Trim())
}
function Lire-Autorite { return [string](Get-ItemProperty $cleProduit -ErrorAction SilentlyContinue).Autorite }
function Lire-Serveur { return [string](Get-ItemProperty $cleProduit -ErrorAction SilentlyContinue).Serveur }

# Autorité d'essai, correcte sauf le défaut demandé ; rend son certificat
function Fabriquer-Autorite([hashtable]$Defaut) {
    $o = @{ Nom = 'Sentinelle XDR - essai'; Noms = @('pc-essai.local', 'pc-essai', 'localhost'); Adresses = @($ip + '/255.255.255.255'); Critique = $true
        Niveaux = 0; Usages = @('1.3.6.1.5.5.7.3.1'); Cle = 'KeyCertSign'; Debut = -1; Fin = 800 }
    foreach ($nom in $Defaut.Keys) { $o[$nom] = $Defaut[$nom] }
    $x509 = 'System.Security.Cryptography.X509Certificates.'
    $permis = [byte[]]@()
    foreach ($nom in $o.Noms) { $permis += ConvertTo-Der 0x30 (ConvertTo-Der 0x82 ([System.Text.Encoding]::ASCII.GetBytes($nom))) }
    foreach ($adresse in $o.Adresses) { $permis += ConvertTo-Der 0x30 (ConvertTo-Der 0x87 ([byte[]]@($adresse -split '/' | ForEach-Object { [System.Net.IPAddress]::Parse($_).GetAddressBytes() }))) }
    $cle = New-Object System.Security.Cryptography.RSACng 2048
    $demande = New-Object ($x509 + 'CertificateRequest')(('CN=' + $o.Nom), $cle, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $demande.CertificateExtensions.Add((New-Object ($x509 + 'X509BasicConstraintsExtension')($true, ($o.Niveaux -ge 0), [Math]::Max(0, $o.Niveaux), $true)))
    $demande.CertificateExtensions.Add((New-Object ($x509 + 'X509KeyUsageExtension')([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]$o.Cle, $true)))
    if ($o.Usages.Count -gt 0) {
        $usages = New-Object System.Security.Cryptography.OidCollection
        foreach ($usage in $o.Usages) { [void]$usages.Add((New-Object System.Security.Cryptography.Oid $usage)) }
        $demande.CertificateExtensions.Add((New-Object ($x509 + 'X509EnhancedKeyUsageExtension')($usages, $false)))
    }
    if ($permis.Length -gt 0) { $demande.CertificateExtensions.Add((New-ExtensionHttps '2.5.29.30' (ConvertTo-Der 0x30 (ConvertTo-Der 0xA0 $permis)) $o.Critique)) }
    $certificat = $demande.CreateSelfSigned([DateTimeOffset]::UtcNow.AddDays($o.Debut), [DateTimeOffset]::UtcNow.AddDays($o.Fin))
    $cle.Dispose()
    return , [byte[]]$certificat.RawData
}

# =============================================================================
Titre 'Ce PC'
$os = Get-CimInstance Win32_OperatingSystem
Write-Host ('  ' + $os.Caption + ' ' + $os.Version + ', ' + $env:PROCESSOR_ARCHITECTURE + ', PowerShell ' + $PSVersionTable.PSVersion)
Controler-SansHttps 'au départ'

Titre 'Faux serveur en HTTPS, inconnu de ce PC'
$clairFaux = 'http://' + $ip + ':8099/xdr/'
$fauxHttps = 'https://' + $ip + ':8499/xdr/'
$autorite = New-CertificatsHttps @('pc-essai.local', 'pc-essai', 'localhost') @($ip)
Relier-Certificat 8499 @(Get-FeuillesHttps)[0].Thumbprint
Ouvrir-FauxServeur 8099 8499
Regler-FauxServeur $version 202 '{"ok":true,"data":{"state":"pending"}}'
Regler-FauxHttps $fauxHttps $autorite.RawData
$code = Get-CodeHttps $autorite
$codeFaux = $code.Substring(0, 18) + [string]([Convert]::ToInt32($code.Substring(18), 16) -bxor 1).ToString('X')
Write-Host ('  code du certificat : ' + $code + ', code faux : ' + $codeFaux)
Verifier 'Windows refuse son certificat' ((Demander $fauxHttps).Code -eq 0)
Verifier 'il répond bien en HTTPS' ((Natif 'curl.exe' @('-sk', ($fauxHttps + 'api.php?action=session'))) -match '"needs_setup"')

Titre 'Poste, en silence : code mal écrit, faux, absent, juste'
$poste = '/S /BUREAU=0 /MODE=poste /SERVEUR=' + $clairFaux
Verifier 'code mal écrit : refusé' ((Lancer $setup ($poste + ' /CODE=1234')) -eq 2)
Verifier 'code faux : refusé' ((Lancer $setup ($poste + ' /AGENT=1 /CODE=' + $codeFaux)) -eq 5)
Verifier 'ce PC n''a pas été modifié' (-not (Test-Path $programme) -and -not (Test-Path $cleProduit) -and -not (Test-Path $raccourci) -and @(Lister-Autorites).Count -eq 0)
Verifier 'sans code : installé' ((Lancer $setup $poste) -eq 0)
Verifier 'sans code : certificat pas accepté, adresse en clair' (@(Lister-Autorites).Count -eq 0 -and (Lire-Autorite) -eq '' -and (Raccourci $raccourci).Arguments -eq ('--app="' + $clairFaux + '"')) (Raccourci $raccourci).Arguments
Regler-FauxHttps 'https://github.com/xdr/' $autorite.RawData # un intrus annoncerait un site à lui, avec un vrai certificat
Verifier 'adresse chiffrée d''un autre site : pas suivie' ((Lancer $setup $poste) -eq 0 -and (Lire-Serveur) -eq $clairFaux) (Lire-Serveur)
Regler-FauxHttps $fauxHttps $autorite.RawData
Verifier 'code juste : installé' ((Lancer $setup ($poste + ' /AGENT=1 /CODE=' + $code)) -eq 0)
Verifier 'certificat reconnu, et noté pour la désinstallation' (@(Lister-Autorites).Count -eq 1 -and (Lire-Autorite) -eq $autorite.Thumbprint) (Lire-Autorite)
Verifier 'raccourci en HTTPS' ((Raccourci $raccourci).Arguments -eq ('--app="' + $fauxHttps + '"')) (Raccourci $raccourci).Arguments
Verifier 'Windows accepte maintenant la console' ((Demander ($fauxHttps + 'api.php?action=session')).Code -eq 200)
Controler-Agent 10
Verifier 'l''agent envoie en HTTPS' ((Lire-Reglages).serveur -eq $fauxHttps -and (Lire-Message).Signe) (Lire-Reglages).serveur
Verifier 'mise à jour sans code, avec l''ancienne adresse : toujours en HTTPS' ((Lancer $setup $poste) -eq 0 -and (Lire-Serveur) -eq $fauxHttps) (Lire-Serveur)
Verifier 'mise à jour sans rien préciser' ((Lancer $setup '/S') -eq 0 -and (Lire-Serveur) -eq $fauxHttps) (Lire-Serveur)

Titre 'Poste : le serveur a refait son certificat'
$premieres = @(Get-FeuillesHttps)
$nouvelle = New-CertificatsHttps @('pc-essai.local', 'pc-essai', 'localhost') @($ip)
$nouveauCode = Get-CodeHttps $nouvelle
Relier-Certificat 8499 @(Get-FeuillesHttps | Where-Object { $_.Issuer -eq $nouvelle.Subject })[0].Thumbprint
Regler-FauxHttps $fauxHttps $nouvelle.RawData
Verifier 'l''agent n''envoie plus rien et dit quoi faire' ((Faire-Passer) -eq 15 -and (Dernier-Resultat) -match 'saisissez le code du certificat') (Dernier-Resultat)
Verifier 'ancien code : refusé' ((Lancer $setup ('/S /CODE=' + $code)) -eq 5)
Verifier 'l''installation en place n''a pas bougé' ((Lire-Autorite) -eq $autorite.Thumbprint -and (Test-Path $dossierAgent))
Verifier 'nouveau code' ((Lancer $setup ('/S /CODE=' + $nouveauCode)) -eq 0)
Verifier 'seul le nouveau certificat reste reconnu' (@(Lister-Autorites).Count -eq 1 -and @(Lister-Autorites)[0].Thumbprint -eq $nouvelle.Thumbprint -and (Lire-Autorite) -eq $nouvelle.Thumbprint) (Lire-Autorite)
Controler-Agent 10
Remove-CertificatsHttps $premieres
Verifier 'la clé des anciens certificats est effacée, pas la nouvelle' (@(Lister-ClesHttps).Count -eq 1 -and (Demander ($fauxHttps + 'api.php?action=session')).Code -eq 200) @(Lister-ClesHttps).Count
[void](Lancer $desinstaller '/S')
$limite = (Get-Date).AddSeconds(60)
while ((Test-Path $programme) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
Verifier 'désinstallation : ce PC ne reconnaît plus le serveur' (-not (Test-Path $programme) -and -not (Test-Path $cleProduit) -and @(Lister-Autorites).Count -eq 0)
Controler-SansAgent 'après la désinstallation du poste'

# =============================================================================
Titre 'Poste, à l''écran'
Open-Assistant $setup
[void](Wait-Texte '^Installer Sentinelle XDR$'); [void](Push-Bouton '^Suivant')
[void](Wait-Texte '^Rôle de ce PC$'); [void](Push-Bouton '^Poste de consultation'); [void](Push-Bouton '^Suivant')
[void](Wait-Texte '^Adresse du serveur$'); Set-Champ $clairFaux; [void](Push-Bouton '^Tester')
Verifier 'serveur trouvé, code annoncé' ($null -ne (Wait-Texte '^Trouvé : [\s\S]*Le code de son certificat sera demandé')); Save-Photo '01-adresse'
[void](Push-Bouton '^Suivant')
Verifier 'page du code' ($null -ne (Wait-Texte '^Code du certificat$')); Save-Photo '02-code'
Set-Champ '2B69-046D-535B-A2F7'; Save-Photo '02-code-saisi' # code d'exemple du tutoriel, jamais envoyé
Set-Champ $codeFaux; [void](Push-Bouton '^Installer')
Verifier 'code faux : refusé, rien n''est installé' ($null -ne (Wait-Texte '^Ce code ne correspond pas' 60) -and -not (Test-Path $programme)); Save-Photo '03-code-faux'
[void](Push-Bouton '^OK$'); Set-Champ ''; [void](Push-Bouton '^Installer')
Verifier 'sans code : question' ($null -ne (Wait-Texte '^Continuer sans vérifier')); Save-Photo '04-sans-code'
[void](Push-Bouton '^(Non|No)$'); Set-Champ ($nouveauCode.ToLowerInvariant() -replace '-', ' '); [void](Push-Bouton '^Installer')
Verifier 'poste installé' ($null -ne (Wait-Texte '^Ce PC est prêt$' 240)); Save-Photo '05-fin'
Verifier 'adresse chiffrée annoncée' ($null -ne (Wait-Texte ([regex]::Escape($fauxHttps)) 5))
[void](Push-Bouton '^Ouvrir Sentinelle' 3); [void](Push-Bouton '^Fermer$')
Verifier 'fermeture de l''assistant' ($script:Assistant.WaitForExit(15000) -and $script:Assistant.ExitCode -eq 0) $script:Assistant.ExitCode
Verifier 'ce PC reconnaît la console' ((Lire-Autorite) -eq $nouvelle.Thumbprint -and (Demander ($fauxHttps + 'api.php?action=session')).Code -eq 200)
Open-Assistant $setup
[void](Wait-Texte '^Installer Sentinelle XDR$'); [void](Push-Bouton '^Suivant'); [void](Wait-Texte '^Rôle de ce PC$'); [void](Push-Bouton '^Suivant')
[void](Wait-Texte '^Adresse du serveur$'); [void](Push-Bouton '^Tester')
Verifier 'mise à jour : le code n''est plus demandé' ($null -ne (Wait-Texte 'Ce PC reconnaît déjà son certificat') -and $null -ne (Get-Controles | Where-Object { $_.Classe -eq 'Button' -and ($_.Texte -replace '&', '') -eq 'Installer' })); Save-Photo '06-deja-reconnu'
[void](Push-Bouton '^Annuler$'); Start-Sleep -Seconds 1; [void](Push-Bouton '^(Oui|Yes)$'); [void]$script:Assistant.WaitForExit(15000)
[void](Lancer $desinstaller '/S')
$limite = (Get-Date).AddSeconds(60)
while ((Test-Path $programme) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
Verifier 'aucune trace' (-not (Test-Path $programme) -and -not (Test-Path $cleProduit) -and @(Lister-Autorites).Count -eq 0)

# =============================================================================
Titre 'Certificats piégés : refusés même avec leur propre code'
$sain = Fabriquer-Autorite @{}
Regler-FauxHttps $fauxHttps $sain
Verifier 'le même, sans défaut : accepté' ((Faire-Confiance $clairFaux (Donner-Code $sain) '-Verifier') -eq 0) $script:Dit
foreach ($piege in @(
        @('bon pour tout Internet', @{ Noms = @(); Adresses = @() }),
        @('bon pour tous les « .com »', @{ Noms = @('pc-essai.local', 'com') }),
        @('bon pour un site d''Internet', @{ Noms = @('pc-essai.local', 'exemple.fr') }),
        @('noms limités, adresses non', @{ Adresses = @() }),
        @('adresses limitées, noms non', @{ Noms = @() }),
        @('bon pour une adresse d''Internet', @{ Adresses = @(($ip + '/255.255.255.255'), '8.8.8.8/255.255.255.255') }),
        @('bon pour toutes les adresses', @{ Adresses = @('10.0.0.0/0.0.0.0') }),
        @('limites facultatives', @{ Critique = $false }),
        @('capable de créer une autre autorité', @{ Niveaux = 1 }),
        @('sans limite de niveaux', @{ Niveaux = -1 }),
        @('capable de signer des programmes', @{ Usages = @('1.3.6.1.5.5.7.3.1', '1.3.6.1.5.5.7.3.3') }),
        @('usage non précisé', @{ Usages = @() }),
        @('clé à plusieurs usages', @{ Cle = 'KeyCertSign, DigitalSignature' }),
        @('autre nom', @{ Nom = 'Ma banque' }),
        @('expiré', @{ Debut = -30; Fin = -1 }),
        @('pas encore valable', @{ Debut = 2 }),
        @('fait pour un autre serveur', @{ Noms = @('autre-pc.local'); Adresses = @('192.168.77.77/255.255.255.255') })
    )) {
    $certificat = Fabriquer-Autorite $piege[1]
    Regler-FauxHttps $fauxHttps $certificat
    Verifier ('refusé : ' + $piege[0]) ((Faire-Confiance $clairFaux (Donner-Code $certificat)) -eq 3) $script:Dit
}
foreach ($octets in @([byte[]](1..200), [byte[]]($sain + @(0)))) {
    Regler-FauxHttps $fauxHttps $octets
    Verifier 'refusé : fichier abîmé' ((Faire-Confiance $clairFaux (Donner-Code $octets)) -eq 3) $script:Dit
}
Verifier 'aucun n''a été ajouté à ce PC' (@(Lister-Autorites).Count -eq 0 -and (Lire-Autorite) -eq '')
Regler-FauxHttps $fauxHttps $sain
Verifier 'bon certificat, mais le port en montre un autre : retiré aussitôt' ((Faire-Confiance $clairFaux (Donner-Code $sain)) -eq 1 -and @(Lister-Autorites).Count -eq 0 -and (Lire-Autorite) -eq '') $script:Dit
Regler-FauxHttps ''
Verifier 'console sans HTTPS : dit clairement' ((Faire-Confiance $clairFaux $code) -eq 4 -and $script:Dit -match 'pas en HTTPS') $script:Dit
Verifier 'console absente : dit clairement' ((Faire-Confiance ('http://' + $ip + ':8098/xdr/') $code) -eq 4 -and $script:Dit -match 'ne répond pas') $script:Dit
Fermer-FauxServeur
[void](Natif 'netsh.exe' @('http', 'delete', 'sslcert', 'ipport=0.0.0.0:8499'))
Remove-CertificatsHttps @(Get-FeuillesHttps)
if (Test-Path $cleProduit) { Remove-Item $cleProduit -Recurse -Force }
Controler-SansHttps 'avant d''installer le serveur'

# =============================================================================
# Le vrai serveur
# =============================================================================

$clair = 'http://' + $ip + '/xdr/'
$motDePasse = @{ Method = 'Post'; ContentType = 'application/json'; Body = '{"password":"essai-automatique-45"}' }

# Tout ce qui doit être vrai d'une console en HTTPS sur ce port ; rend le code de son certificat
function Controler-Https([int]$Port) {
    $suffixe = ''
    if ($Port -ne 443) { $suffixe = ':' + $Port }
    $url = 'https://' + $ip + $suffixe + '/xdr/'
    Verifier ('adresse donnée aux autres appareils : ' + $url) ((Lire-Serveur) -eq $url) (Lire-Serveur)
    $feuilles = @(Get-FeuillesHttps)
    $autorites = @(Lister-Autorites)
    $cles = @(Lister-ClesHttps)
    Verifier 'une autorité sans clé, cinq certificats qui se suivent, une seule clé' ($autorites.Count -eq 1 -and -not $autorites[0].HasPrivateKey -and $feuilles.Count -eq 5 -and $cles.Count -eq 1) ([string]$autorites.Count + ' ' + $feuilles.Count + ' ' + $cles.Count)
    if ($autorites.Count -ne 1 -or $feuilles.Count -ne 5) { return '' }
    $comptes = @((Get-Acl -LiteralPath $cles[0].FullName).GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]) | ForEach-Object { [string]$_.IdentityReference } | Sort-Object -Unique) -join ' '
    $export = [string][System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($feuilles[0]).Key.ExportPolicy
    Verifier 'clé réservée au système et aux administrateurs, non exportable' ($comptes -eq 'S-1-5-18 S-1-5-32-544' -and $export -eq 'None') ($comptes + ' ' + $export)
    $detail = Natif 'netsh.exe' @('http', 'show', 'sslcert', ('ipport=0.0.0.0:' + $Port))
    Verifier ('port ' + $Port + ' : certificat du moment, TLS 1.0 et 1.1 coupés') ($detail -match $feuilles[0].Thumbprint -and $detail -match 'Disable Legacy TLS Versions\s*: Set') $detail
    foreach ($hote in @($ip, 'localhost', $env:COMPUTERNAME)) {
        $r = Demander ('https://' + $hote + $suffixe + '/xdr/api.php?action=session')
        Verifier ('https://' + $hote + $suffixe + ' accepté par Windows') ($r.Code -eq 200 -and $r.Texte -match '"https":true') ([string]$r.Code + ' ' + $r.Texte)
    }
    $code = Get-CodeHttps $autorites[0]
    Verifier ('code ' + $code + ' donné dans le journal') ($script:Journal -match ('CODE DU CERTIFICAT[^\r\n]* : ' + $code))
    $r = Demander ($clair + 'api.php?action=session')
    Verifier 'en clair : l''adresse chiffrée est annoncée, pas le code' ($r.Texte -match '"plain":true' -and $r.Texte.Contains('"secure":{"url":"' + $url + '","ok":true') -and -not $r.Texte.Contains($code)) $r.Texte
    Verifier 'en clair : mot de passe refusé' ((Demander ($clair + 'api.php?action=login') $motDePasse).Code -eq 403)
    $r = Demander ($url + 'api.php?action=login') $motDePasse
    Verifier 'en HTTPS : mot de passe accepté' ($r.Code -eq 200) ([string]$r.Code + ' ' + $r.Texte)
    $recu = Join-Path $env:TEMP 'recu.crt'
    [void](Natif 'curl.exe' @('-s', '-o', $recu, ($clair + 'api.php?action=certificat')))
    Verifier 'certificat donné aux autres appareils : celui du code' ((Donner-Code ([System.IO.File]::ReadAllBytes($recu))) -eq $code)
    Verifier 'vérifié comme le ferait un autre PC' ((Faire-Confiance $clair $code '-Verifier') -eq 0) $script:Dit
    Verifier 'fichier du certificat invisible depuis un navigateur' ((Demander ($base + 'certs/sentinelle-racine.pem')).Code -eq 404)
    $tache = Get-ScheduledTask -TaskName $script:HttpsTache -ErrorAction SilentlyContinue
    Verifier 'renouvellement programmé' ($null -ne $tache -and [string]$tache.State -eq 'Ready' -and [string]$tache.Principal.UserId -match '^(S-1-5-18|SYSTEM)$') $tache.Principal.UserId
    $regles = @(Get-NetFirewallPortFilter | Where-Object { $_.Protocol -eq 'TCP' -and @($_.LocalPort) -contains [string]$Port } | Get-NetFirewallRule | Where-Object { [string]$_.Direction -eq 'Inbound' -and [string]$_.Action -eq 'Allow' -and [string]$_.Enabled -eq 'True' })
    Verifier ('port ' + $Port + ' ouvert au seul réseau de la maison') ($regles.Count -gt 0 -and @($regles | Where-Object { @(($_ | Get-NetFirewallAddressFilter).RemoteAddress) -contains 'Any' }).Count -eq 0) (@($regles | ForEach-Object { $_.DisplayName }) -join ', ')
    return $code
}
# Ce qu'Edge affiche à cette adresse, sans rien savoir d'une visite précédente : l'adresse où il arrive, puis la page.
# Par son interface de mise au point : son option --dump-dom ne rend rien après une redirection ou un avertissement.
$script:PortEdge = 9300
function Lire-Onglet([string]$Prise) {
    $jeton = [System.Threading.CancellationToken]::None
    $liaison = New-Object System.Net.WebSockets.ClientWebSocket
    try {
        [void]$liaison.ConnectAsync([Uri]$Prise, $jeton).Wait(10000)
        $question = [System.Text.Encoding]::UTF8.GetBytes('{"id":1,"method":"Runtime.evaluate","params":{"expression":"location.href + ''\\n'' + document.documentElement.outerHTML"}}')
        [void]$liaison.SendAsync([ArraySegment[byte]]::new($question), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $jeton).Wait(10000)
        $morceaux = New-Object System.IO.MemoryStream
        $tampon = New-Object byte[] 65536
        do {
            $reponse = $liaison.ReceiveAsync([ArraySegment[byte]]::new($tampon), $jeton)
            if (-not $reponse.Wait(10000)) { throw 'Edge ne répond pas' }
            $morceaux.Write($tampon, 0, $reponse.Result.Count)
        } until ($reponse.Result.EndOfMessage)
    } finally { $liaison.Dispose() }
    return [string]([System.Text.Encoding]::UTF8.GetString($morceaux.ToArray()) | ConvertFrom-Json).result.result.value
}
function Voir-DansEdge([string]$Adresse, [string]$Attendu) {
    $script:PortEdge++
    $visite = 'edge-' + [Guid]::NewGuid().ToString('N')
    Start-Process -FilePath $edge -ArgumentList ('--headless=new --do-not-de-elevate --disable-gpu --no-first-run --remote-debugging-port=' + $script:PortEdge + ' --user-data-dir="' + (Join-Path $env:TEMP $visite) + '" ' + $Adresse)
    $limite = (Get-Date).AddSeconds(60)
    do {
        Start-Sleep -Seconds 1
        try {
            $onglets = @((Invoke-RestMethod ('http://127.0.0.1:' + $script:PortEdge + '/json/list') -TimeoutSec 5) | Where-Object { $_.type -eq 'page' })
            $page = Lire-Onglet $onglets[0].webSocketDebuggerUrl
        } catch { $page = [string]$_.Exception.Message }
    } until ($page -match $Attendu -or (Get-Date) -gt $limite)
    Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | Where-Object { [string]$_.CommandLine -match $visite } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    return $page
}
function Extrait([string]$Html) { return $Html.Substring(0, [Math]::Min(500, $Html.Length)) }

Titre 'Serveur sans HTTPS (/HTTPS=0)'
if (-not ((Lancer $setup '/S /MODE=serveur /HTTPS=0 /BUREAU=0') -eq 0)) { Montrer-Journal; Verifier 'installation' $false; Conclure }
Montrer-Journal
Controler-SansHttps 'avec /HTTPS=0'
Verifier 'adresse en clair pour les autres appareils' ((Lire-Serveur) -eq $clair) (Lire-Serveur)
Verifier 'mot de passe créé' ((Demander ($base + 'api.php?action=setup') $motDePasse).Code -eq 200)
Verifier 'connexion en clair depuis un autre appareil : acceptée' ((Demander ($clair + 'api.php?action=login') $motDePasse).Code -eq 200)

Titre 'Mise en place qui échoue : tout est remis comme avant'
$site = 'Default Web Site'
function Voir-Ports { return ((Natif $appcmd @('list', 'site')) + ' ' + (@(Get-LiaisonsCertificat | ForEach-Object { $_.Adresse + '=' + $_.Empreinte }) -join ' ')) }
function Controler-Retour([string]$Quand) {
    Controler-SansHttps $Quand
    Start-Sleep -Seconds 3
    $reponse = Demander ($clair + 'api.php?action=session')
    Verifier ('sites et ports comme avant, console en marche ' + $Quand) ((Voir-Ports) -eq $portsAvant -and $reponse.Code -eq 200) ((Voir-Ports) + ' ' + $reponse.Code)
}
$portsAvant = Voir-Ports
$refus = Install-Https (Get-EtatHttps @($ip) $true) $site '/page-absente/'
Verifier 'console muette en HTTPS : échec annoncé' ($refus -match '404') $refus
Controler-Retour 'après cet échec'
$prise = New-Object System.Net.Sockets.Socket('InterNetwork', 'Stream', 'Tcp')
$prise.ExclusiveAddressUse = $true
$prise.Bind((New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 9443)))
$etat = Get-EtatHttps @($ip) $true
$etat.Port = 9443 # pris à l'instant par un autre programme : IIS arrête alors tout le site, donc aussi les autres applications
$refus = Install-Https $etat $site '/xdr/'
$prise.Close()
Verifier 'port qu''IIS ne peut pas ouvrir : échec annoncé' ($refus -ne '') $refus
Write-Host ('          ' + $refus)
Controler-Retour 'après ce port refusé'

Titre 'Certificat fait à la main avec le guide de la version 1.4, puis mise à jour'
$manuel = New-SelfSignedCertificate -FriendlyName 'Sentinelle XDR' -Subject ('CN=' + $env:COMPUTERNAME) -TextExtension ('2.5.29.17={text}DNS=' + $env:COMPUTERNAME + '&DNS=localhost&IPAddress=' + $ip) -CertStoreLocation Cert:\LocalMachine\My -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddDays(820)
Relier-Certificat 443 $manuel.Thumbprint
Write-Host ('  ' + (Natif $appcmd @('set', 'site', '/site.name:Default Web Site', "/+bindings.[protocol='https',bindingInformation='*:443:']")))
Start-Sleep -Seconds 4
Verifier 'console en HTTPS avec ce certificat' ((Natif 'curl.exe' @('-sk', ('https://' + $ip + '/xdr/api.php?action=session'))) -match '"https":true')
Verifier 'mise à jour' ((Lancer $setup '/S') -eq 0)
Montrer-Journal
Verifier 'remplacement annoncé' ($script:Journal -match 'y compris ceux qui avaient accepté le certificat fait à la main')
$code = Controler-Https 443
Verifier 'l''ancien certificat n''est pas effacé' (Test-Path ('Cert:\LocalMachine\My\' + $manuel.Thumbprint))
Verifier 'une seule liaison HTTPS dans IIS' ([regex]::Matches((Natif $appcmd @('list', 'site')), 'https/').Count -eq 1) (Natif $appcmd @('list', 'site'))
Write-Host ('  nom en .local : ' + (Natif 'curl.exe' @('-s', '--ssl-no-revoke', '-m', '10', '-o', 'NUL', '-w', '%{http_code} %{remote_ip} %{errormsg}', ('https://' + $env:COMPUTERNAME.ToLowerInvariant() + '.local/xdr/'))))

Titre 'Dans Edge'
foreach ($adresse in @(('https://' + $ip + '/xdr/'), ('https://' + $env:COMPUTERNAME.ToLowerInvariant() + '/xdr/'))) {
    $html = Voir-DansEdge $adresse 'type="password"'
    Verifier ($adresse + ' : ouvert sans avertissement') ($html.StartsWith($adresse) -and $html -match 'type="password"') (Extrait $html)
}
$html = Voir-DansEdge $clair '^https:[\s\S]*type="password"'
Verifier ($clair + ' : passe tout seul en HTTPS') ($html.StartsWith('https://' + $ip + '/xdr/') -and $html -match 'type="password"') (Extrait $html)
$autorite = @(Lister-Autorites)[0]
Remove-Item -LiteralPath $autorite.PSPath -Force # comme sur un PC qui ne connaît pas encore le serveur
$html = Voir-DansEdge $clair 'Où est le code'
Verifier 'PC inconnu : page d''aide, sans champ pour le mot de passe' ($html.StartsWith($clair) -and $html -match 'Où est le code' -and $html -notmatch 'type="password"') (Extrait $html)
Verifier 'PC inconnu : le code n''est pas montré en clair' (-not $html.Contains($code))
$html = Voir-DansEdge ('https://' + $ip + '/xdr/') 'ERR_CERT'
Verifier 'PC inconnu : Edge avertit' ($html -match 'ERR_CERT_AUTHORITY_INVALID') (Extrait $html)
# Les deux commandes du guide pour un PC dont Windows bloque les programmes non signés, donc l'installateur
$recu = Join-Path $env:TEMP 'Sentinelle-XDR.crt'
[void](Natif 'curl.exe' @('-s', '-o', $recu, ($clair + 'api.php?action=certificat')))
$empreinte = Natif 'certutil.exe' @('-hashfile', $recu, 'SHA256')
Verifier 'sans l''installateur : l''empreinte du fichier commence par le code' ($empreinte -match ('(?m)^' + $code.Replace('-', ''))) $empreinte
$ajout = Natif 'certutil.exe' @('-addstore', 'Root', $recu)
$html = Voir-DansEdge ('https://' + $ip + '/xdr/') 'type="password"'
Verifier 'sans l''installateur : Edge ouvre la console sans avertissement' ($html.StartsWith('https://' + $ip + '/xdr/') -and $html -match 'type="password"') ($ajout + ' ' + (Extrait $html))
@(Lister-Autorites) | ForEach-Object { Remove-Item -LiteralPath $_.PSPath -Force }
Verifier 'Confiance-Https.ps1 avec la vraie console' ((Faire-Confiance $clair $code) -eq 0 -and (Demander ('https://' + $ip + '/xdr/')).Code -eq 200) $script:Dit
Remove-ItemProperty -LiteralPath $cleProduit -Name 'Autorite' # ce PC reste le serveur, pas un poste

Titre 'Renouvellement'
$feuilles = @(Get-FeuillesHttps)
$commande = [string]@((Get-ScheduledTask -TaskName $script:HttpsTache).Actions)[0].Arguments
$plusTard = $commande.Replace('(Get-Date)', '(Get-Date).AddDays(740)')
Verifier 'commande de la tâche, dans 740 jours' ($plusTard -ne $commande -and (Lancer 'powershell.exe' $plusTard) -eq 0)
$detail = Natif 'netsh.exe' @('http', 'show', 'sslcert', 'ipport=0.0.0.0:443')
Verifier 'le port présente le certificat suivant, TLS 1.0 et 1.1 toujours coupés' ($detail -match $feuilles[1].Thumbprint -and $detail -match 'Disable Legacy TLS Versions\s*: Set') $detail
Start-ScheduledTask -TaskName $script:HttpsTache # aujourd'hui, la vraie tâche doit revenir au premier
$limite = (Get-Date).AddSeconds(60)
do { Start-Sleep -Seconds 2; $detail = Natif 'netsh.exe' @('http', 'show', 'sslcert', 'ipport=0.0.0.0:443') } until ($detail -match $feuilles[0].Thumbprint -or (Get-Date) -gt $limite)
Start-Sleep -Seconds 2
Verifier 'tâche planifiée : certificat du jour remis, résultat 0' ($detail -match $feuilles[0].Thumbprint -and (Get-ScheduledTaskInfo -TaskName $script:HttpsTache).LastTaskResult -eq 0) ([string](Get-ScheduledTaskInfo -TaskName $script:HttpsTache).LastTaskResult + ' ' + $detail)

Titre 'Mise à jour : rien à refaire sur les autres appareils'
Verifier 'mise à jour' ((Lancer $setup '/S') -eq 0)
Montrer-Journal
Verifier 'même certificat, même code' ((Controler-Https 443) -eq $code)

Titre 'Serveur qui a changé d''adresse'
Remove-CertificatsHttps @(Get-FeuillesHttps)
Add-RacineHttps (New-CertificatsHttps @(Get-NomsHttps) @('192.168.77.77')) # comme si l'installation datait de l'ancienne adresse
Relier-Certificat 443 @(Get-FeuillesHttps)[0].Thumbprint
$portsAvant = Voir-Ports
$refus = Install-Https (Get-EtatHttps @($ip) $true) $site '/page-absente/'
$compte = [string]@(Lister-Autorites).Count + ' ' + @(Get-FeuillesHttps).Count + ' ' + @(Lister-ClesHttps).Count
Verifier 'nouveau certificat en échec : l''ancien reste en place, seul' ($refus -match '404' -and (Voir-Ports) -eq $portsAvant -and $compte -eq '1 5 1') ($refus + ' ' + $compte + ' ' + (Voir-Ports))
Verifier 'mise à jour' ((Lancer $setup '/S') -eq 0)
Montrer-Journal
Verifier 'raison donnée' ($script:Journal -match 'l''adresse de ce PC a changé')
$nouveau = Controler-Https 443
Verifier 'nouveau certificat, nouveau code' ($nouveau -ne '' -and $nouveau -ne $code) $nouveau

Titre 'HTTPS retiré (/HTTPS=0)'
Verifier 'mise à jour' ((Lancer $setup '/S /HTTPS=0') -eq 0)
Montrer-Journal
Controler-SansHttps 'après /HTTPS=0'
Verifier 'port 443 rendu' ((Natif $appcmd @('list', 'site')) -notmatch 'https/' -and @(Get-LiaisonsCertificat | Where-Object { $_.Port -eq 443 }).Count -eq 0) (Natif $appcmd @('list', 'site'))
Verifier 'la console accepte de nouveau les connexions en clair' ((Lire-Serveur) -eq $clair -and (Demander ($clair + 'api.php?action=login') $motDePasse).Code -eq 200) (Lire-Serveur)

Titre 'Site déjà en HTTPS avec un autre certificat'
$autre = New-SelfSignedCertificate -DnsName 'autre-site.test' -CertStoreLocation Cert:\LocalMachine\My
Relier-Certificat 443 $autre.Thumbprint
Write-Host ('  ' + (Natif $appcmd @('set', 'site', '/site.name:Default Web Site', "/+bindings.[protocol='https',bindingInformation='*:443:']")))
Start-Sleep -Seconds 4
function Controler-Port443([string]$Quand) {
    $r = Natif 'curl.exe' @('-sk', ('https://' + $ip + '/xdr/api.php?action=session'))
    Verifier ('l''adresse en HTTPS qui existait marche toujours, avec son certificat, ' + $Quand) ($r -match '"https":true' -and @(Get-LiaisonsCertificat | Where-Object { $_.Adresse -eq '0.0.0.0:443' })[0].Empreinte -eq $autre.Thumbprint) $r
}
Controler-Port443 'au départ'
Verifier 'mise à jour' ((Lancer $setup '/S') -eq 0)
Montrer-Journal
[void](Controler-Https 8443)
Controler-Port443 'à côté de celle de Sentinelle'
Verifier 'HTTPS de Sentinelle retiré' ((Lancer $setup '/S /HTTPS=0') -eq 0)
Controler-SansHttps 'de Sentinelle'
Controler-Port443 'après ce retrait'
Write-Host ('  ' + (Natif $appcmd @('set', 'site', '/site.name:Default Web Site', "/-bindings.[protocol='https',bindingInformation='*:443:']")))

Titre 'Port 443 déjà pris par un autre site'
New-Item -ItemType Directory 'C:\inetpub\autre' | Out-Null
Set-Content 'C:\inetpub\autre\index.html' 'autre site'
Write-Host ('  ' + (Natif $appcmd @('add', 'site', '/name:Autre', '/bindings:https/*:443:', '/physicalPath:C:\inetpub\autre')))
Start-Sleep -Seconds 4
function Controler-AutreSite([string]$Quand) {
    $page = Natif 'curl.exe' @('-sk', ('https://' + $ip + '/'))
    Verifier ('l''autre site garde son port et son certificat ' + $Quand) ($page.Trim() -eq 'autre site' -and @(Get-LiaisonsCertificat | Where-Object { $_.Adresse -eq '0.0.0.0:443' })[0].Empreinte -eq $autre.Thumbprint) $page
}
Controler-AutreSite 'au départ'
Verifier 'mise à jour' ((Lancer $setup '/S') -eq 0)
Montrer-Journal
[void](Controler-Https 8443)
Controler-AutreSite 'à côté de la console'

Titre 'Désinstallation du serveur'
[void](Lancer $desinstaller '/S')
$limite = (Get-Date).AddSeconds(90)
while ((Test-Path $programme) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
Verifier 'programme retiré' (-not (Test-Path $programme) -and -not (Test-Path $cleProduit))
Controler-SansHttps 'après la désinstallation'
Verifier 'port 8443 rendu' ((Natif $appcmd @('list', 'site')) -notmatch ':8443:' -and @(Get-LiaisonsCertificat | Where-Object { $_.Port -eq 8443 }).Count -eq 0) (Natif $appcmd @('list', 'site'))
Controler-AutreSite 'après la désinstallation'
Verifier 'les certificats qui ne sont pas à Sentinelle sont toujours là' ((Test-Path ('Cert:\LocalMachine\My\' + $manuel.Thumbprint)) -and (Test-Path ('Cert:\LocalMachine\My\' + $autre.Thumbprint)))

Conclure
