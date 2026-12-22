<#
.SYNOPSIS
    Agent de Sentinelle XDR : envoie l'état de ce PC (antivirus, pare-feu, mises à jour) à la console de la maison.

.DESCRIPTION
    LECTURE SEULE. L'agent lit l'état de Windows, le signe avec une clé propre à ce PC, l'envoie, puis s'arrête.
    Il n'obéit à aucun ordre : de la réponse de la console, il ne garde qu'un résultat (reçu, en attente, refusé).
    Une console piratée ne donne donc pas la main sur ce PC.

    Ce qu'il n'envoie jamais : nom d'utilisateur, fichiers, programmes utilisés, sites visités, messages.
    Tout ce qui part est recopié mot pour mot dans etat\etat-envoye.txt, lisible par tous sur ce PC :
    menu Démarrer > « État envoyé à Sentinelle ».

    Sentinelle-XDR-Setup.exe l'installe dans C:\Program Files\Sentinelle XDR\agent. Une tâche planifiée le lance tous
    les quarts d'heure, et dès que l'antivirus ou le pare-feu change, avec le compte « Service local » : ce compte
    n'est pas administrateur et ne peut rien modifier dans Windows. L'état n'est envoyé que depuis le réseau de la maison.

.PARAMETER Installer
    Installe ou met à jour l'agent (administrateur) : clé de signature, tâche planifiée, premier envoi.

.PARAMETER Serveur
    Adresse de la console, par exemple http://192.168.1.10/xdr/ (sur le serveur lui-même : http://localhost/xdr/).

.PARAMETER Desinstaller
    Prévient la console, puis retire la tâche, la clé et les réglages (administrateur).

.PARAMETER Rapport
    Dossier où écrire la progression et le résultat (progression.txt, agent.ini) pour l'assistant .exe.

.EXAMPLE
    .\Agent-Sentinelle.ps1 -Installer -Serveur http://192.168.1.10/xdr/

.NOTES
    Codes de sortie, visibles dans le Planificateur de tâches : 0 reçu, 1 erreur, 10 en attente d'accord, 11 refusé,
    12 console injoignable, 13 autre réseau que la maison, 14 console trop ancienne, 15 autre réponse, 20 bloqué par Windows.
