<#
    HTTPS de la console Sentinelle XDR, côté serveur.

    Chargé par Installer-XDR.ps1 (ne se lance pas seul) : il en utilise l'affichage, Invoke-Natif et Invoke-Appcmd.

    Le serveur se fabrique une autorité de certification, puis les certificats de son site :
      - l'autorité ne vaut que pour les noms et les adresses de CE serveur, et seulement pour un site web. Windows, Edge,
        Chrome, Firefox et l'iPhone appliquent cette limite (Chrome sur Android, non) : elle ne peut pas servir à imiter
        un autre site ;
      - sa clé privée n'existe qu'en mémoire, le temps de signer : elle n'est enregistrée nulle part ;
      - cinq certificats se relaient pendant dix ans, car un iPhone refuse ceux de plus de 825 jours. Une tâche planifiée
        passe au suivant : rien à refaire sur les autres appareils.
    Chaque appareil fait confiance à l'autorité après comparaison d'un code (Confiance-Https.ps1 sur les PC).

    Ce qui existe déjà n'est pas modifié : ni une autre liaison HTTPS, ni un port occupé par un autre programme.
#>

$script:HttpsNom = 'Sentinelle XDR - '           # début du nom de l'autorité : c'est à lui que l'on reconnaît nos certificats
$script:HttpsCle = 'Sentinelle-XDR-HTTPS-'       # début du nom de la clé privée du site, gardée par Windows et non exportable
$script:HttpsAppid = '{4dc3e181-e14b-4a21-b022-59fc669b0914}' # identifiant d'IIS : son Gestionnaire montre alors le certificat
$script:HttpsTache = 'Sentinelle XDR - Certificat HTTPS'
$script:HttpsRegle = 'Sentinelle XDR - HTTPS réseau local'
$script:HttpsPorts = @(443, 8443, 9443, 10443)
$script:HttpsNombre = 5                          # certificats préparés d'avance
$script:HttpsReleve = 730                        # jours entre deux certificats
$script:HttpsDuree = 800                         # jours de validité de chacun
$script:HttpsAnciensTls = 'disablelegacytls=enable' # TLS 1.2 et 1.3 seulement ; option inconnue des Windows 10 anciens
$script:Netsh = Join-Path $env:windir 'System32\netsh.exe'

# =============================================================================
# Lecture de l'existant
# =============================================================================

function Get-FeuillesHttps {
    return @(Get-ChildItem -LiteralPath 'Cert:\LocalMachine\My' | Where-Object { $_.Issuer -like ('CN=' + $script:HttpsNom + '*') } | Sort-Object -Property NotBefore)
}
function Get-RacinesHttps {
    return @(Get-ChildItem -LiteralPath 'Cert:\LocalMachine\Root' | Where-Object { $_.Subject -like ('CN=' + $script:HttpsNom + '*') })
}

# Reste-t-il quelque chose de ce que ce fichier met en place ?
function Test-TraceHttps {
    return (@(Get-FeuillesHttps).Count -gt 0 -or @(Get-RacinesHttps).Count -gt 0 -or
        $null -ne (Get-ScheduledTask -TaskName $script:HttpsTache -ErrorAction SilentlyContinue) -or
        $null -ne (Get-NetFirewallRule -DisplayName $script:HttpsRegle -ErrorAction SilentlyContinue))
}

# Adresses IPv4 par lesquelles les autres appareils joignent ce PC : réseau de la box d'abord, VPN Tailscale ensuite.
# Une carte virtuelle (Hyper-V, WSL) n'a pas de passerelle, un VPN en a une à 0.0.0.0 : ni l'une ni l'autre ne compte.
function Get-AdressesMaison {
    $actives = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { [string]$_.AddressState -eq 'Preferred' })
    $cartes = @(Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object { [string]$_.NextHop -ne '0.0.0.0' } |
        Sort-Object -Property @{ Expression = { [int]$_.RouteMetric + [int]$_.InterfaceMetric } } | ForEach-Object { $_.InterfaceIndex } | Select-Object -Unique)
    foreach ($carte in $cartes) {
        $actives | Where-Object { $_.InterfaceIndex -eq $carte -and $_.IPAddress -match '^(10|192\.168|172\.(1[6-9]|2\d|3[01]))\.' } | ForEach-Object { [string]$_.IPAddress }
    }
    $actives | Where-Object { $_.IPAddress -match '^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.' } | ForEach-Object { [string]$_.IPAddress }
}

