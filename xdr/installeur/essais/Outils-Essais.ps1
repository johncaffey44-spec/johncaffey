<#
    Outils communs aux essais automatiques sur Windows : contrôles, journaux, requêtes, faux serveur Sentinelle, agent, HTTPS.
    Chargé par les quatre essais (Essayer-….ps1), qui fournissent $Dossier et $Resultats.
#>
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
$script:Echecs = New-Object 'System.Collections.Generic.List[string]'

$script:Depart = [System.Diagnostics.Stopwatch]::StartNew()
function Titre([string]$Texte) { Write-Host ''; Write-Host ('=== ' + $Texte + ' === ' + [int]$script:Depart.Elapsed.TotalSeconds + ' s') }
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
# Adresse de ce PC, box et carte réseau, par la route vers Internet. Get-NetIPConfiguration dirait la même chose, mais plante
# si une carte réseau apparaît ou disparaît pendant qu'il lit, ce qui arrive sur ces machines.
function Lire-Reseau {
    $route = @(Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' | Where-Object { [string]$_.NextHop -ne '0.0.0.0' } | Sort-Object -Property { [int]$_.RouteMetric + [int]$_.InterfaceMetric })[0]
    $adresse = @(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $route.InterfaceIndex | Where-Object { [string]$_.AddressState -eq 'Preferred' })[0]
    return [pscustomobject]@{ Adresse = [string]$adresse.IPAddress; Box = [string]$route.NextHop; Carte = [int]$route.InterfaceIndex }
}
function Raccourci([string]$Fichier) {
    if (-not (Test-Path -LiteralPath $Fichier)) { return $null }
    return (New-Object -ComObject WScript.Shell).CreateShortcut($Fichier)
}

function Conclure {
    Titre 'Bilan'
    if ($script:Echecs.Count -eq 0) { Write-Host '  Tous les contrôles sont réussis.'; exit 0 }
    Write-Host ('  ' + $script:Echecs.Count + ' contrôle(s) en échec :')
    $script:Echecs | ForEach-Object { Write-Host ('   - ' + $_) }
    exit 1
}

# =============================================================================
# Faux serveur Sentinelle : la version annoncée et la réponse faite aux agents se règlent en cours d'essai
# =============================================================================

function Regler-FauxServeur([string]$Version, [int]$Code = 401, [string]$Reponse = '{"ok":false,"error":"Session expirée : reconnectez-vous.","code":"auth"}') {
    [System.IO.File]::WriteAllLines((Join-Path $script:DossierFaux 'reglage.txt'), @($Version, [string]$Code, $Reponse))
}
# Adresse chiffrée que le faux serveur annonce ('' : aucune), et certificat qu'il donne
function Regler-FauxHttps([string]$Adresse, [byte[]]$Certificat = @()) {
    [System.IO.File]::WriteAllText((Join-Path $script:DossierFaux 'https.txt'), $Adresse)
    [System.IO.File]::WriteAllBytes((Join-Path $script:DossierFaux 'certificat.der'), $Certificat)
}
function Ouvrir-FauxServeur([int]$Port, [int]$PortHttps = 0) {
    $script:DossierFaux = Join-Path $env:RUNNER_TEMP ('faux-serveur-' + $Port)
    New-Item -ItemType Directory -Path $script:DossierFaux -Force | Out-Null
    Regler-FauxServeur '1.2.2'
    Regler-FauxHttps ''
    $script:Faux = Start-Job -ArgumentList $Port, $PortHttps, $script:DossierFaux {
        param($Port, $PortHttps, $Dossier)
        [System.IO.File]::WriteAllText((Join-Path $Dossier 'processus.txt'), [string]$PID)
        $h = New-Object System.Net.HttpListener
        $h.Prefixes.Add('http://+:' + $Port + '/')
        if ($PortHttps -gt 0) { $h.Prefixes.Add('https://+:' + $PortHttps + '/') } # avec le certificat que l'essai a relié à ce port
        $h.Start()
        while ($true) {
            $c = $h.GetContext()
            $reglage = [System.IO.File]::ReadAllLines((Join-Path $Dossier 'reglage.txt'))
            $https = [System.IO.File]::ReadAllText((Join-Path $Dossier 'https.txt'))
            $secure = 'null'
            if ($https -ne '') { $secure = '{"url":"' + $https + '","ok":true}' }
            $texte = '{"ok":true,"data":{"needs_setup":false,"setup_allowed":false,"authenticated":false,"version":"' + $reglage[0] + '","secure":' + $secure + '}}'
            if ($c.Request.Url.Query -eq '?action=certificat') {
                $octets = [System.IO.File]::ReadAllBytes((Join-Path $Dossier 'certificat.der'))
                $c.Response.ContentType = 'application/x-x509-ca-cert'
                $c.Response.OutputStream.Write($octets, 0, $octets.Length)
                $c.Response.Close()
                continue
            }
            if ($c.Request.HttpMethod -eq 'POST') {
                $lecteur = New-Object System.IO.StreamReader($c.Request.InputStream)
                [System.IO.File]::WriteAllText((Join-Path $Dossier 'message.json'), $lecteur.ReadToEnd())
                $c.Response.StatusCode = [int]$reglage[1]
                $texte = $reglage[2]
            }
            $octets = [System.Text.Encoding]::UTF8.GetBytes($texte)
            $c.Response.ContentType = 'application/json; charset=utf-8'
            $c.Response.OutputStream.Write($octets, 0, $octets.Length)
            $c.Response.Close()
        }
    }
    $limite = (Get-Date).AddSeconds(60)
    while ((Demander ('http://localhost:' + $Port + '/xdr/')).Code -ne 200 -and (Get-Date) -lt $limite) { Start-Sleep -Seconds 1 }
}
# Arrête le processus lui-même : Stop-Job attend deux minutes que la lecture en cours rende la main
function Fermer-FauxServeur {
    Stop-Process -Id ([int][System.IO.File]::ReadAllText((Join-Path $script:DossierFaux 'processus.txt'))) -Force
    [void](Wait-Job $script:Faux -Timeout 30)
    Remove-Job $script:Faux -Force
}
# Dernier message d'agent reçu par le faux serveur : contenu, et signature vérifiée avec la seule clé publique du message
function Lire-Message {
    $m = [System.IO.File]::ReadAllText((Join-Path $script:DossierFaux 'message.json')) | ConvertFrom-Json
    $donnees = [Convert]::FromBase64String($m.data)
    $cle = New-Object System.Security.Cryptography.RSAParameters
    $cle.Modulus = [Convert]::FromBase64String($m.n)
    $cle.Exponent = [byte[]](1, 0, 1)
    $rsa = New-Object System.Security.Cryptography.RSACng
    $rsa.ImportParameters($cle)
    $signe = [byte[]]([System.Text.Encoding]::ASCII.GetBytes("sentinelle-agent-v1`n") + $donnees)
    return [pscustomobject]@{
        Signe = $rsa.VerifyData($signe, [Convert]::FromBase64String($m.sig), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        Texte = [System.Text.Encoding]::UTF8.GetString($donnees)
        Rapport = [System.Text.Encoding]::UTF8.GetString($donnees) | ConvertFrom-Json
    }
}

# =============================================================================
# Agent
# =============================================================================

$dossierAgent = Join-Path $programme 'agent'
$tacheAgent = 'Sentinelle XDR - Etat du PC'
$raccourciAgent = Join-Path $menu 'État envoyé à Sentinelle.lnk'
$fichierLisible = Join-Path $dossierAgent 'etat\etat-envoye.txt'
$fichierEnvoi = Join-Path $dossierAgent 'etat\dernier-envoi.json'

# Lit un fichier JSON sans gêner l'agent, qui l'écrit peut-être au même moment
function Lire-Json([string]$Chemin) {
    $echec = 'fichier vide'
    for ($essai = 1; $essai -le 25; $essai++) {
        try {
            $flux = New-Object System.IO.FileStream($Chemin, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]'ReadWrite, Delete')
            try { $contenu = (New-Object System.IO.StreamReader($flux)).ReadToEnd() | ConvertFrom-Json } finally { $flux.Close() }
            if ($null -ne $contenu) { return $contenu }
        } catch { $echec = $_.Exception.Message }
        Start-Sleep -Milliseconds 200
    }
    throw ('Lecture impossible : ' + $Chemin + ' (' + $echec + ')')
}
function Lire-Reglages { return (Lire-Json (Join-Path $dossierAgent 'agent.json')) }
function Lire-Memoire { return (Lire-Json (Join-Path $dossierAgent 'etat\memoire.json')) }
function Resultat-Agent { return [int64](Get-ScheduledTaskInfo -TaskName $tacheAgent).LastTaskResult }
function Cle-Agent {
    return [System.Security.Cryptography.CngKey]::Exists('Sentinelle-XDR-Agent', [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider, [System.Security.Cryptography.CngKeyOpenOptions]::MachineKey)
}
function Montrer-Agent {
    if (-not (Test-Path -LiteralPath $fichierLisible)) { Write-Host '  (pas de fichier « État envoyé »)'; return }
    Copy-Item $fichierLisible $Resultats -Force
    Write-Host '::group::État envoyé à Sentinelle'; Write-Host ([System.IO.File]::ReadAllText($fichierLisible)); Write-Host '::endgroup::'
}
# Comptes capables de modifier un fichier ou un dossier, en dehors de Windows lui-même et des administrateurs
function Qui-Modifie([string]$Chemin) {
    $modifier = [int][System.Security.AccessControl.FileSystemRights]'Write, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'
    return (@((Get-Acl -LiteralPath $Chemin).GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]) | Where-Object {
                [string]$_.AccessControlType -eq 'Allow' -and ([int]$_.FileSystemRights -band $modifier) -and
                [string]$_.IdentityReference -notmatch '^(S-1-5-18|S-1-5-32-544|S-1-3-0|S-1-5-80-956008885-.*)$' # Système, Administrateurs, Créateur, TrustedInstaller
            } | ForEach-Object { [string]$_.IdentityReference }) | Sort-Object -Unique) -join ','
}