#>
[CmdletBinding(DefaultParameterSetName = 'Envoi')]
param(
    [Parameter(ParameterSetName = 'Installation', Mandatory = $true)][switch]$Installer,
    [Parameter(ParameterSetName = 'Installation', Mandatory = $true)][string]$Serveur,
    [Parameter(ParameterSetName = 'Retrait', Mandatory = $true)][switch]$Desinstaller,
    [string]$Rapport = ''
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$env:PSModulePath = Join-Path $PSHOME 'Modules' # les modules de Windows, jamais un module déposé ailleurs

$VersionAgent = '1.0.0' # même valeur que Pcs::AGENT_VERSION dans la console
$NomCle = 'Sentinelle-XDR-Agent'
$NomTache = 'Sentinelle XDR - Etat du PC'
$NomRaccourci = 'État envoyé à Sentinelle'                # dans le menu Démarrer
$Dossier = Join-Path $env:ProgramFiles 'Sentinelle XDR\agent'
$FichierAgent = Join-Path $Dossier 'Agent-Sentinelle.ps1'
$FichierReglages = Join-Path $Dossier 'agent.json'        # écrit à l'installation ; l'agent ne peut que le lire
$DossierEtat = Join-Path $Dossier 'etat'                  # seul dossier où l'agent peut écrire
$FichierMemoire = Join-Path $DossierEtat 'memoire.json'
$FichierEnvoi = Join-Path $DossierEtat 'dernier-envoi.json'
$FichierLisible = Join-Path $DossierEtat 'etat-envoye.txt'

# Contrôle intelligent des applications (Smart App Control) ou stratégie : Windows bride alors les scripts non signés.
if ([string]$ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
    $phrase = 'Windows empêche l''agent de fonctionner : le Contrôle intelligent des applications ou une stratégie de sécurité bride les scripts non signés. L''état de ce PC n''est plus envoyé.'
    if (Test-Path -LiteralPath $DossierEtat) { Set-Content -LiteralPath $FichierLisible -Value $phrase -Encoding UTF8 }
    exit 20
}

# =============================================================================
# Outils
# =============================================================================

function Get-Unix { return [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }

# Date Windows vers secondes depuis 1970 ; $null pour « jamais » (1601, 1899, 1980)
function ConvertTo-Unix($Date) {
    if ($null -eq $Date) { return $null }
    try { $secondes = ([DateTimeOffset][DateTime]$Date).ToUnixTimeSeconds() } catch { return $null }
    if ($secondes -lt 946684800) { return $null }
    return $secondes
}

# JSON lisible : ce texte est à la fois celui qui part et celui que l'on montre sur le PC.
function ConvertTo-JsonLisible($Valeur, [string]$Marge = '') {
    if ($null -eq $Valeur) { return 'null' }
    if ($Valeur -is [bool]) { if ($Valeur) { return 'true' } else { return 'false' } }
    if ($Valeur -is [string]) {
        return '"' + [regex]::Replace($Valeur.Replace('\', '\\').Replace('"', '\"'), '[\x00-\x1F\x7F]', ' ') + '"'
    }
    $dedans = $Marge + '  '
    if ($Valeur -is [System.Collections.IDictionary]) {
        $lignes = @(foreach ($nom in @($Valeur.Keys)) { '"' + $nom + '": ' + (ConvertTo-JsonLisible $Valeur[$nom] $dedans) })
        $court = $lignes -join ', '
        if ($court.Length -le 110 -and $court -notmatch '[\r\n]') { return '{' + $court + '}' }
        return "{`r`n" + (@($lignes | ForEach-Object { $dedans + $_ }) -join ",`r`n") + "`r`n" + $Marge + '}'
    }
    if ($Valeur -is [System.Collections.IEnumerable]) {
        $lignes = @(foreach ($element in $Valeur) { $dedans + (ConvertTo-JsonLisible $element $dedans) })
        if ($lignes.Count -eq 0) { return '[]' }
        return "[`r`n" + ($lignes -join ",`r`n") + "`r`n" + $Marge + ']'
    }
    return [string]$Valeur # nombre entier
}

function Read-Json([string]$Chemin) {
    try { return ([System.IO.File]::ReadAllText($Chemin) | ConvertFrom-Json) } catch { return $null }
}
function Write-Texte([string]$Chemin, [string]$Texte, [bool]$Marque = $false) {
    for ($essai = 1; ; $essai++) { # un antivirus ou une sauvegarde tient parfois le fichier un court instant
        try { [System.IO.File]::WriteAllText($Chemin, $Texte, (New-Object System.Text.UTF8Encoding($Marque))); return }
        catch { if ($essai -ge 10) { throw } }
        Start-Sleep -Milliseconds 200
    }
}

# Valeur du registre (HKEY_LOCAL_MACHINE, vue 64 bits) ; $null si elle n'existe pas
$Registre = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
function Read-Registre([string]$Cle, [string]$Nom) {
    $ouverte = $Registre.OpenSubKey($Cle)
    if ($null -eq $ouverte) { return $null }
    try { return $ouverte.GetValue($Nom, $null) } finally { $ouverte.Close() }
}
function Test-Registre([string]$Cle) {
    $ouverte = $Registre.OpenSubKey($Cle)
    if ($null -eq $ouverte) { return $false }
    $ouverte.Close()
    return $true
}

# =============================================================================
# Réseau : la console, et seulement depuis la maison
# =============================================================================

function Test-Joignable([Uri]$Adresse) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $essai = $client.BeginConnect($Adresse.DnsSafeHost, $Adresse.Port, $null, $null)
        if (-not $essai.AsyncWaitHandle.WaitOne(6000)) { return $false }
        $client.EndConnect($essai)
        return $true
    } catch { return $false } finally { $client.Close() }
}

# Adresse MAC d'un appareil du même réseau, vide si Windows ne la connaît pas
function Get-Mac([string]$Ip) {
    if ($Ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or $Ip -eq '0.0.0.0') { return '' }
    foreach ($essai in @(1, 2)) {
        foreach ($entree in @(Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetNeighbor -Filter ("IPAddress='" + $Ip + "'"))) {
            $mac = ([string]$entree.LinkLayerAddress).ToUpperInvariant()
            if ([int]$entree.State -ge 2 -and $mac -match '^([0-9A-F]{2}-){5}[0-9A-F]{2}$' -and $mac -ne '00-00-00-00-00-00') { return $mac }
        }
        if ($essai -eq 1) { try { [void](New-Object System.Net.NetworkInformation.Ping).Send($Ip, 800) } catch { } } # Windows cherche alors l'appareil
    }
    return ''
}

# Chemin vers la console : est-ce ce PC lui-même ? Sinon, adresses MAC de la console et de la box, vues d'ici.
# Ailleurs qu'à la maison, une autre machine peut porter la même adresse 192.168.x.x : ses adresses MAC la trahissent.
function Get-Chemin([Uri]$Adresse) {
    $chemin = @{ Local = $false; Reperes = @() }
    $cible = @([System.Net.Dns]::GetHostAddresses($Adresse.DnsSafeHost) | Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork })[0]
    if ($null -eq $cible) { return $chemin }
    if ([System.Net.IPAddress]::IsLoopback($cible)) { $chemin.Local = $true; return $chemin }
    # carte utilisée pour joindre la console (une connexion UDP n'envoie rien, elle consulte seulement la table de routage)
    $prise = New-Object System.Net.Sockets.Socket([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.SocketType]::Dgram, [System.Net.Sockets.ProtocolType]::Udp)
    try { $prise.Connect($cible, $Adresse.Port); $mienne = $prise.LocalEndPoint.Address } finally { $prise.Close() }
    if ($mienne.Equals($cible)) { $chemin.Local = $true; return $chemin }
    $voisins = @([string]$cible)
    foreach ($carte in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        $ip = $carte.GetIPProperties()
        if (@($ip.UnicastAddresses | Where-Object { $mienne.Equals($_.Address) }).Count -eq 0) { continue }
        foreach ($passerelle in $ip.GatewayAddresses) { $voisins += [string]$passerelle.Address }
    }
    $chemin.Reperes = @($voisins | ForEach-Object { Get-Mac $_ } | Where-Object { $_ -ne '' } | Select-Object -Unique)
    return $chemin
}

# Requête à la console. Rend le code HTTP (0 : pas de réponse, -1 : certificat https refusé) et sa réponse JSON.
function Invoke-Console([string]$Url, [byte[]]$Corps = $null) {
    [System.Net.ServicePointManager]::Expect100Continue = $false
    try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::SystemDefault } catch { }
    $requete = [System.Net.WebRequest]::Create($Url)
    $requete.UserAgent = 'Sentinelle-Agent/' + $VersionAgent
    $requete.Proxy = $null # la console est sur ce réseau : jamais par un proxy
    $requete.AllowAutoRedirect = $false
    $requete.KeepAlive = $false
    $requete.Timeout = 40000 # la console envoie parfois une notification avant de répondre
    $requete.ReadWriteTimeout = 40000
    try {
        if ($null -ne $Corps) {
            $requete.Method = 'POST'
            $requete.ContentType = 'application/json; charset=utf-8'
            $requete.ContentLength = $Corps.Length
            $flux = $requete.GetRequestStream()
            try { $flux.Write($Corps, 0, $Corps.Length) } finally { $flux.Close() }
        }
        $reponse = $requete.GetResponse()
    } catch {
        $cause = $_.Exception
        while ($null -ne $cause -and $cause -isnot [System.Net.WebException]) { $cause = $cause.InnerException }
        if ($null -eq $cause) { throw }
        if ([string]$cause.Status -eq 'TrustFailure') { return @{ Http = -1; Json = $null } }
        $reponse = $cause.Response
        if ($null -eq $reponse) { return @{ Http = 0; Json = $null } }
    }
    $code = [int]$reponse.StatusCode
    $json = $null
    try {
        $lecteur = New-Object System.IO.StreamReader($reponse.GetResponseStream(), [System.Text.Encoding]::UTF8)
        $tampon = New-Object char[] 8192
        $json = (New-Object string($tampon, 0, $lecteur.ReadBlock($tampon, 0, 8192))) | ConvertFrom-Json
    } catch { $json = $null } finally { $reponse.Close() }
    return @{ Http = $code; Json = $json }
}

# Signe un message et l'envoie. Le numéro croissant empêche de renvoyer à la console un ancien message intercepté.
function Send-Message([string]$Adresse, [string]$Texte, [string]$Module) {
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $signature = Get-Signature ($utf8.GetBytes("sentinelle-agent-v1`n" + $Texte))
    $corps = '{"v":1,"n":"' + $Module + '","data":"' + [Convert]::ToBase64String($utf8.GetBytes($Texte)) + '","sig":"' + [Convert]::ToBase64String($signature) + '"}'
    return (Invoke-Console ($Adresse + 'api.php?action=agent') ($utf8.GetBytes($corps)))
}