# Certificats liés à un port dans http.sys, lus sans dépendre de la langue de Windows
function Get-LiaisonsCertificat {
    $liste = @()
    $adresse = ''
    foreach ($ligne in (Invoke-Natif $script:Netsh @('http', 'show', 'sslcert')).Sortie) {
        if ($ligne -match ':\s+(\S*:\d{1,5})\s*$') { $adresse = $Matches[1] }
        elseif ($adresse -ne '' -and $ligne -match ':\s+([0-9a-fA-F]{40})\s*$') {
            $liste += [pscustomobject]@{ Adresse = $adresse; Port = [int]($adresse -replace '^.*:', ''); Empreinte = $Matches[1].ToUpper() }
            $adresse = ''
        }
    }
    return $liste
}

# Le port de la console en HTTPS : celui qui est déjà en place, sinon le premier qui n'appartient à personne (0 : aucun)
function Get-PortHttps([string[]]$NosEmpreintes) {
    $liaisons = @(Get-LiaisonsCertificat)
    foreach ($liaison in $liaisons) {
        if ($liaison.Adresse -eq ('0.0.0.0:' + $liaison.Port) -and $NosEmpreintes -contains $liaison.Empreinte) { return $liaison.Port }
    }
    $sites = (Invoke-Appcmd 'list site').Texte
    foreach ($port in $script:HttpsPorts) {
        if ($sites -match ('/(?:\*|\[[^\]]+\]|[^:,/]*):' + $port + ':')) { continue }
        if (@($liaisons | Where-Object { $_.Port -eq $port }).Count -gt 0) { continue }
        if (@(Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue).Count -gt 0) { continue }
        return $port
    }
    return 0
}

# Noms de ce PC. Seul, un nom sans chiffre ni tiret (« com », « app ») autoriserait toute une extension d'Internet :
# il n'est alors inscrit que suivi de « .local ».
function Get-NomsHttps {
    $noms = @()
    foreach ($nom in @([System.Net.Dns]::GetHostName(), $env:COMPUTERNAME)) {
        $n = ([string]$nom).ToLowerInvariant()
        if ($n -notmatch '^[a-z0-9_-]{1,63}$') { continue }
        $noms += ($n + '.local')
        if ($n -match '[0-9_-]' -and $n -notmatch '^xn--') { $noms += $n }
    }
    return (@($noms | Select-Object -Unique) + 'localhost')
}

# Noms et adresses inscrits dans l'un de nos certificats (chacun fait moins de 128 octets)
function Get-NomsCertificat($Certificat) {
    $octets = [byte[]]@($Certificat.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' })[0].RawData
    $i = 2
    if ($octets[1] -gt 128) { $i += $octets[1] - 128 }
    while ($i -lt $octets.Length) {
        $valeur = [byte[]]$octets[($i + 2)..($i + 1 + $octets[$i + 1])]
        if ($octets[$i] -eq 0x87) { $valeur -join '.' } else { [System.Text.Encoding]::ASCII.GetString($valeur) }
        $i += 2 + $valeur.Length
    }
}

# Code à comparer : les 16 premiers caractères de l'empreinte SHA-256 du certificat, telle que l'affichent Windows et les téléphones
function Get-CodeHttps($Racine) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hexa = [BitConverter]::ToString($sha.ComputeHash($Racine.RawData), 0, 8).Replace('-', '')
    return ($hexa -replace '(.{4})(?=.)', '$1-')
}