# Tout ce qui doit être vrai d'un PC où l'agent vient d'être installé ; $Attendu : 0 reçu, 10 en attente d'accord
function Controler-Agent([int64]$Attendu) {
    $resultat = 0
    if ($null -ne (Get-ScheduledTask -TaskName $tacheAgent -ErrorAction SilentlyContinue)) { $resultat = Resultat-Agent } else { $resultat = -1 }
    Verifier ('agent : résultat ' + $Attendu) ($resultat -eq $Attendu) $resultat
    if ($resultat -eq -1) { return }
    $tache = Get-ScheduledTask -TaskName $tacheAgent
    Verifier 'agent : compte Service local, sans droits d''administrateur' ([string]$tache.Principal.UserId -match '^(S-1-5-19|LOCAL SERVICE)$' -and [string]$tache.Principal.RunLevel -eq 'Limited') $tache.Principal.UserId
    Verifier 'agent : démarrage, quart d''heure, antivirus et pare-feu' (@($tache.Triggers).Count -eq 4) @($tache.Triggers).Count
    Verifier 'agent : seuls les administrateurs modifient le programme et ses réglages' ((Qui-Modifie $dossierAgent) -eq '' -and (Qui-Modifie (Join-Path $dossierAgent 'Agent-Sentinelle.ps1')) -eq '' -and (Qui-Modifie (Join-Path $dossierAgent 'agent.json')) -eq '') (Qui-Modifie $dossierAgent)
    Verifier 'agent : Service local n''écrit que dans « etat »' ((Qui-Modifie (Join-Path $dossierAgent 'etat')) -eq 'S-1-5-19') (Qui-Modifie (Join-Path $dossierAgent 'etat'))
    Verifier 'agent : clé de signature présente' (Cle-Agent)
    $l = Raccourci $raccourciAgent
    Verifier 'agent : raccourci « État envoyé à Sentinelle »' ($null -ne $l -and $l.TargetPath -match 'notepad\.exe$' -and $l.Arguments -eq ('"' + $fichierLisible + '"')) ($l.TargetPath + ' ' + $l.Arguments)
    $lisible = [System.IO.File]::ReadAllText($fichierLisible)
    Verifier 'agent : le fichier lisible montre le code et, mot pour mot, le dernier envoi' ($lisible.Contains([string](Lire-Reglages).code) -and $lisible.Contains([System.IO.File]::ReadAllText($fichierEnvoi)))
}
function Controler-SansAgent([string]$Quand) {
    $restes = @()
    if ($null -ne (Get-ScheduledTask -TaskName $tacheAgent -ErrorAction SilentlyContinue)) { $restes += 'tâche' }
    if (Test-Path -LiteralPath $dossierAgent) { $restes += 'dossier' }
    if (Test-Path -LiteralPath $raccourciAgent) { $restes += 'raccourci' }
    if (Cle-Agent) { $restes += 'clé' }
    Verifier ('aucune trace de l''agent ' + $Quand) ($restes.Count -eq 0) ($restes -join ', ')
}

