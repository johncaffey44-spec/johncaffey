<#
.SYNOPSIS
    Fait reconnaître à ce PC le certificat HTTPS de la console Sentinelle XDR, après comparaison d'un code.

.DESCRIPTION
    Le serveur fabrique lui-même son certificat : ce PC ne peut pas le connaître d'avance. L'accepter sans contrôle
    donnerait une clé d'entrée à quiconque se ferait passer pour le serveur. Ce script :
      1. demande son certificat à la console ;
      2. compare l'empreinte reçue au code lu sur l'écran du serveur ;
      3. vérifie qu'il ne vaut que pour un site web, aux seuls noms et adresses d'une maison : même trompé par un faux
         code, ce PC ne pourrait pas être abusé sur un site d'Internet ;
      4. l'ajoute aux autorités reconnues par Windows, puis ouvre la console en HTTPS comme le fera le navigateur.
         En cas d'échec, il le retire aussitôt.
    Sentinelle-XDR-Setup.exe s'en charge sur les postes de consultation.

.PARAMETER Serveur
    Adresse de la console, par exemple http://192.168.1.10/xdr/

.PARAMETER Code
    Code du certificat. Le serveur l'affiche à la fin de son installation, puis dans Paramètres › Connexion chiffrée.

.PARAMETER Verifier
    Contrôle le code et le certificat, sans rien modifier.

.PARAMETER Retirer
    Retire de ce PC l'autorité que ce script avait ajoutée.

.PARAMETER Rapport
    Dossier où écrire la progression et le résultat (progression.txt, confiance.ini) pour l'assistant .exe.

.EXAMPLE
    .\Confiance-Https.ps1 -Serveur http://192.168.1.10/xdr/ -Code 1A2B-3C4D-5E6F-7081

.NOTES
    Codes de sortie : 0 fait, 1 erreur, 2 code différent, 3 certificat refusé, 4 console injoignable ou sans HTTPS.