# =============================================================================
# Clé de signature : créée sur ce PC, impossible à recopier ailleurs, utilisable par le seul agent
# =============================================================================

$Fournisseur = [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider
$CleDuPC = [System.Security.Cryptography.CngKeyOpenOptions]::MachineKey

function Get-Signature([byte[]]$Octets) {
    $cle = [System.Security.Cryptography.CngKey]::Open($NomCle, $Fournisseur, $CleDuPC)
    try {
        $rsa = New-Object System.Security.Cryptography.RSACng $cle
        return $rsa.SignData($Octets, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    } finally { $cle.Dispose() }
}

function Read-Module($Cle) { return (New-Object System.Security.Cryptography.RSACng $Cle).ExportParameters($false).Modulus }

# Rend le module public de la clé. Lors d'une mise à jour ($Connu : module déjà enregistré), la clé est gardée : la console
# reconnaît le PC sans redemander votre accord. Toute autre clé portant ce nom est effacée, car nul ne sait qui l'a créée.
function Initialize-Cle([string]$Connu) {
    if ([System.Security.Cryptography.CngKey]::Exists($NomCle, $Fournisseur, $CleDuPC)) {
        $cle = [System.Security.Cryptography.CngKey]::Open($NomCle, $Fournisseur, $CleDuPC)
        $module = Read-Module $cle
        if ($Connu -ne '' -and [Convert]::ToBase64String($module) -eq $Connu) { $cle.Dispose(); return $module }
        $cle.Delete()
    }
    $p = New-Object System.Security.Cryptography.CngKeyCreationParameters
    $p.Provider = $Fournisseur
    $p.KeyCreationOptions = [System.Security.Cryptography.CngKeyCreationOptions]::MachineKey
    $p.ExportPolicy = [System.Security.Cryptography.CngExportPolicies]::None
    $p.KeyUsage = [System.Security.Cryptography.CngKeyUsages]::Signing
    $p.Parameters.Add((New-Object System.Security.Cryptography.CngProperty('Length', [BitConverter]::GetBytes(3072), [System.Security.Cryptography.CngPropertyOptions]::None)))
    $cle = [System.Security.Cryptography.CngKey]::Create((New-Object System.Security.Cryptography.CngAlgorithm('RSA')), $NomCle, $p)
    try {
        # Système et administrateurs : tout ; Service local : lire, donc signer ; personne d'autre
        $droits = New-Object System.Security.AccessControl.RawSecurityDescriptor('D:P(A;;GAFA;;;SY)(A;;GAFA;;;BA)(A;;GRFR;;;LS)')
        $octets = New-Object byte[] $droits.BinaryLength
        $droits.GetBinaryForm($octets, 0)
        $dacl = [Enum]::ToObject([System.Security.Cryptography.CngPropertyOptions], 4)
        $cle.SetProperty((New-Object System.Security.Cryptography.CngProperty('Security Descr', $octets, $dacl)))
        return (Read-Module $cle)
    } finally { $cle.Dispose() }
}

# Code court affiché ici et dans la console : il prouve que c'est bien ce PC qui s'annonce.
function Get-CodeCourt([byte[]]$Module) {
    $empreinte = [System.Security.Cryptography.SHA256]::Create().ComputeHash($Module)
    $bits = ''
    for ($i = 0; $i -lt 5; $i++) { $bits += [Convert]::ToString($empreinte[$i], 2).PadLeft(8, '0') }
    $code = ''
    for ($i = 0; $i -lt 40; $i += 5) { $code += 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[[Convert]::ToInt32($bits.Substring($i, 5), 2)] }
    return $code.Substring(0, 4) + '-' + $code.Substring(4)
}

# =============================================================================
# Lecture de l'état de Windows : chaque partie est indépendante, un échec laisse « null »
# =============================================================================

$NonLus = New-Object 'System.Collections.Generic.List[string]'
function Read-Partie([string]$Nom, [scriptblock]$Lecture) {
    try { [void](& $Lecture) } catch { $NonLus.Add($Nom + ' : ' + ([string]$_.Exception.Message).Trim()) }
}

# Un antivirus d'un autre éditeur est déclaré actif : celui de Microsoft est alors arrêté, c'est normal
function Test-AutreAntivirus {
    try { $declares = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct) } catch { return $false }
    return @($declares | Where-Object { ([int64]$_.productState -band 0xF000) -eq 0x1000 -and ([int64]$_.productState -band 0xF00) -ne 0x100 }).Count -gt 0
}

# Date du dernier correctif cumulatif installé. Windows en garde la liste (des milliers de clés) : relue une fois par jour.
function Get-DateCorrectif($Memoire, [string]$Version) {
    if ($Memoire.correctif.version -eq $Version -and (Get-Unix) - $Memoire.correctif.lu -lt 86400) { return $Memoire.correctif.date }
    $date = $null
    $paquets = $Registre.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages')
    foreach ($nom in $paquets.GetSubKeyNames()) {
        if (-not $nom.StartsWith('Package_for_RollupFix', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $paquet = $paquets.OpenSubKey($nom)
        if ([int]$paquet.GetValue('CurrentState', 0) -eq 112) { # 112 : installé
            $haut = [int64]$paquet.GetValue('InstallTimeHigh', 0)
            $bas = [int64]$paquet.GetValue('InstallTimeLow', 0)
            if ($bas -lt 0) { $bas += 4294967296 }
            $installe = ConvertTo-Unix ([DateTime]::FromFileTimeUtc($haut * 4294967296 + $bas))
            if ($null -ne $installe -and ($null -eq $date -or $installe -gt $date)) { $date = $installe }
        }
        $paquet.Close()
    }
    $paquets.Close()
    $Memoire.correctif = @{ version = $Version; lu = Get-Unix; date = $date }
    return $date
}

function Get-Etat($Memoire) {
    $defender = 'root/Microsoft/Windows/Defender'
    $etat = [ordered]@{
        type = 'report'; seq = 0; ts = 0; agent = $VersionAgent; name = [System.Net.Dns]::GetHostName(); up = $null; laptop = $false
        net = @(); os = $null; av = $null; fwp = $null; def = $null; threats = @(); excl = $null; fw = $null; wu = $null; sys = $null
    }

    Read-Partie 'version de Windows' {
        $cle = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $windows = Get-CimInstance -ClassName Win32_OperatingSystem
        $etat.os = [ordered]@{
            name = [string]$windows.Caption; version = [string](Read-Registre $cle 'DisplayVersion'); build = [int](Read-Registre $cle 'CurrentBuild')
            rev = [int](Read-Registre $cle 'UBR'); edition = [string](Read-Registre $cle 'EditionID'); server = ([int]$windows.ProductType -ne 1)
            installed = (ConvertTo-Unix $windows.InstallDate)
        }
        $etat.up = [Math]::Max([int64]0, [int64]((Get-Date) - $windows.LastBootUpTime).TotalSeconds)
    }
    Read-Partie 'type de PC' {
        $pc = Get-CimInstance -ClassName Win32_ComputerSystem
        $chassis = @(Get-CimInstance -ClassName Win32_SystemEnclosure | ForEach-Object { $_.ChassisTypes })
        $etat.laptop = ([int]$pc.PCSystemType -eq 2 -or @($chassis | Where-Object { @(8, 9, 10, 14, 30, 31, 32) -contains [int]$_ }).Count -gt 0)
    }
    Read-Partie 'cartes réseau' {
        $cartes = @(foreach ($carte in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            $mac = [string]$carte.GetPhysicalAddress()
            if ($mac -notmatch '^[0-9A-F]{12}$' -or $carte.Description -match 'Bluetooth|Wi-Fi Direct|Loopback|Teredo') { continue }
            $ip = @($carte.GetIPProperties().UnicastAddresses | Where-Object { $_.Address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } | ForEach-Object { [string]$_.Address })
            [ordered]@{ mac = ($mac -replace '(..)(?=.)', '$1-'); ip = $(if ($ip.Count) { $ip[0] } else { '' }) }
        })
        $etat.net = @(@($cartes | Where-Object { $_.ip -ne '' }) + @($cartes | Where-Object { $_.ip -eq '' }) | Select-Object -First 12)
    }

    # Microsoft Defender redémarre pendant ses propres mises à jour : une réponse anormale n'est retenue que si elle dure
    for ($essai = 1; ; $essai++) {
        $d = $null
        $echec = $null
        try { $d = Get-CimInstance -Namespace $defender -ClassName MSFT_MpComputerStatus } catch { $echec = $_ }
        if ($essai -ge 4 -or ($null -eq $echec -and ($null -eq $d -or [bool]$d.RealTimeProtectionEnabled)) -or (Test-AutreAntivirus)) { break }
        Start-Sleep -Seconds 15
    }
    # Centre de sécurité de Windows : tous les antivirus et pare-feu déclarés (Windows Server n'en a pas)
    if ($null -eq $etat.os -or -not $etat.os.server) {
        foreach ($liste in @(@('av', 'AntiVirusProduct', 'antivirus déclarés'), @('fwp', 'FirewallProduct', 'pare-feu déclarés'))) {
            Read-Partie $liste[2] {
                $etat[$liste[0]] = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName $liste[1] | ForEach-Object { [ordered]@{ name = [string]$_.displayName; state = [int64]$_.productState } })
            }
        }
    }
    Read-Partie 'Microsoft Defender' {
        if ($null -ne $echec) { throw $echec }
        if ($null -ne $d) {
            $analyses = @(@($d.QuickScanEndTime, $d.FullScanEndTime) | ForEach-Object { ConvertTo-Unix $_ } | Where-Object { $null -ne $_ } | Sort-Object -Descending)
            $etat.def = [ordered]@{
                mode = [string]$d.AMRunningMode; service = [bool]$d.AMServiceEnabled; on = [bool]$d.AntivirusEnabled; realtime = [bool]$d.RealTimeProtectionEnabled
                tamper = [bool]$d.IsTamperProtected; sig = (ConvertTo-Unix $d.AntivirusSignatureLastUpdated); scan = $(if ($analyses.Count) { $analyses[0] } else { $null })
            }
        }
    }
    # Menaces : le nom que Microsoft leur donne, la date et le résultat ; ni le fichier, ni le programme, ni l'utilisateur
    if ($null -ne $etat.def) {
        Read-Partie 'menaces' {
            $connues = @{}
            foreach ($m in @(Get-CimInstance -Namespace $defender -ClassName MSFT_MpThreat)) { $connues[[string]$m.ThreatID] = $m }
            $vues = @(foreach ($x in @(Get-CimInstance -Namespace $defender -ClassName MSFT_MpThreatDetection)) {
                $m = $connues[[string]$x.ThreatID]
                [ordered]@{
                    id = [int64]$x.ThreatID; name = $(if ($null -ne $m) { [string]$m.ThreatName } else { 'Menace n° ' + $x.ThreatID }); sev = $(if ($null -ne $m) { [int]$m.SeverityID } else { 0 })
                    ts = (ConvertTo-Unix $x.InitialDetectionTime); changed = (ConvertTo-Unix $x.LastThreatStatusChangeTime); status = [int]$x.ThreatStatusID
                    active = ($null -ne $m -and [bool]$m.IsActive)
                }
            })
            $etat.threats = @($vues | Sort-Object -Property @{ Expression = { [int64]$_.changed } } -Descending | Select-Object -First 20)
        }
        # Exclusions ajoutées depuis une semaine : leur nombre et la date, jamais les dossiers
        Read-Partie 'exclusions' {
            $question = New-Object System.Diagnostics.Eventing.Reader.EventLogQuery('Microsoft-Windows-Windows Defender/Operational',
                [System.Diagnostics.Eventing.Reader.PathType]::LogName, '*[System[(EventID=5007) and TimeCreated[timediff(@SystemTime) <= 604800000]]]')
            $question.ReverseDirection = $true
            $journal = New-Object System.Diagnostics.Eventing.Reader.EventLogReader($question)
            $nombre = 0
            $derniere = 0
            try {
                for ($i = 0; $i -lt 300; $i++) {
                    $evenement = $journal.ReadEvent()
                    if ($null -eq $evenement) { break }
                    $valeurs = @{}
                    foreach ($donnee in @(([xml]$evenement.ToXml()).Event.EventData.Data)) { $valeurs[[string]$donnee.Name] = [string]$donnee.InnerText }
                    if ($valeurs['New Value'] -like '*\Exclusions\*' -and [string]$valeurs['Old Value'] -eq '') {
                        $nombre++
                        if ($derniere -eq 0) { $derniere = ConvertTo-Unix $evenement.TimeCreated }
                    }
                    $evenement.Dispose()
                }
            } finally { $journal.Dispose() }
            $etat.excl = [ordered]@{ count = $nombre; ts = $derniere }
        }
    }

    Read-Partie 'pare-feu' {
        $actif = [string](Get-Service -Name mpssvc).Status -eq 'Running'
        $pareFeu = $null
        if ($actif) { $pareFeu = New-Object -ComObject HNetCfg.FwPolicy2 }
        $fw = [ordered]@{ active = $(if ($actif) { [int]$pareFeu.CurrentProfileTypes } else { 7 }) }
        foreach ($profil in @(@('domain', 1, 'DomainProfile'), @('private', 2, 'PrivateProfile'), @('public', 4, 'PublicProfile'))) {
            $on = $false
            $ouvert = $false
            if ($actif) {
                $on = [bool]$pareFeu.FirewallEnabled($profil[1])
                $ouvert = [int]$pareFeu.DefaultInboundAction($profil[1]) -eq 1
                # une stratégie l'emporte sur le réglage de ce PC (1 : bloquer, 0 : laisser entrer)
                $strategie = 'SOFTWARE\Policies\Microsoft\WindowsFirewall\' + $profil[2]
                $impose = Read-Registre $strategie 'EnableFirewall'
                if ($null -ne $impose) { $on = [int]$impose -ne 0 }
                $impose = Read-Registre $strategie 'DefaultInboundAction'
                if ($null -ne $impose) { $ouvert = [int]$impose -eq 0 }
            }
            $fw[$profil[0]] = [ordered]@{ on = $on; open = $ouvert }
        }
        $etat.fw = $fw
    }

    Read-Partie 'mises à jour' {
        $wu = [ordered]@{ patch = $null; search = $null; reboot = $false; paused = $null; off = $false; manual = $false }
        $etat.wu = $wu
        $wu.off = [int](Read-Registre 'SYSTEM\CurrentControlSet\Services\wuauserv' 'Start') -eq 4
        $strategie = 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
        $wu.manual = ([int](Read-Registre $strategie 'NoAutoUpdate') -eq 1 -or @(2, 3) -contains [int](Read-Registre $strategie 'AUOptions'))
        $pause = [string](Read-Registre 'SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'PauseUpdatesExpiryTime')
        $fin = [DateTimeOffset]::MinValue
        if ($pause -ne '' -and [DateTimeOffset]::TryParse($pause, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$fin)) { $wu.paused = $fin.ToUnixTimeSeconds() }
        $wu.reboot = ((Test-Registre 'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
            (Test-Registre 'SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'))
        Read-Partie 'dernier correctif' { $wu.patch = Get-DateCorrectif $Memoire ([string]$etat.os.build + '.' + [string]$etat.os.rev) }
        if (-not $wu.off) {
            Read-Partie 'dernière recherche de mises à jour' {
                $recherche = (New-Object -ComObject Microsoft.Update.AutoUpdate).Results.LastSearchSuccessDate
                if ($null -ne $recherche) { $wu.search = ConvertTo-Unix ([DateTime]::SpecifyKind([DateTime]$recherche, [System.DateTimeKind]::Utc)) }
            }
        }
    }

    Read-Partie 'réglages' {
        $sys = [ordered]@{ uac = $null; ask = $null; smb1 = $null; rdp = $null; nla = $null; secureboot = $null; encrypted = $null; disk = $null; free = $null }
        $etat.sys = $sys
        $cle = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
        $valeur = Read-Registre $cle 'EnableLUA'
        $sys.uac = ($null -eq $valeur -or [int]$valeur -ne 0)
        $valeur = Read-Registre $cle 'ConsentPromptBehaviorAdmin'
        $sys.ask = ($null -eq $valeur -or [int]$valeur -ne 0)
        # SMBv1 : pilotes présents seulement si cette ancienne fonctionnalité est installée (4 : désactivé)
        $sys.smb1 = $false
        foreach ($pilote in @('mrxsmb10', 'srv')) {
            $valeur = Read-Registre ('SYSTEM\CurrentControlSet\Services\' + $pilote) 'Start'
            if ($null -ne $valeur -and [int]$valeur -ne 4) { $sys.smb1 = $true }
        }
        $cle = 'SYSTEM\CurrentControlSet\Control\Terminal Server'
        $strategie = 'SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
        $valeur = Read-Registre $strategie 'fDenyTSConnections'
        if ($null -eq $valeur) { $valeur = Read-Registre $cle 'fDenyTSConnections' }
        $sys.rdp = ($null -ne $valeur -and [int]$valeur -eq 0)
        $valeur = Read-Registre $strategie 'UserAuthentication'
        if ($null -eq $valeur) { $valeur = Read-Registre ($cle + '\WinStations\RDP-Tcp') 'UserAuthentication' }
        if ($null -ne $valeur) { $sys.nla = [int]$valeur -ne 0 }
        $valeur = Read-Registre 'SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled'
        if ($null -ne $valeur) { $sys.secureboot = [int]$valeur -ne 0 }
        $disque = New-Object System.IO.DriveInfo($env:SystemDrive)
        $sys.disk = $disque.TotalSize
        $sys.free = $disque.AvailableFreeSpace
        Read-Partie 'chiffrement du disque' {
            $volume = Get-CimInstance -Namespace root/cimv2/Security/MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume -Filter ("DriveLetter='" + $env:SystemDrive + "'")
            if ($null -ne $volume) { $sys.encrypted = [int]$volume.ProtectionStatus -eq 1 }
        }
    }
    return $etat
}

# =============================================================================
# Envoi (tâche planifiée, compte Service local)
# =============================================================================

$Phrases = @{
    0 = 'Reçu par la console.'
    10 = 'Reçu. La console attend votre accord : ouvrez-y « Mes PC », comparez le code ci-dessus, puis cliquez sur « Accepter ».'
    11 = 'Ce PC a été refusé dans la console. Pour changer d''avis : « Mes PC », puis « Accepter finalement ».'
    12 = 'La console ne répond pas : le PC serveur est éteint, ou ce PC n''est pas chez vous.'
    13 = 'Rien n''est parti : ce PC n''est pas sur le réseau de la maison. S''il y est (box ou répéteur remplacé), relancez ici Sentinelle-XDR-Setup.exe.'
    14 = 'La console est trop ancienne pour recevoir l''état des PC : lancez Sentinelle-XDR-Setup.exe sur le PC serveur.'
}
$script:CodeSortie = 1

function Read-Memoire {
    $memoire = @{ seq = [int64]0; essai = [int64]0; recu = [int64]0; resultats = @(); correctif = @{ version = ''; lu = [int64]0; date = $null } }
    $lu = Read-Json $FichierMemoire
    if ($null -ne $lu) {
        try {
            foreach ($nom in @('seq', 'essai', 'recu')) { $memoire[$nom] = [int64]$lu.$nom }
            $memoire.resultats = @($lu.resultats | ForEach-Object { [string]$_ })
            if ($null -ne $lu.correctif.date) { $memoire.correctif = @{ version = [string]$lu.correctif.version; lu = [int64]$lu.correctif.lu; date = [int64]$lu.correctif.date } }
        } catch { }
    }
    return $memoire
}

function Format-Date([int64]$Secondes) {
    if ($Secondes -le 0) { return 'jamais' }
    return [DateTimeOffset]::FromUnixTimeSeconds($Secondes).LocalDateTime.ToString('dd/MM/yyyy HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
}

# Le fichier que chacun peut lire sur ce PC, par le menu Démarrer
function Write-Lisible($Reglages, $Memoire, [string]$Resultat) {
    $avant = @(
        'ÉTAT DE CE PC ENVOYÉ À SENTINELLE XDR', '',
        ('Code de ce PC : ' + [string]$Reglages.code),
        ('Console : ' + [string]$Reglages.serveur),
        ('Dernier essai : ' + (Format-Date $Memoire.essai)),
        ('Résultat : ' + $Resultat),
        ('Dernier envoi reçu : ' + (Format-Date $Memoire.recu)),
        ('Version de l''agent : ' + $VersionAgent), '',
        'L''agent de Sentinelle lit l''état de ce PC et l''envoie à la console de la maison tous les quarts d''heure,',
        'et dès que l''antivirus ou le pare-feu change. Il ne lit ni les fichiers, ni les messages, ni les sites',
        'visités, et n''obéit à aucun ordre. Le texte exact de son dernier envoi est recopié ci-dessous.', '',
        'Pour l''arrêter : Paramètres > Applications > Applications installées > Sentinelle XDR > Désinstaller.', '')
    $apres = @()
    $envoi = @()
    if (Test-Path -LiteralPath $FichierEnvoi) {
        $avant += @('', 'DERNIER ENVOI, MOT POUR MOT', '')
        $envoi = @([System.IO.File]::ReadAllText($FichierEnvoi))
        $apres += @('',
            'name, net : nom et cartes réseau. up : secondes depuis le démarrage. os : version de Windows.',
            'av, fwp : antivirus et pare-feu déclarés à Windows. def : Microsoft Defender. threats : menaces trouvées.',
            'excl : exclusions ajoutées à l''antivirus depuis une semaine. fw : pare-feu. wu : mises à jour.',
            'sys : réglages de sécurité et disque. Dates : secondes depuis le 01/01/1970. null : sans objet, ou non lu.', '')
    }
    if ($NonLus.Count -gt 0) { $apres += @('', 'CE QUE WINDOWS N''A PAS LAISSÉ LIRE', '') + @($NonLus | ForEach-Object { '- ' + $_ }) + @('') }
    $apres += @('', 'DERNIERS ESSAIS', '') + @($Memoire.resultats)
    $insecable = [string][char]160
    $avant = @($avant | ForEach-Object { $_ -replace ' (?=[:;?!»])', $insecable -replace '(?<=«) ', $insecable })
    $apres = @($apres | ForEach-Object { $_ -replace ' (?=[:;?!»])', $insecable -replace '(?<=«) ', $insecable })
    Write-Texte $FichierLisible ((($avant + $envoi + $apres) -join "`r`n") + "`r`n") $true
}

function Send-Etat {
    $reglages = Read-Json $FichierReglages
    $memoire = Read-Memoire
    # deux changements rapprochés (antivirus, puis pare-feu) ne font qu'un envoi : la tâche attend, puis lit l'état
    $ecoule = (Get-Unix) - $memoire.essai
    if ($ecoule -ge 0 -and $ecoule -lt 60 -and $memoire.essai -gt [int64]$reglages.installe) { Start-Sleep -Seconds (60 - $ecoule) }
    $memoire.essai = Get-Unix
    $detail = ''
    try {
        $adresse = [Uri][string]$reglages.serveur
        if (-not (Test-Joignable $adresse)) { $script:CodeSortie = 12 }
        else {
            $chemin = Get-Chemin $adresse
            if (-not $chemin.Local -and @($chemin.Reperes | Where-Object { @($reglages.reperes) -contains $_ }).Count -eq 0) { $script:CodeSortie = 13 }
            else {
                $etat = Get-Etat $memoire
                $memoire.seq = [Math]::Max($memoire.seq + 1, [int64](Get-Unix))
                $etat.seq = $memoire.seq
                $etat.ts = [int64](Get-Unix)
                $texte = ConvertTo-JsonLisible $etat
                Write-Texte $FichierEnvoi $texte
                Write-Texte $FichierMemoire (ConvertTo-JsonLisible $memoire) # le numéro ne resservira pas, même si l'envoi est coupé
                $r = Send-Message ([string]$reglages.serveur) $texte ([string]$reglages.n)
                if ($r.Http -eq 200 -and $r.Json.ok -eq $true) { $script:CodeSortie = 0 }
                elseif ($r.Http -eq 202) { $script:CodeSortie = 10 }
                elseif ($r.Http -eq 403 -and [string]$r.Json.code -eq 'refused') { $script:CodeSortie = 11 }
                elseif ($r.Http -eq 0) { $script:CodeSortie = 12 }
                elseif ($r.Http -eq 401 -or $r.Http -eq 404) { $script:CodeSortie = 14 }
                else {
                    $script:CodeSortie = 15
                    if ($r.Http -eq -1) { $detail = 'Ce PC ne fait pas confiance au certificat https de la console : installez-le ici (guide, chapitre HTTPS), ou relancez l''installateur avec l''adresse en http://.' }
                    elseif ([string]$r.Json.error -ne '') { $detail = 'La console répond : ' + [string]$r.Json.error }
                    else { $detail = 'Réponse inattendue de la console (code HTTP ' + $r.Http + ').' }
                }
                if (@(0, 10) -contains $script:CodeSortie) { $memoire.recu = $memoire.essai }
            }
        }
    } catch {
        $script:CodeSortie = 1
        $detail = 'Erreur de l''agent : ' + ([string]$_.Exception.Message).Trim() + ' (ligne ' + $_.InvocationInfo.ScriptLineNumber + ')'
    }
    if ($detail -eq '') { $detail = $Phrases[$script:CodeSortie] }
    $memoire.resultats = @(@((Format-Date $memoire.essai) + '  ' + $detail) + $memoire.resultats | Select-Object -First 12)
    Write-Texte $FichierMemoire (ConvertTo-JsonLisible $memoire)
    Write-Lisible $reglages $memoire $detail
}

# =============================================================================
# Installation et retrait (administrateur)
# =============================================================================

$script:Progression = $null
function Write-Suivi([string]$Texte) {
    Write-Host $Texte
    if ($null -ne $script:Progression) { $script:Progression.WriteLine($Texte) }
}

function Get-DefinitionTache {
    $journaux = @(
        @('Microsoft-Windows-Windows Defender/Operational', @(1006, 1116, 1117, 1118, 1119, 5000, 5001, 5010, 5012)), # menaces, protection coupée ou remise
        @('Microsoft-Windows-Windows Firewall With Advanced Security/Firewall', @(2003, 2082))                          # pare-feu coupé ou remis
    )
    $evenements = ''
    foreach ($journal in $journaux) {
        $numeros = @($journal[1] | ForEach-Object { 'EventID=' + $_ }) -join ' or '
        $question = '<QueryList><Query Id="0" Path="' + $journal[0] + '"><Select Path="' + $journal[0] + '">*[System[(' + $numeros + ')]]</Select></Query></QueryList>'
        $evenements += '<EventTrigger><Enabled>true</Enabled><Subscription>' + [System.Security.SecurityElement]::Escape($question) + '</Subscription><Delay>PT20S</Delay></EventTrigger>'
    }
    $arguments = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "' + $FichierAgent + '"'
    $description = 'Envoie à la console de la maison l''état de ce PC : antivirus, pare-feu, mises à jour. Lecture seule. Le contenu envoyé se lit dans le menu Démarrer : « ' + $NomRaccourci + ' ».'
    return '<?xml version="1.0" encoding="UTF-16"?><Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">' +
        '<RegistrationInfo><Author>Sentinelle XDR</Author><Description>' + [System.Security.SecurityElement]::Escape($description) + '</Description></RegistrationInfo><Triggers>' +
        '<BootTrigger><Enabled>true</Enabled><Delay>PT3M</Delay></BootTrigger>' +
        '<TimeTrigger><Repetition><Interval>PT15M</Interval><StopAtDurationEnd>false</StopAtDurationEnd></Repetition><StartBoundary>' +
        (Get-Date).AddMinutes(15).ToString('s', [System.Globalization.CultureInfo]::InvariantCulture) + '</StartBoundary><Enabled>true</Enabled></TimeTrigger>' + $evenements + '</Triggers>' +
        '<Principals><Principal id="Author"><UserId>S-1-5-19</UserId><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>' + # Service local
        '<Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>' +
        '<StartWhenAvailable>true</StartWhenAvailable><ExecutionTimeLimit>PT5M</ExecutionTimeLimit><Priority>7</Priority><Enabled>true</Enabled></Settings>' +
        '<Actions Context="Author"><Exec><Command>' + [System.Security.SecurityElement]::Escape((Join-Path $PSHOME 'powershell.exe')) + '</Command><Arguments>' +
        [System.Security.SecurityElement]::Escape($arguments) + '</Arguments></Exec></Actions></Task>'
}

function Remove-Tache {
    if ($null -eq (Get-ScheduledTask -TaskName $NomTache -ErrorAction SilentlyContinue)) { return }
    Stop-ScheduledTask -TaskName $NomTache -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $NomTache -Confirm:$false
}

# Choix retenu par Sentinelle-XDR-Setup.exe, s'il a été utilisé : sa prochaine mise à jour garde l'agent, ou n'en remet pas
function Write-Choix([string]$Agent) {
    if (Test-Registre 'SOFTWARE\Sentinelle XDR') { Set-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Sentinelle XDR' -Name 'Agent' -Value $Agent }
}

function Install-Agent {
    $console = $null
    if (-not [Uri]::TryCreate($Serveur.Trim().TrimEnd('/') + '/', [UriKind]::Absolute, [ref]$console) -or @('http', 'https') -notcontains $console.Scheme -or $console.Query -ne '' -or $console.UserInfo -ne '') {
        throw ('Adresse de console incorrecte : ' + $Serveur + ' (exemple : http://192.168.1.10/xdr/).')
    }
    $adresse = $console.AbsoluteUri

    if (-not (Test-Joignable $console)) { throw ('La console ne répond pas à l''adresse ' + $adresse + '. Allumez le PC serveur, puis relancez.') }
    $session = Invoke-Console ($adresse + 'api.php?action=session')
    if ($session.Http -eq -1) { throw 'Ce PC ne fait pas confiance au certificat https de la console. Installez-le sur ce PC (guide, chapitre HTTPS), ou utilisez l''adresse en http://.' }
    $versionConsole = [string]$session.Json.data.version
    if ($versionConsole -notmatch '^\d+\.\d+\.\d+$') { throw ('Sentinelle ne répond pas à l''adresse ' + $adresse + ' (code HTTP ' + $session.Http + ').') }
    if ([Version]$versionConsole -lt [Version]'1.4.0') {
        throw ('La console est en version ' + $versionConsole + ' : l''état des PC demande la version 1.4.0. Lancez d''abord Sentinelle-XDR-Setup.exe sur le PC serveur.')
    }
    Write-Suivi ('Console ' + $versionConsole + ' trouvée : ' + $adresse)

    $chemin = Get-Chemin $console
    if (-not $chemin.Local -and $chemin.Reperes.Count -eq 0) {
        throw 'Ce PC ne voit pas directement la console sur le réseau de la maison (VPN actif, ou réseau invité ?). Coupez le VPN ou changez de réseau, puis relancez.'
    }

    New-Item -ItemType Directory -Path $Dossier -Force | Out-Null
    if ($PSCommandPath -ne $FichierAgent) { [System.IO.File]::WriteAllBytes($FichierAgent, [System.IO.File]::ReadAllBytes($PSCommandPath)) }
    Remove-Tache

    # Seul dossier ouvert à l'agent, créé avec ses droits. Un lien mis à sa place mènerait l'installateur ailleurs : il est retiré.
    if ((Test-Path -LiteralPath $DossierEtat) -and ([System.IO.File]::GetAttributes($DossierEtat) -band [System.IO.FileAttributes]::ReparsePoint)) { [System.IO.Directory]::Delete($DossierEtat) }
    if (-not (Test-Path -LiteralPath $DossierEtat)) {
        $droits = New-Object System.Security.AccessControl.DirectorySecurity
        # Système et administrateurs : tout ; Service local : modifier ; utilisateurs : lire
        $droits.SetSecurityDescriptorSddlForm('D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1301bf;;;LS)(A;OICI;0x1200a9;;;BU)')
        [void][System.IO.Directory]::CreateDirectory($DossierEtat, $droits)
    }

    $ancien = Read-Json $FichierReglages
    $module = Initialize-Cle ([string]$ancien.n)
    $code = Get-CodeCourt $module
    $reglages = [ordered]@{
        serveur = $adresse; reperes = @($chemin.Reperes); code = $code; version = $VersionAgent; installe = (Get-Unix); n = [Convert]::ToBase64String($module)
    }
    Write-Texte $FichierReglages (ConvertTo-JsonLisible $reglages)
    Write-Suivi ('Code de ce PC : ' + $code)

    Register-ScheduledTask -TaskName $NomTache -Xml (Get-DefinitionTache) -Force | Out-Null
    $raccourci = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('CommonPrograms')) ($NomRaccourci + '.lnk')))
    $raccourci.TargetPath = Join-Path $env:windir 'System32\notepad.exe'
    $raccourci.Arguments = '"' + $FichierLisible + '"'
    $raccourci.Description = 'Ce que ce PC envoie à la console de la maison'
    $raccourci.Save()
    Write-Choix '1'
    Write-Suivi ('Tâche « ' + $NomTache + ' » programmée tous les quarts d''heure (compte Service local)')

    Write-Suivi 'Premier envoi en cours...'
    Start-ScheduledTask -TaskName $NomTache
    $limite = (Get-Date).AddSeconds(150)
    do {
        Start-Sleep -Milliseconds 500
        $resultat = [int64](Get-ScheduledTaskInfo -TaskName $NomTache).LastTaskResult
    } while (@(267009, 267011, 267045) -contains $resultat -and (Get-Date) -lt $limite) # en cours, pas encore lancée, en file d'attente
    $script:Resume.Resultat = $resultat
    $script:Resume.Code = $code
    $script:Resume.Message = $Phrases[[int]($resultat -band 0xFFFF)]
    if (@(0, 10, 11, 12, 13, 14) -notcontains $resultat) {
        $script:Resume.Message = 'Windows n''a pas pu lancer l''agent (résultat ' + $resultat + ').'
        $memoire = Read-Memoire
        if ($memoire.essai -ge $reglages.installe -and $memoire.resultats.Count -gt 0) { $script:Resume.Message = $memoire.resultats[0] -replace '^[\d/]+ [\d:]+  ', '' }
    }
    Write-Suivi $script:Resume.Message
}

function Uninstall-Agent {
    Write-Choix '0'
    Remove-Tache
    Write-Suivi 'Tâche planifiée retirée'
    $reglages = Read-Json $FichierReglages
    if ($null -ne $reglages) {
        # au revoir signé : la console sait que l'agent a été retiré, et ne le croit pas seulement silencieux
        try {
            $adresse = [Uri][string]$reglages.serveur
            $prevenue = $false
            if (Test-Joignable $adresse) {
                $chemin = Get-Chemin $adresse
                if ($chemin.Local -or @($chemin.Reperes | Where-Object { @($reglages.reperes) -contains $_ }).Count -gt 0) {
                    $numero = [Math]::Max((Read-Memoire).seq + 1, [int64](Get-Unix))
                    $texte = ConvertTo-JsonLisible ([ordered]@{ type = 'bye'; seq = $numero; ts = [int64](Get-Unix); agent = $VersionAgent })
                    $prevenue = (Send-Message ([string]$reglages.serveur) $texte ([string]$reglages.n)).Http -eq 200
                }
            }
            if ($prevenue) { Write-Suivi 'Console prévenue' } else { Write-Suivi 'Console injoignable : dans « Mes PC », retirez ce PC de la liste.' }
        } catch { Write-Suivi ('Console non prévenue : ' + $_.Exception.Message) }
    }
    if ([System.Security.Cryptography.CngKey]::Exists($NomCle, $Fournisseur, $CleDuPC)) {
        [System.Security.Cryptography.CngKey]::Open($NomCle, $Fournisseur, $CleDuPC).Delete()
        Write-Suivi 'Clé de signature effacée'
    }
    # fichiers connus un par un, jamais un dossier entier : un lien placé dans « etat » ne doit rien effacer ailleurs
    foreach ($fichier in @($FichierMemoire, $FichierEnvoi, $FichierLisible, $FichierReglages, $FichierAgent, (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) ($NomRaccourci + '.lnk')))) {
        if (Test-Path -LiteralPath $fichier) { [System.IO.File]::Delete($fichier) }
    }
    foreach ($vide in @($DossierEtat, $Dossier)) {
        if (Test-Path -LiteralPath $vide) { try { [System.IO.Directory]::Delete($vide) } catch { Write-Suivi ('Dossier conservé : ' + $vide) } }
    }
    Write-Suivi 'Agent retiré'
}

# =============================================================================

if (-not $Installer -and -not $Desinstaller) {
    [void](Send-Etat)
    exit $script:CodeSortie
}

$script:Resume = @{ Resultat = 1; Code = ''; Message = '' }
if ($Rapport -ne '') {
    if (-not (Test-Path -LiteralPath $Rapport)) { New-Item -ItemType Directory -Path $Rapport -Force | Out-Null }
    # partagé en lecture et en écriture : l'assistant garde ce fichier ouvert
    $flux = New-Object System.IO.FileStream((Join-Path $Rapport 'progression.txt'), [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite)
    $script:Progression = New-Object System.IO.StreamWriter($flux, [System.Text.Encoding]::Unicode)
    $script:Progression.AutoFlush = $true
}
try {
    $moi = New-Object System.Security.Principal.WindowsPrincipal([System.Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $moi.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator) -or -not [Environment]::Is64BitProcess) {
        throw 'Ouvrez Windows PowerShell (64 bits) en tant qu''administrateur, puis relancez cette commande.'
    }
    if ($Installer) { Install-Agent } else { Uninstall-Agent }
    $script:CodeSortie = 0
} catch {
    $script:CodeSortie = 1
    $script:Resume.Resultat = 1
    $script:Resume.Message = ([string]$_.Exception.Message).Trim()
    Write-Suivi $script:Resume.Message
} finally {
    if ($Rapport -ne '') {
        $ini = @('[Agent]', ('Resultat=' + $script:Resume.Resultat), ('Code=' + $script:Resume.Code), ('Message=' + ($script:Resume.Message -replace '\s+', ' ')))
        [System.IO.File]::WriteAllText((Join-Path $Rapport 'agent.ini'), (($ini -join "`r`n") + "`r`n"), [System.Text.Encoding]::Unicode)
        $script:Progression.Close()
    }
}
exit $script:CodeSortie