# =============================================================================
# HTTPS de la console
# =============================================================================

function Lister-Autorites { return @(Get-ChildItem -LiteralPath 'Cert:\LocalMachine\Root' | Where-Object { $_.Subject -like 'CN=Sentinelle XDR - *' }) }
# Fichiers où Windows garde les clés du site : leur nom y est écrit en clair. Les nôtres sont lisibles par les administrateurs :
# une clé qui refuse la lecture appartient à un autre programme.
function Lister-ClesHttps {
    $trouvees = @()
    foreach ($f in Get-ChildItem -LiteralPath (Join-Path $env:ProgramData 'Microsoft\Crypto\Keys') -Force) {
        try { $octets = [System.IO.File]::ReadAllBytes($f.FullName) } catch [System.UnauthorizedAccessException] { continue }
        foreach ($codage in [System.Text.Encoding]::Unicode, [System.Text.Encoding]::ASCII) {
            if ($codage.GetString($octets) -match 'Sentinelle-XDR-HTTPS-') { $trouvees += $f; break }
        }
    }
    return $trouvees
}
function Controler-SansHttps([string]$Quand) {
    $restes = @()
    foreach ($c in Get-ChildItem -LiteralPath 'Cert:\LocalMachine\My' | Where-Object { $_.Issuer -like 'CN=Sentinelle XDR - *' }) { $restes += 'certificat ' + $c.Thumbprint }
    foreach ($c in Lister-Autorites) { $restes += 'autorité ' + $c.Thumbprint }
    foreach ($f in Lister-ClesHttps) { $restes += 'clé ' + $f.Name }
    if ($null -ne (Get-ScheduledTask -TaskName 'Sentinelle XDR - Certificat HTTPS' -ErrorAction SilentlyContinue)) { $restes += 'tâche' }
    if ($null -ne (Get-NetFirewallRule -DisplayName 'Sentinelle XDR - HTTPS*' -ErrorAction SilentlyContinue)) { $restes += 'règle de pare-feu' }
    Verifier ('aucune trace du HTTPS ' + $Quand) ($restes.Count -eq 0) ($restes -join ', ')
}