#>
[CmdletBinding(DefaultParameterSetName = 'Confiance')]
param(
    [Parameter(ParameterSetName = 'Confiance', Mandatory = $true)][string]$Serveur,
    [Parameter(ParameterSetName = 'Confiance', Mandatory = $true)][string]$Code,
    [Parameter(ParameterSetName = 'Confiance')][switch]$Verifier,
    [Parameter(ParameterSetName = 'Retrait', Mandatory = $true)][switch]$Retirer,
    [string]$Rapport = ''
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$env:PSModulePath = Join-Path $PSHOME 'Modules' # les modules de Windows, jamais un module déposé ailleurs

$Curl = Join-Path $env:windir 'System32\curl.exe'
$CleProduit = 'HKLM:\SOFTWARE\Sentinelle XDR'  # même clé que Sentinelle-XDR-Setup.exe
$NomAutorite = 'CN=Sentinelle XDR - '           # début du nom donné par Installer-Https.ps1

$script:CodeSortie = 1
$script:Resume = @{ Adresse = ''; Message = '' }
$script:Progression = $null
function Write-Suivi([string]$Texte) {
    Write-Host $Texte
    if ($null -ne $script:Progression) { $script:Progression.WriteLine($Texte) }
}
function Stop-Confiance([int]$CodeSortie, [string]$Message) {
    $script:CodeSortie = $CodeSortie
    throw $Message
}

# Lit une page de la console dans le dossier courant. Option -k : certificat pas encore connu, c'est le code qui fera foi.
function Get-Page([string]$Url, [string]$Fichier, [string]$Option) {
    if (Test-Path -LiteralPath $Fichier) { Remove-Item -LiteralPath $Fichier -Force }
    $http = & $Curl '-s' $Option '--noproxy' '*' '--connect-timeout' '5' '-m' '20' '--max-filesize' '65536' '-o' $Fichier '-w' '%{http_code}' $Url
    return [pscustomobject]@{ Sortie = $LASTEXITCODE; Http = [string]$http }
}
function Get-Session([string]$Adresse, [string]$Option) {
    $r = Get-Page ($Adresse + 'api.php?action=session') 'session.json' $Option
    $donnees = $null
    if ($r.Sortie -eq 0) { try { $donnees = ([System.IO.File]::ReadAllText((Join-Path $PWD.ProviderPath 'session.json')) | ConvertFrom-Json).data } catch { $donnees = $null } }
    if ([string]$donnees.version -notmatch '^\d+\.\d+\.\d+$') { $donnees = $null }
    return [pscustomobject]@{ Sortie = $r.Sortie; Http = $r.Http; Donnees = $donnees }
}

# =============================================================================
# Contrôle du certificat
# =============================================================================

# Éléments DER qui se suivent dans des octets ; une longueur fausse arrête tout
function Read-Der([byte[]]$Octets) {
    $i = 0
    while ($i -lt $Octets.Length) {
        $balise = $Octets[$i]
        $taille = [int]$Octets[$i + 1]
        $i += 2
        if ($taille -gt 130) { throw 'longueur' }
        if ($taille -ge 128) {
            $suite = $taille - 128
            $taille = 0
            for (; $suite -gt 0; $suite--) { $taille = $taille * 256 + $Octets[$i]; $i++ }
        }
        if ($i + $taille -gt $Octets.Length) { throw 'longueur' }
        $contenu = New-Object byte[] $taille
        [Array]::Copy($Octets, $i, $contenu, 0, $taille)
        [pscustomobject]@{ Balise = [int]$balise; Contenu = $contenu }
        $i += $taille
    }
}

# Noms et adresses auxquels l'autorité se limite. Un nom seul doit contenir un chiffre ou un tiret : « com » ou « app »
# couvriraient toute une extension d'Internet. Tout ce qui sort d'une maison arrête la lecture.
function Get-NomsPermis($Extension) {
    $noms = @()
    $adresses = @()
    $tout = @(Read-Der $Extension.RawData)
    if ($tout.Count -ne 1 -or $tout[0].Balise -ne 0x30) { throw 'forme' }
    $listes = @(Read-Der $tout[0].Contenu)
    if ($listes.Count -ne 1 -or $listes[0].Balise -ne 0xA0) { throw 'forme' }
    foreach ($limite in @(Read-Der $listes[0].Contenu)) {
        $base = @(Read-Der $limite.Contenu)
        if ($limite.Balise -ne 0x30 -or $base.Count -ne 1) { throw 'forme' }
        $octets = [byte[]]$base[0].Contenu
        if ($base[0].Balise -eq 0x82) {
            $nom = [System.Text.Encoding]::ASCII.GetString($octets)
            if ($nom -cnotmatch '^(localhost|[a-z0-9_-]{1,63}\.local|(?!xn--)(?=[a-z]*[0-9_-])[a-z0-9_-]{1,63})\z') { throw 'nom' }
            $noms += $nom
        } elseif ($base[0].Balise -eq 0x87 -and $octets.Length -eq 8) {
            $adresse = $octets[0..3] -join '.'
            if (($octets[4..7] -join '.') -ne '255.255.255.255' -or $adresse -notmatch '^(10|192\.168|172\.(1[6-9]|2\d|3[01])|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7]))\.') { throw 'adresse' }
            $adresses += $adresse
        } else { throw 'forme' }
    }
    if ($noms.Count -eq 0 -or $adresses.Count -eq 0) { throw 'absent' } # une seule des deux listes laisserait l'autre sans limite
    return ($noms + $adresses)
}

# Vérifie que l'autorité ne peut servir qu'à la console d'une maison, et rend les noms et adresses qu'elle couvre
function Test-Autorite($Certificat) {
    $refus = 'Certificat refusé : '
    $extensions = @{}
    foreach ($extension in $Certificat.Extensions) {
        if ($extensions.ContainsKey($extension.Oid.Value) -or @('2.5.29.14', '2.5.29.15', '2.5.29.19', '2.5.29.30', '2.5.29.35', '2.5.29.37') -notcontains $extension.Oid.Value) {
            Stop-Confiance 3 ($refus + 'il contient une extension inattendue.')
        }
        $extensions[$extension.Oid.Value] = $extension
    }
    if ($Certificat.Subject -cne $Certificat.Issuer -or -not $Certificat.Subject.StartsWith($NomAutorite, [System.StringComparison]::Ordinal)) {
        Stop-Confiance 3 ($refus + 'ce n''est pas une autorité fabriquée par Sentinelle.')
    }
    if ($Certificat.PublicKey.Oid.Value -ne '1.2.840.113549.1.1.1' -or $Certificat.PublicKey.Key.KeySize -lt 2048 -or $Certificat.SignatureAlgorithm.Value -ne '1.2.840.113549.1.1.11') {
        Stop-Confiance 3 ($refus + 'sa clé ou sa signature est trop faible.')
    }
    $base = $extensions['2.5.29.19']
    $cle = $extensions['2.5.29.15']
    $usage = $extensions['2.5.29.37']
    if ($null -eq $base -or -not $base.Critical -or -not $base.CertificateAuthority -or -not $base.HasPathLengthConstraint -or $base.PathLengthConstraint -ne 0 -or
        $null -eq $cle -or -not $cle.Critical -or $cle.KeyUsages -ne [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign -or
        $null -eq $usage -or $usage.EnhancedKeyUsages.Count -ne 1 -or $usage.EnhancedKeyUsages[0].Value -ne '1.3.6.1.5.5.7.3.1') {
        Stop-Confiance 3 ($refus + 'il pourrait servir à autre chose qu''à un site web.')
    }
    $limites = $extensions['2.5.29.30']
    $permis = @()
    if ($null -ne $limites -and $limites.Critical) { try { $permis = @(Get-NomsPermis $limites) } catch { $permis = @() } }
    if ($permis.Count -eq 0) { Stop-Confiance 3 ($refus + 'il n''est pas limité à votre maison. Accepté, il permettrait d''imiter des sites d''Internet sur ce PC.') }
    if ($Certificat.NotBefore -gt (Get-Date)) { Stop-Confiance 3 ($refus + 'il ne vaut qu''à partir du ' + $Certificat.NotBefore.ToString('dd/MM/yyyy') + '. Vérifiez la date et l''heure de ce PC.') }
    if ($Certificat.NotAfter -lt (Get-Date)) { Stop-Confiance 3 ($refus + 'il a expiré le ' + $Certificat.NotAfter.ToString('dd/MM/yyyy') + '. Relancez l''installateur sur le PC serveur, ou vérifiez la date de ce PC.') }
    return $permis
}

# =============================================================================
# Confiance et retrait
# =============================================================================

function Edit-Autorites([scriptblock]$Action) {
    $magasin = New-Object System.Security.Cryptography.X509Certificates.X509Store('Root', 'LocalMachine')
    $magasin.Open('ReadWrite')
    try { & $Action $magasin } finally { $magasin.Close() }
}
# Retire une autorité d'après son empreinte, seulement si c'est bien l'une des nôtres
function Remove-Autorite([string]$Empreinte) {
    Edit-Autorites {
        param($magasin)
        foreach ($autorite in @($magasin.Certificates | Where-Object { $_.Thumbprint -eq $Empreinte -and $_.Subject.StartsWith($NomAutorite, [System.StringComparison]::Ordinal) })) { $magasin.Remove($autorite) }
    }
}
function Get-Memorisee {
    return [string](Get-ItemProperty -LiteralPath $CleProduit -Name 'Autorite' -ErrorAction SilentlyContinue).Autorite
}

function Approve-Console {
    # le code : O et I n'existent pas en hexadécimal, ce sont un zéro et un un mal lus
    $saisi = ($Code -replace '[\s:._\u2010-\u2015-]', '').ToUpperInvariant() -replace 'O', '0' -replace '[IL]', '1'
    if ($saisi -notmatch '^[0-9A-F]{16,64}\z') { Stop-Confiance 2 'Le code du certificat compte 16 caractères : des chiffres, et des lettres de A à F.' }

    $console = $null
    $propre = ($Serveur.Trim() -replace '[?#].*\z', '').TrimEnd('/') + '/'
    if (-not [Uri]::TryCreate($propre, [UriKind]::Absolute, [ref]$console) -or @('http', 'https') -notcontains $console.Scheme -or $console.UserInfo -ne '') {
        Stop-Confiance 1 ('Adresse de console incorrecte : ' + $Serveur + ' (exemple : http://192.168.1.10/xdr/).')
    }
    if (-not (Test-Path -LiteralPath $Curl)) { Stop-Confiance 1 'Cette étape demande Windows 10 version 1803 ou plus récente (curl.exe est absent).' }

    $session = Get-Session $console.AbsoluteUri '-k'
    if ($null -eq $session.Donnees) { Stop-Confiance 4 ('Sentinelle ne répond pas à l''adresse ' + $console.AbsoluteUri + '. Vérifiez que le PC serveur est allumé et que ce PC est sur le réseau de la maison.') }
    $adresse = [string]$session.Donnees.secure.url
    $https = $null
    if (-not [Uri]::TryCreate($adresse, [UriKind]::Absolute, [ref]$https) -or $https.Scheme -ne 'https' -or $https.UserInfo -ne '') {
        Stop-Confiance 4 ('Cette console (version ' + $session.Donnees.version + ') n''est pas en HTTPS. Lancez d''abord ce même installateur sur le PC serveur.')
    }
    $adresse = $https.AbsoluteUri
    if ($null -eq (Get-Session $adresse '-k').Donnees) { Stop-Confiance 4 ('La console n''est pas joignable en HTTPS (' + $adresse + '). Relancez l''installateur sur le PC serveur : il la remet en place.') }

    $r = Get-Page ($console.AbsoluteUri + 'api.php?action=certificat') 'certificat.der' '-k'
    if ($r.Sortie -ne 0 -or $r.Http -ne '200') { Stop-Confiance 4 ('La console n''a pas donné son certificat (code ' + $r.Sortie + ', HTTP ' + $r.Http + ').') }
    $octets = [System.IO.File]::ReadAllBytes((Join-Path $PWD.ProviderPath 'certificat.der'))
    $empreinte = [BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash($octets)).Replace('-', '')
    if (-not $empreinte.StartsWith($saisi, [System.StringComparison]::Ordinal)) {
        Stop-Confiance 2 ('Ce code ne correspond pas au certificat reçu. Relisez-le sur l''écran du serveur (Paramètres › Connexion chiffrée). ' +
            'S''il est bien recopié, arrêtez-vous là : un autre appareil se fait peut-être passer pour votre serveur.')
    }
    try { $certificat = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList (, $octets) } catch { $certificat = $null }
    if ($null -eq $certificat -or [Convert]::ToBase64String($certificat.RawData) -cne [Convert]::ToBase64String($octets)) { Stop-Confiance 3 'Certificat refusé : il est illisible.' }
    $permis = @(Test-Autorite $certificat)
    if ($permis -notcontains $https.Host) { Stop-Confiance 3 ('Certificat refusé : il ne couvre pas l''adresse ' + $adresse + '. Relancez l''installateur sur le PC serveur, qui a peut-être changé d''adresse.') }
    Write-Suivi 'Code vérifié : ce certificat est bien celui de votre serveur'
    Write-Suivi ('Il ne vaut que pour ' + ($permis -join ', '))
    $script:Resume.Adresse = $adresse
    if ($Verifier) { $script:Resume.Message = 'Le code correspond.'; return }

    $connue = Edit-Autorites {
        param($magasin)
        if (@($magasin.Certificates | Where-Object { $_.Thumbprint -eq $certificat.Thumbprint }).Count -gt 0) { return $true }
        $magasin.Add($certificat)
        return $false
    }
    # comme le navigateur : cette fois, le certificat doit être accepté par Windows
    $essai = Get-Session $adresse '--ssl-no-revoke'
    if ($null -eq $essai.Donnees) {
        if (-not $connue) { Remove-Autorite $certificat.Thumbprint }
        Stop-Confiance 1 ('Le certificat est le bon, mais ce PC n''arrive pas à ouvrir ' + $adresse + ' (code ' + $essai.Sortie + ', HTTP ' + $essai.Http + '). Il a été retiré : rien n''a changé sur ce PC.')
    }

    # mémorisée pour la désinstallation ; une autorité déjà là sans nous (ce PC est le serveur) n'est pas à nous
    $ancienne = Get-Memorisee
    if (-not $connue) {
        if (-not (Test-Path -LiteralPath $CleProduit)) { New-Item -Path $CleProduit -Force | Out-Null }
        Set-ItemProperty -LiteralPath $CleProduit -Name 'Autorite' -Value $certificat.Thumbprint
        if ($ancienne -ne '') { Remove-Autorite $ancienne }
    }
    $script:Resume.Message = 'Ce PC reconnaît maintenant la console : ' + $adresse
    Write-Suivi $script:Resume.Message
}

function Remove-Confiance {
    $empreinte = Get-Memorisee
    if ($empreinte -eq '') { $script:Resume.Message = 'Aucune autorité ajoutée par Sentinelle sur ce PC' }
    else {
        Remove-Autorite $empreinte
        Remove-ItemProperty -LiteralPath $CleProduit -Name 'Autorite'
        $script:Resume.Message = 'Ce PC ne reconnaît plus le certificat de la console'
    }
    Write-Suivi $script:Resume.Message
}

# =============================================================================

$temporaire = ''
$dossier = $Rapport
if ($dossier -eq '') { $temporaire = Join-Path ([System.IO.Path]::GetTempPath()) ('sentinelle-' + [Guid]::NewGuid().ToString('N')); $dossier = $temporaire }
if (-not (Test-Path -LiteralPath $dossier)) { New-Item -ItemType Directory -Path $dossier -Force | Out-Null }
if ($Rapport -ne '') {
    # partagé en lecture et en écriture : l'assistant garde ce fichier ouvert
    $flux = New-Object System.IO.FileStream((Join-Path $dossier 'progression.txt'), [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
    $script:Progression = New-Object System.IO.StreamWriter($flux, [System.Text.Encoding]::Unicode)
    $script:Progression.AutoFlush = $true
}
Push-Location -LiteralPath $dossier
try {
    $moi = New-Object System.Security.Principal.WindowsPrincipal([System.Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $moi.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator) -or -not [Environment]::Is64BitProcess) {
        throw 'Ouvrez Windows PowerShell (64 bits) en tant qu''administrateur, puis relancez cette commande.'
    }
    if ($Retirer) { Remove-Confiance } else { Approve-Console }
    $script:CodeSortie = 0
} catch {
    $script:Resume.Message = ([string]$_.Exception.Message).Trim()
    Write-Suivi $script:Resume.Message
} finally {
    Pop-Location
    if ($Rapport -ne '') {
        $ini = @('[Confiance]', ('Resultat=' + $script:CodeSortie), ('Adresse=' + $script:Resume.Adresse), ('Message=' + ($script:Resume.Message -replace '\s+', ' ')))
        [System.IO.File]::WriteAllText((Join-Path $dossier 'confiance.ini'), (($ini -join "`r`n") + "`r`n"), [System.Text.Encoding]::Unicode)
        $script:Progression.Close()
    }
    if ($temporaire -ne '') { Remove-Item -LiteralPath $temporaire -Recurse -Force }
}
exit $script:CodeSortie