# Où en est le HTTPS de la console. Action : creer, garder, refaire, retirer, laisser (rien à faire) ou impossible.
# Ancien : le port porte encore le certificat fait à la main avec le guide de la version 1.4, qui sera remplacé (mais pas effacé).
function Get-EtatHttps([string[]]$Adresses, [bool]$Voulu) {
    $feuilles = @(Get-FeuillesHttps)
    $etat = [pscustomobject]@{ Action = 'creer'; Raison = ''; Port = 0; Noms = @(Get-NomsHttps); Adresses = @($Adresses); Racine = $null; Feuilles = $feuilles; Ancien = $false }
    if (-not $Voulu) {
        $etat.Action = 'laisser'
        if (Test-TraceHttps) { $etat.Action = 'retirer' }
        return $etat
    }
    if ($null -eq ('System.Security.Cryptography.X509Certificates.CertificateRequest' -as [type])) {
        $etat.Action = 'impossible'; $etat.Raison = '.NET Framework 4.7.2 ou plus récent est nécessaire (Windows Update)'; return $etat
    }
    if (@($Adresses | Where-Object { $_ -notlike '100.*' }).Count -eq 0) { $etat.Action = 'impossible'; $etat.Raison = 'ce PC n''est pas relié au réseau de la maison'; return $etat }

    $empreintes = @($feuilles | ForEach-Object { $_.Thumbprint })
    $manuels = @(Get-ChildItem -LiteralPath 'Cert:\LocalMachine\My' | Where-Object { $_.FriendlyName -ceq 'Sentinelle XDR' -and $_.Subject -eq ('CN=' + $env:COMPUTERNAME) -and $_.Issuer -eq $_.Subject } | ForEach-Object { $_.Thumbprint })
    $etat.Port = Get-PortHttps ($empreintes + $manuels)
    $etat.Ancien = (@(Get-LiaisonsCertificat | Where-Object { $_.Port -eq $etat.Port -and $manuels -contains $_.Empreinte }).Count -gt 0)
    if ($etat.Port -eq 0) { $etat.Action = 'impossible'; $etat.Raison = 'les ports ' + ($script:HttpsPorts -join ', ') + ' sont tous utilisés par d''autres programmes'; return $etat }

    if ($feuilles.Count -gt 0) {
        $etat.Racine = @(Get-RacinesHttps | Where-Object { $_.Subject -eq $feuilles[0].Issuer })[0]
        $inscrits = @(Get-NomsCertificat $feuilles[0])
        $valables = @($Adresses | Where-Object { $inscrits -contains $_ }) # la première est celle du réseau de la box
        if ($feuilles.Count -ne $script:HttpsNombre) { $etat.Raison = 'une mise en place précédente est restée inachevée' }
        elseif ($null -eq $etat.Racine) { $etat.Raison = 'il n''est plus reconnu par ce PC' }
        elseif (@($feuilles | Where-Object { -not $_.HasPrivateKey }).Count -gt 0) { $etat.Raison = 'sa clé a disparu de ce PC' }
        elseif ($feuilles[-1].NotAfter -lt (Get-Date).AddDays(400)) { $etat.Raison = 'il arrive au bout de ses dix ans' }
        elseif (@($valables | Where-Object { $_ -notlike '100.*' }).Count -eq 0) { $etat.Raison = 'l''adresse de ce PC a changé (' + $Adresses[0] + ' maintenant)' }
        elseif ($inscrits -notcontains $etat.Noms[0]) { $etat.Raison = 'ce PC a changé de nom' }
        if ($etat.Raison -ne '') { $etat.Action = 'refaire' }
        else {
            $etat.Action = 'garder'
            $etat.Noms = @($inscrits | Where-Object { $_ -notmatch '^[\d.]+$' })
            $etat.Adresses = @($valables + @($inscrits | Where-Object { $_ -match '^[\d.]+$' }) | Select-Object -Unique)
        }
    }
    return $etat
}

# =============================================================================
# Certificats
# =============================================================================

function ConvertTo-Der([byte]$Balise, [byte[]]$Contenu) {
    $taille = $Contenu.Length
    if ($taille -lt 128) { $entete = @($Balise, $taille) }
    elseif ($taille -lt 256) { $entete = @($Balise, 0x81, $taille) }
    else { $entete = @($Balise, 0x82, ($taille -shr 8), ($taille -band 255)) }
    return , [byte[]]($entete + $Contenu)
}
function New-ExtensionHttps([string]$Oid, [byte[]]$Contenu, [bool]$Critique) {
    return (New-Object System.Security.Cryptography.X509Certificates.X509Extension($Oid, $Contenu, $Critique))
}