# Processeur consommé jusqu'ici par chaque programme
function Mesurer-Processeur {
    $temps = @{}
    foreach ($p in Get-Process) { $temps[$p.ProcessName] = [double]$temps[$p.ProcessName] + [double]$p.CPU }
    return $temps
}
# Fait passer l'agent tout de suite (la minute d'attente entre deux envois est sautée) ; rend son résultat
function Faire-Passer {
    $enCours = @(267009, 267011, 267045) # en cours, jamais lancée, en file d'attente
    $fichier = Join-Path $dossierAgent 'etat\memoire.json'
    $limite = (Get-Date).AddSeconds(150)
    $avant = Mesurer-Processeur
    $appel = Get-Date
    while ($enCours -contains (Resultat-Agent) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
    [System.IO.File]::WriteAllText($fichier, ([System.IO.File]::ReadAllText($fichier) -replace '"essai": \d+', '"essai": 0'))
    $demande = Get-Date
    Start-ScheduledTask -TaskName $tacheAgent
    do { # l'agent note son essai dès qu'il commence, sauf si Windows le bride (résultat 20)
        Start-Sleep -Milliseconds 700
        $resultat = Resultat-Agent
    } while (($enCours -contains $resultat -or ($resultat -ne 20 -and [int64](Lire-Memoire).essai -eq 0)) -and (Get-Date) -lt $limite)
    $fin = Get-Date
    if (($fin - $appel).TotalSeconds -gt 8) { # passage long : attente voulue de l'agent, ou machine occupée ?
        $apres = Mesurer-Processeur
        $gros = @($apres.Keys | Sort-Object { $apres[$_] - [double]$avant[$_] } -Descending | Select-Object -First 4 | ForEach-Object { $_ + ' ' + ($apres[$_] - [double]$avant[$_]).ToString('0.0') + ' s' })
        Write-Host ('          passage en ' + [int]($fin - $appel).TotalSeconds + ' s : appel ' + $appel.ToString('HH:mm:ss') + ', demande ' + $demande.ToString('HH:mm:ss') + ', lancement ' + (Get-ScheduledTaskInfo -TaskName $tacheAgent).LastRunTime.ToString('HH:mm:ss') +
            ', agent au travail ' + [DateTimeOffset]::FromUnixTimeSeconds([int64](Lire-Memoire).essai).LocalDateTime.ToString('HH:mm:ss') + ', fin ' + $fin.ToString('HH:mm:ss') + ' ; processeur : ' + ($gros -join ', '))
    }
    return $resultat
}
function Dernier-Resultat { return [string](Lire-Memoire).resultats[0] }

# Antivirus et pare-feu comme chez vous : protection en temps réel, définitions du jour, disques surveillés (ces machines les
# excluent en entier). Une seule exclusion reste, celle du programme de GitHub qui pilote la machine : Defender le prend pour un
# cheval de Troie et l'arrête, GitHub perd alors la machine (https://github.com/actions/runner-images/issues/15272).
# Rend l'état de Microsoft Defender.
function Preparer-Protections {
    $pilotes = @(Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -match '\\provjobd[^\\]*$' } | ForEach-Object {
            $_.ExecutablePath; [System.IO.Path]::GetFullPath($_.ExecutablePath); (New-Object -ComObject Scripting.FileSystemObject).GetFile($_.ExecutablePath).ShortPath
        } | Select-Object -Unique)
    if ($pilotes.Count) { Add-MpPreference -ExclusionPath $pilotes -ExclusionProcess $pilotes }
    Write-Host ('  seule exclusion : ' + ($pilotes -join ' ; '))
    Set-MpPreference -DisableRealtimeMonitoring $false
    Remove-MpPreference -ExclusionPath 'C:\', 'D:\'
    Set-NetFirewallProfile -All -Enabled True
    $limite = (Get-Date).AddSeconds(420)
    do { # Defender se met d'abord à jour lui-même, redémarre, puis reçoit les définitions
        $maj = Update-MpSignature -AsJob
        if ($null -eq (Wait-Job $maj -Timeout 180)) { Write-Host '  mise à jour de Defender : toujours en cours après 3 minutes' }
        else { try { Receive-Job $maj -ErrorAction Stop | Out-Null } catch { Write-Host ('  mise à jour de Defender : ' + $_.Exception.Message) } }
        Start-Sleep -Seconds 10
        try { $mp = Get-MpComputerStatus -ErrorAction Stop } catch { $mp = $null }
    } while (($null -eq $mp -or -not $mp.RealTimeProtectionEnabled -or $mp.AntivirusSignatureAge -gt 1) -and (Get-Date) -lt $limite)
    Write-Host ('  Microsoft Defender : ' + $mp.AMRunningMode + ', temps réel ' + $mp.RealTimeProtectionEnabled + ', protégé contre les falsifications ' + $mp.IsTamperProtected + ', définitions ' + $mp.AntivirusSignatureVersion + ' du ' + $mp.AntivirusSignatureLastUpdated)
    return $mp
}