# Crée l'autorité (clé en mémoire, détruite après usage) et les certificats successifs du site, rangés dans le magasin de Windows.
# Rend l'autorité, sans clé.
function New-CertificatsHttps([string[]]$Noms, [string[]]$Adresses) {
    $x509 = 'System.Security.Cryptography.X509Certificates.'
    $sha256 = [System.Security.Cryptography.HashAlgorithmName]::SHA256
    $pkcs1 = [System.Security.Cryptography.RSASignaturePadding]::Pkcs1
    $pc = [string]$env:COMPUTERNAME -replace '[^A-Za-z0-9_-]', ''
    $depart = [DateTimeOffset]::UtcNow.AddDays(-1)
    $serie = { $o = New-Object byte[] 16; [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($o); $o[0] = [byte](($o[0] -band 0x3F) + 1); return , $o }
    $usages = New-Object System.Security.Cryptography.OidCollection
    [void]$usages.Add((New-Object System.Security.Cryptography.Oid '1.3.6.1.5.5.7.3.1')) # serveur web

    # noms et adresses : inscrits dans les certificats du site, et seuls permis par l'autorité (adresse + masque 255.255.255.255)
    $inscrits = [byte[]]@()
    $permis = [byte[]]@()
    foreach ($nom in $Noms) {
        $o = [System.Text.Encoding]::ASCII.GetBytes($nom)
        $inscrits += ConvertTo-Der 0x82 $o
        $permis += ConvertTo-Der 0x30 (ConvertTo-Der 0x82 $o)
    }
    foreach ($adresse in $Adresses) {
        $o = [System.Net.IPAddress]::Parse($adresse).GetAddressBytes()
        $inscrits += ConvertTo-Der 0x87 $o
        $permis += ConvertTo-Der 0x30 (ConvertTo-Der 0x87 ([byte[]]($o + @(255, 255, 255, 255))))
    }

    $cleRacine = New-Object System.Security.Cryptography.RSACng 3072
    try {
        $sujet = New-Object ($x509 + 'X500DistinguishedName') ('CN=' + $script:HttpsNom + $pc + ' - ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
        $demande = New-Object ($x509 + 'CertificateRequest')($sujet, $cleRacine, $sha256, $pkcs1)
        $identifiant = New-Object ($x509 + 'X509SubjectKeyIdentifierExtension')($demande.PublicKey, $false)
        foreach ($extension in @(
                (New-Object ($x509 + 'X509BasicConstraintsExtension')($true, $true, 0, $true)),
                (New-Object ($x509 + 'X509KeyUsageExtension')([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign, $true)),
                (New-Object ($x509 + 'X509EnhancedKeyUsageExtension')($usages, $false)),
                (New-ExtensionHttps '2.5.29.30' (ConvertTo-Der 0x30 (ConvertTo-Der 0xA0 $permis)) $true),
                $identifiant)) { $demande.CertificateExtensions.Add($extension) }
        $signature = [System.Security.Cryptography.X509Certificates.X509SignatureGenerator]::CreateForRSA($cleRacine, $pkcs1)
        $fin = $depart.AddDays($script:HttpsReleve * ($script:HttpsNombre - 1) + $script:HttpsDuree)
        $racine = $demande.Create($sujet, $signature, $depart, $fin, (& $serie))

        # une seule clé pour les certificats successifs : gardée par Windows, lisible par le système et les administrateurs, non exportable
        $parametres = New-Object System.Security.Cryptography.CngKeyCreationParameters
        $parametres.Provider = [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider
        $parametres.KeyCreationOptions = [System.Security.Cryptography.CngKeyCreationOptions]::MachineKey
        $parametres.ExportPolicy = [System.Security.Cryptography.CngExportPolicies]::None
        $parametres.Parameters.Add((New-Object System.Security.Cryptography.CngProperty('Length', [BitConverter]::GetBytes(3072), [System.Security.Cryptography.CngPropertyOptions]::None)))
        $nomCle = $script:HttpsCle + (Get-Date -Format 'yyyyMMddHHmmss')
        $cleSite = New-Object System.Security.Cryptography.RSACng ([System.Security.Cryptography.CngKey]::Create((New-Object System.Security.Cryptography.CngAlgorithm('RSA')), $nomCle, $parametres))
        $autorite = New-ExtensionHttps '2.5.29.35' (ConvertTo-Der 0x30 (ConvertTo-Der 0x80 ([byte[]]$identifiant.RawData[2..($identifiant.RawData.Length - 1)]))) $false
        $magasin = New-Object ($x509 + 'X509Store')('My', 'LocalMachine')
        $magasin.Open('ReadWrite')
        try {
            for ($i = 0; $i -lt $script:HttpsNombre; $i++) {
                $demande = New-Object ($x509 + 'CertificateRequest')((New-Object ($x509 + 'X500DistinguishedName') ('CN=' + $pc)), $cleSite, $sha256, $pkcs1)
                foreach ($extension in @(
                        (New-Object ($x509 + 'X509BasicConstraintsExtension')($false, $false, 0, $true)),
                        (New-Object ($x509 + 'X509KeyUsageExtension')([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]'DigitalSignature, KeyEncipherment', $true)),
                        (New-Object ($x509 + 'X509EnhancedKeyUsageExtension')($usages, $false)),
                        (New-ExtensionHttps '2.5.29.17' (ConvertTo-Der 0x30 $inscrits) $false),
                        $autorite)) { $demande.CertificateExtensions.Add($extension) }
                $debut = $depart.AddDays($script:HttpsReleve * $i)
                $public = $demande.Create($racine.SubjectName, $signature, $debut, $debut.AddDays($script:HttpsDuree), (& $serie))
                $feuille = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::CopyWithPrivateKey($public, $cleSite)
                $feuille.FriendlyName = 'Sentinelle XDR (console en HTTPS, ' + ($i + 1) + ' sur ' + $script:HttpsNombre + ')'
                $magasin.Add($feuille)
            }
        } finally { $magasin.Close() }
        return $racine
    } finally { $cleRacine.Dispose() }
}

# Fait reconnaître l'autorité par ce PC
function Add-RacineHttps($Racine) {
    $magasin = New-Object System.Security.Cryptography.X509Certificates.X509Store('Root', 'LocalMachine')
    $magasin.Open('ReadWrite')
    try { $magasin.Add($Racine) } finally { $magasin.Close() }
}

# Efface des certificats du site, leur clé et leur autorité
function Remove-CertificatsHttps($Feuilles) {
    foreach ($feuille in @($Feuilles)) {
        try {
            $cle = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($feuille)
            if ($cle -is [System.Security.Cryptography.RSACng] -and [string]$cle.Key.KeyName -like ($script:HttpsCle + '*')) { $cle.Key.Delete() }
        } catch { } # clé déjà effacée avec le certificat précédent
        foreach ($racine in @(Get-RacinesHttps | Where-Object { $_.Subject -eq $feuille.Issuer })) { Remove-Item -LiteralPath $racine.PSPath -Force }
        Remove-Item -LiteralPath ('Cert:\LocalMachine\My\' + $feuille.Thumbprint) -Force
    }
}

# Ligne « https » de config\installeur.php : la console n'accepte alors plus le mot de passe en clair depuis un autre appareil.
# PortHttp : là où elle répond encore en clair, seulement pour guider les appareils qui ne connaissent pas son certificat.
function Get-LigneHttps($Etat, [int]$PortHttp) {
    return ('''https'' => [''port'' => ' + $Etat.Port + ', ''http'' => ' + $PortHttp + ', ''noms'' => [''' + ($Etat.Noms -join ''', ''') + '''], ''ips'' => [''' + ($Etat.Adresses -join ''', ''') + ''']]')
}
function Get-AdresseHttps($Etat, [string]$CheminUrl) {
    $port = ''
    if ($Etat.Port -ne 443) { $port = ':' + $Etat.Port }
    return ('https://' + $Etat.Adresses[0] + $port + $CheminUrl)
}
# Certificat de l'autorité (public) à la disposition de la console, qui le donne aux téléphones et aux autres PC
function Save-RacineHttps($Racine, [string]$Fichier) {
    $texte = "-----BEGIN CERTIFICATE-----`n" + ([Convert]::ToBase64String($Racine.RawData) -replace '(.{64})(?=.)', "`$1`n") + "`n-----END CERTIFICATE-----`n"
    [System.IO.File]::WriteAllText($Fichier, $texte, (New-Object System.Text.ASCIIEncoding))
}

# =============================================================================
# Mise en place et retrait
# =============================================================================

# Relie un certificat au port, pour toutes les adresses du PC, IPv4 et IPv6. Rend '' ou le message d'erreur.
function Set-LiaisonHttps([int]$Port, [string]$Empreinte) {
    $verbe = 'add'
    if (@(Get-LiaisonsCertificat | Where-Object { $_.Adresse -eq ('0.0.0.0:' + $Port) }).Count -gt 0) { $verbe = 'update' }
    $arguments = @('http', $verbe, 'sslcert', ('ipport=0.0.0.0:' + $Port), ('certhash=' + $Empreinte), ('appid=' + $script:HttpsAppid), 'certstorename=MY')
    $r = Invoke-Natif $script:Netsh ($arguments + $script:HttpsAnciensTls)
    if ($r.Code -ne 0) { $script:HttpsAnciensTls = ''; $r = Invoke-Natif $script:Netsh $arguments }
    if ($r.Code -eq 0) { return '' }
    return (Get-Debut $r.Texte)
}

# La console répond-elle en HTTPS, avec un certificat que Windows accepte ? Rend '' ou la raison du refus.
function Test-Https([string]$Url) {
    $dernier = ''
    for ($essai = 1; $essai -le 8; $essai++) {
        if (Test-Path -LiteralPath $script:Curl) {
            $r = Invoke-Natif $script:Curl @('-s', '-S', '--ssl-no-revoke', '-m', '30', '-o', 'NUL', '-w', '%{http_code}', $Url) # pas de liste de révocation pour une autorité maison
            if ((Get-DerniereLigne $r) -match '200$') { return '' }
            $dernier = Get-Debut $r.Texte
        } else {
            $r = Invoke-Http $Url
            if ($r.Code -eq 200) { return '' }
            $dernier = Get-Debut ([string]$r.Code + ' ' + $r.Texte)
        }
        Start-Sleep -Seconds 2
    }
    return $dernier
}

function Get-EtatSite([string]$Site) { return (Invoke-Appcmd ('list site ' + (Q $Site) + ' /text:state')).Texte.Trim() }

# Met HTTPS en place, ou le remet en état. En cas d'échec, tout est remis comme avant et la raison est rendue ('' : réussi).
function Install-Https($Etat, [string]$Site, [string]$CheminUrl) {
    $liaisonIis = 'https/*:' + $Etat.Port + ':'
    $cleIis = '[protocol=''https'',bindingInformation=''*:' + $Etat.Port + ':'']'
    $avant = @(Get-LiaisonsCertificat | Where-Object { $_.Adresse -eq ('0.0.0.0:' + $Etat.Port) })
    $anciennes = @()
    $nouvelles = @()
    $liaisonAjoutee = $false
    $echec = ''
    $enMarche = Get-EtatSite $Site # la console vient de répondre : c'est donc l'état d'un site qui marche
    try {
        if ($Etat.Action -ne 'garder') {
            $anciennes = @($Etat.Feuilles)
            $Etat.Racine = New-CertificatsHttps $Etat.Noms $Etat.Adresses
            $nouvelles = @(Get-FeuillesHttps | Where-Object { $_.Issuer -eq $Etat.Racine.Subject })
            $Etat.Feuilles = $nouvelles
            Add-RacineHttps $Etat.Racine
        }
        $actuelle = @($Etat.Feuilles | Where-Object { $_.NotBefore -lt (Get-Date) })[-1]
        $echec = Set-LiaisonHttps $Etat.Port $actuelle.Thumbprint
        if ($echec -eq '' -and @((Invoke-Appcmd ('list site ' + (Q $Site) + ' /text:bindings')).Texte.Trim() -split ',') -notcontains $liaisonIis) {
            $r = Invoke-Appcmd ('set site /site.name:' + (Q $Site) + ' /+bindings.' + $cleIis)
            if ($r.Code -eq 0) { $liaisonAjoutee = $true } else { $echec = 'IIS : ' + (Get-Debut $r.Texte) }
        }
        # une liaison qu'IIS ne peut pas ouvrir arrêterait tout le site, donc aussi vos autres applications
        if ($echec -eq '' -and (Get-EtatSite $Site) -ne $enMarche) { $echec = 'IIS n''a pas pu ouvrir le port ' + $Etat.Port }
        foreach ($hote in @('localhost', $Etat.Adresses[0])) {
            if ($echec -ne '') { break }
            $echec = Test-Https ('https://' + $hote + ':' + $Etat.Port + $CheminUrl + 'api.php?action=session')
            if ($echec -ne '') { $echec = 'https://' + $hote + ' : ' + $echec }
        }
    } catch { $echec = [string]$_.Exception.Message }

    if ($echec -eq '') {
        Remove-CertificatsHttps $anciennes
        return ''
    }
    try {
        if ($liaisonAjoutee) { [void](Invoke-Appcmd ('set site /site.name:' + (Q $Site) + ' /-bindings.' + $cleIis)) }
        if ($avant.Count -gt 0) { [void](Set-LiaisonHttps $Etat.Port $avant[0].Empreinte) }
        else { [void](Invoke-Natif $script:Netsh @('http', 'delete', 'sslcert', ('ipport=0.0.0.0:' + $Etat.Port))) }
        if ((Get-EtatSite $Site) -ne $enMarche) { [void](Invoke-Appcmd ('start site /site.name:' + (Q $Site))) }
        if ($null -ne $Etat.Racine -and $Etat.Action -ne 'garder') {
            Remove-CertificatsHttps @(Get-FeuillesHttps | Where-Object { $_.Issuer -eq $Etat.Racine.Subject })
        }
    } catch { $echec += ' ; retour en arrière incomplet : ' + $_.Exception.Message }
    return $echec
}

# Passage automatique au certificat suivant : une vérification par semaine, seulement si le port porte toujours l'un des nôtres
function Register-TacheHttps($Etat) {
    $commande = '$l = @(Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Issuer -eq ''' + $Etat.Racine.Subject + ''' } | Sort-Object NotBefore); ' +
        '$c = @($l | Where-Object { $_.NotBefore -lt (Get-Date) })[-1]; ' +
        '$s = [string](netsh.exe http show sslcert ipport=0.0.0.0:' + $Etat.Port + '); ' +
        'if (@($l | Where-Object { $s -match $_.Thumbprint }).Count -gt 0 -and $s -notmatch $c.Thumbprint) { ' +
        'netsh.exe http update sslcert ipport=0.0.0.0:' + $Etat.Port + ' (''certhash='' + $c.Thumbprint) ''appid=' + $script:HttpsAppid + ''' certstorename=MY ' + $script:HttpsAnciensTls + '; exit $LASTEXITCODE }'
    $action = New-ScheduledTaskAction -Execute (Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe') -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "' + $commande + '"')
    $declencheur = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Wednesday -At '12:20'
    $reglages = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $script:HttpsTache -Action $action -Trigger $declencheur -Settings $reglages -Principal $principal -Description 'Sentinelle XDR : passe au certificat HTTPS suivant, tous les deux ans.' -Force | Out-Null
}

# Retire ce que Sentinelle a mis en place pour HTTPS, et rien d'autre
function Remove-Https([string]$Site) {
    $feuilles = @(Get-FeuillesHttps)
    $nos = @($feuilles | ForEach-Object { $_.Thumbprint })
    foreach ($liaison in @(Get-LiaisonsCertificat | Where-Object { $nos -contains $_.Empreinte })) {
        [void](Invoke-Appcmd ('set site /site.name:' + (Q $Site) + ' /-bindings.[protocol=''https'',bindingInformation=''*:' + $liaison.Port + ':'']'))
        [void](Invoke-Natif $script:Netsh @('http', 'delete', 'sslcert', ('ipport=' + $liaison.Adresse)))
    }
    Remove-CertificatsHttps $feuilles
    foreach ($racine in @(Get-RacinesHttps)) { Remove-Item -LiteralPath $racine.PSPath -Force }
    if (Get-ScheduledTask -TaskName $script:HttpsTache -ErrorAction SilentlyContinue) { Unregister-ScheduledTask -TaskName $script:HttpsTache -Confirm:$false }
    if (Get-NetFirewallRule -DisplayName $script:HttpsRegle -ErrorAction SilentlyContinue) { Remove-NetFirewallRule -DisplayName $script:HttpsRegle }
}
