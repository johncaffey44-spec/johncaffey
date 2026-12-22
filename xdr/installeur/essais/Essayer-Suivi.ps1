<#
    Essai de l'agent avec la vraie console, dans IIS, lancé par .github/workflows/sentinelle-installateur.yml sur des machines
    jetables : accord donné, pare-feu coupé, virus d'essai EICAR, exclusion ajoutée, antivirus coupé, mise à jour, départ de
    l'agent, console en HTTPS avec les commandes du guide.
#>
param(
    [Parameter(Mandatory = $true)][string]$Dossier,   # contient le .exe et le .zip construits
    [string]$Resultats = 'resultats'                  # journaux et fichier « État envoyé »
)
. (Join-Path $PSScriptRoot 'Outils-Essais.ps1')

# Appel à la vraie console, avec la session ouverte par l'essai
function Interroger-Console([string]$Action, $Corps = $null) {
    $options = @{ WebSession = $script:SessionWeb }
    if ($null -ne $Corps) {
        $options.Method = 'Post'; $options.ContentType = 'application/json'; $options.Headers = @{ 'X-CSRF-Token' = $script:Jeton }
        $options.Body = ($Corps | ConvertTo-Json -Compress)
    }
    $r = Demander ($base + 'api.php?action=' + $Action) $options
    try { return ($r.Texte | ConvertFrom-Json).data } catch { return $null }
}
# Lance l'agent avec la commande du guide, depuis le ZIP décompressé ; rend son code de sortie, ses messages restent dans $script:Dit
function Lancer-Agent([string]$Arguments) {
    $rapport = Join-Path $env:TEMP 'rapport-agent'
    $code = Lancer 'powershell.exe' ('-NoProfile -ExecutionPolicy Bypass -File "' + $dossierZip + '\xdr\tools\Agent-Sentinelle.ps1" ' + $Arguments + ' -Rapport "' + $rapport + '"')
    $script:Dit = ([System.IO.File]::ReadAllText((Join-Path $rapport 'progression.txt')) -replace '\s+', ' ').Trim()
    Write-Host ('          ' + $script:Dit)
    return $code
}
function Premier-Pc { return @((Interroger-Console 'pcs').pcs)[0] }
# Attend que la console montre un problème, ou ne le montre plus, sans jamais lancer l'agent ; rend le délai en secondes, -1 si rien ne vient
function Attendre-Probleme([string]$Id, [bool]$Present, [int]$Secondes = 240) {
    $chrono = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        $pc = Premier-Pc
        if ($null -ne $pc -and (@($pc.problems | ForEach-Object { $_.id }) -contains $Id) -eq $Present) { return [int]$chrono.Elapsed.TotalSeconds }
        Start-Sleep -Seconds 3
    } while ($chrono.Elapsed.TotalSeconds -lt $Secondes)
    return -1
}
function Attendre-Alerte([string]$Regle, [int]$Secondes = 240) {
    $chrono = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        $alerte = @((Interroger-Console 'alerts').alerts | Where-Object { $_.rule -eq $Regle })[0]
        if ($null -ne $alerte) { return $alerte }
        Start-Sleep -Seconds 3
    } while ($chrono.Elapsed.TotalSeconds -lt $Secondes)
    return $null
}

# =============================================================================
Titre 'Ce PC'
$os = Get-CimInstance Win32_OperatingSystem
Write-Host ('  ' + $os.Caption + ' ' + $os.Version + ', ' + $env:PROCESSOR_ARCHITECTURE + ', PowerShell ' + $PSVersionTable.PSVersion + ', démarré ' + $os.LastBootUpTime)
$passerelle = @(Get-NetIPConfiguration | Where-Object { $null -ne $_.IPv4DefaultGateway })[0]
$ip = [string]$passerelle.IPv4Address[0].IPAddress
$box = [string]$passerelle.IPv4DefaultGateway[0].NextHop
[void](Preparer-Protections)
$dossierZip = Join-Path $env:RUNNER_TEMP 'zip'
Expand-Archive -LiteralPath $zip -DestinationPath $dossierZip
# clé laissée par une ancienne installation : un autre programme pourrait en avoir gardé une copie
$p = New-Object System.Security.Cryptography.CngKeyCreationParameters
$p.KeyCreationOptions = [System.Security.Cryptography.CngKeyCreationOptions]::MachineKey
$p.ExportPolicy = [System.Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
$p.Parameters.Add((New-Object System.Security.Cryptography.CngProperty('Length', [BitConverter]::GetBytes(3072), [System.Security.Cryptography.CngPropertyOptions]::None)))
$vieille = [System.Security.Cryptography.CngKey]::Create((New-Object System.Security.Cryptography.CngAlgorithm('RSA')), 'Sentinelle-XDR-Agent', $p)
$vieuxModule = [Convert]::ToBase64String((New-Object System.Security.Cryptography.RSACng $vieille).ExportParameters($false).Modulus)
$vieille.Dispose()

# =============================================================================
Titre 'Vraie console : installation en silence, sans demander l''agent'
Verifier 'installation du serveur' ((Lancer $setup '/S /MODE=serveur /BUREAU=0') -eq 0)
Montrer-Journal
Verifier 'aucun agent' (-not (Test-Path $dossierAgent) -and $null -eq (Get-ScheduledTask -TaskName $tacheAgent -ErrorAction SilentlyContinue))
$script:SessionWeb = New-Object Microsoft.PowerShell.Commands.WebRequestSession
$reponse = Demander ($base + 'api.php?action=setup') @{ Method = 'Post'; ContentType = 'application/json'; Body = '{"password":"essai-automatique-44"}'; WebSession = $script:SessionWeb }
$script:Jeton = ($reponse.Texte | ConvertFrom-Json).data.csrf
Verifier 'mot de passe créé' ($script:Jeton -ne '') $reponse.Texte
$diagnostic = @((Interroger-Console 'settings').diag.checks | Where-Object { $_.label -eq 'Extension openssl' })[0]
Verifier 'extension openssl activée dans PHP' $diagnostic.ok

Titre 'Agent ajouté, puis accepté dans la console'
Verifier 'installation de l''agent' ((Lancer $setup '/S /AGENT=1 /BUREAU=0') -eq 0)
Controler-Agent 10
$reglages = Lire-Reglages
Verifier 'une clé laissée par une ancienne installation n''est pas reprise' ($reglages.n.Length -eq $vieuxModule.Length -and $reglages.n -ne $vieuxModule) $reglages.code
$page = Interroger-Console 'pcs'
$attente = @($page.pending)[0]
Verifier 'un seul PC en attente, plus aucun PC de démonstration' (@($page.pending).Count -eq 1 -and @($page.pcs).Count -eq 0) ($page | ConvertTo-Json -Depth 6 -Compress)
Verifier 'même code sur le PC et dans la console' ($attente.code -eq $reglages.code -and $attente.name -eq [System.Net.Dns]::GetHostName()) ([string]$attente.code + ' ' + $reglages.code)
[void](Interroger-Console 'pc_accept' @{ id = $attente.id })
Verifier 'envoi suivant : reçu' ((Faire-Passer) -eq 0) (Dernier-Resultat)
$pc = Premier-Pc
Write-Host ($pc | ConvertTo-Json -Depth 6)
Verifier 'le PC est suivi, et reconnu comme le serveur' ($pc.id -eq $attente.id -and $pc.server -and $pc.status -eq 'active') $pc.status
Verifier 'l''agent est à jour pour cette console' (@($pc.advice | Where-Object { $_ -match 'Agent à mettre à jour' }).Count -eq 0 -and (Lire-Json $fichierEnvoi).agent -eq $page.agent) $page.agent
Verifier 'antivirus et pare-feu en ordre' (@($pc.areas | Where-Object { @('av', 'fw') -contains $_.id -and @('ok', 'low') -contains $_.state }).Count -eq 2) ($pc.areas | ConvertTo-Json -Compress)

# Windows vient peut-être de démarrer : la console laisse dix minutes au pare-feu et à l'antivirus pour se lancer
$reste = 610 - ((Get-Date) - $os.LastBootUpTime).TotalSeconds
if ($reste -gt 0) { Write-Host ('  attente : ' + [int]$reste + ' s'); Start-Sleep -Seconds $reste }

Titre 'Pare-feu coupé, puis remis : la console le voit sans attendre le quart d''heure'
Set-NetFirewallProfile -All -Enabled False
$delai = Attendre-Probleme 'fw_off' $true
Verifier ('pare-feu coupé : vu en ' + $delai + ' s') ($delai -ge 0) (Dernier-Resultat)
Verifier 'alerte « Pare-feu Windows désactivé »' ($null -ne (Attendre-Alerte 'pc_fw_off' 10))
Set-NetFirewallProfile -All -Enabled True
$delai = Attendre-Probleme 'fw_off' $false
Verifier ('pare-feu remis : vu en ' + $delai + ' s') ($delai -ge 0) (Dernier-Resultat)

Titre 'Virus d''essai EICAR'
$dossierVirus = Join-Path $env:SystemDrive 'EssaiVirus'
New-Item -ItemType Directory $dossierVirus | Out-Null
$chrono = [System.Diagnostics.Stopwatch]::StartNew()
try { [System.IO.File]::WriteAllText((Join-Path $dossierVirus 'eicar.com'), ('X5O!P%@AP[4\PZX54(P^)7CC)7}$' + 'EICAR-STANDARD-' + 'ANTIVIRUS-TEST-FILE!$H+H*')) } catch { Write-Host ('  écriture : ' + $_.Exception.Message) }
Start-Sleep -Seconds 2
try { [void][System.IO.File]::ReadAllText((Join-Path $dossierVirus 'eicar.com')) } catch { Write-Host ('  lecture : ' + $_.Exception.Message) }
$alerte = Attendre-Alerte 'pc_threat'
Verifier ('menace signalée en ' + [int]$chrono.Elapsed.TotalSeconds + ' s') ($null -ne $alerte -and $alerte.title -match 'EICAR') (Dernier-Resultat)
Write-Host ('          ' + $alerte.severity + ' | ' + $alerte.title + ' | ' + $alerte.detail)
Verifier 'le nom du fichier infecté ne part pas' ([System.IO.File]::ReadAllText($fichierEnvoi) -match 'EICAR' -and [System.IO.File]::ReadAllText($fichierEnvoi) -notmatch 'eicar\.com|EssaiVirus')
Start-Sleep -Seconds 60 # le temps que Defender finisse de nettoyer
Verifier 'passage suivant : reçu' ((Faire-Passer) -eq 0) (Dernier-Resultat)
$pc = Premier-Pc
Write-Host ('          ' + ($pc.threats | ConvertTo-Json -Compress))
Verifier 'menace traitée : pas de « menace non neutralisée »' (@($pc.threats).Count -ge 1 -and @($pc.problems | Where-Object { $_.id -eq 'threat_active' }).Count -eq 0) ($pc.threats | ConvertTo-Json -Compress)

Titre 'Exclusion ajoutée à l''antivirus'
$ancienne = Attendre-Alerte 'pc_excl' 1 # celle du programme de GitHub, posée avant l'accord : signalée elle aussi
if ($null -ne $ancienne) { [void](Interroger-Console 'alert_status' @{ id = $ancienne.id; status = 'resolved' }) }
$avant = [int](Lire-Json $fichierEnvoi).excl.count
Verifier 'aucune alerte avant l''essai' ($null -eq (Attendre-Alerte 'pc_excl' 1))
Add-MpPreference -ExclusionPath 'C:\EssaiExclusion'
Start-Sleep -Seconds 5
[void](Faire-Passer)
$alerte = Attendre-Alerte 'pc_excl' 10
$excl = (Lire-Json $fichierEnvoi).excl
Verifier 'exclusion signalée, sans le dossier' ($null -ne $alerte -and [int]$excl.count -eq $avant + 1 -and [System.IO.File]::ReadAllText($fichierEnvoi) -notmatch 'EssaiExclusion') ([string]$avant + ' puis ' + ($excl | ConvertTo-Json -Compress))
Write-Host ('          ' + $alerte.title + ' | ' + $alerte.detail)
Remove-MpPreference -ExclusionPath 'C:\EssaiExclusion'

Titre 'Protection en temps réel coupée, puis remise'
Set-MpPreference -DisableRealtimeMonitoring $true
Start-Sleep -Seconds 8
if ((Get-MpComputerStatus).RealTimeProtectionEnabled) { Write-Host '  Windows refuse de la couper (protection contre les falsifications) : rien à essayer ici.' }
else {
    $delai = Attendre-Probleme 'rt_off' $true
    Verifier ('protection coupée : vu en ' + $delai + ' s') ($delai -ge 0) (Dernier-Resultat)
}
Set-MpPreference -DisableRealtimeMonitoring $false
$delai = Attendre-Probleme 'rt_off' $false
Verifier ('protection en service : ' + $delai + ' s') ($delai -ge 0) (Dernier-Resultat)

# =============================================================================
Titre 'Mise à jour en silence : même clé, aucun nouvel accord à donner'
Verifier 'mise à jour' ((Lancer $setup '/S') -eq 0)
Controler-Agent 0
$page = Interroger-Console 'pcs'
Verifier 'toujours le même PC' ((Lire-Reglages).code -eq $reglages.code -and @($page.pcs).Count -eq 1 -and @($page.pending).Count -eq 0) ($page | ConvertTo-Json -Depth 4 -Compress)

Titre 'Retrait de l''agent seul'
Verifier 'retrait' ((Lancer $setup '/S /AGENT=0') -eq 0)
Controler-SansAgent 'après /AGENT=0'
$pc = Premier-Pc
Verifier 'la console sait que l''agent est parti' ($pc.status -eq 'gone' -and $null -ne (Attendre-Alerte 'pc_gone' 10)) $pc.status
Verifier 'mise à jour en silence' ((Lancer $setup '/S') -eq 0)
Controler-SansAgent 'après une mise à jour : le retrait est retenu'

Titre 'Installation à la main, depuis le ZIP'
Verifier 'commande du guide' ((Lancer-Agent '-Installer -Serveur http://localhost/xdr/') -eq 0) $script:Dit
Controler-Agent 10
$page = Interroger-Console 'pcs'
$attente = @($page.pending)[0]
Verifier 'la console propose de remplacer l''ancien' ($attente.replaces -eq $pc.name) $attente.replaces
[void](Interroger-Console 'pc_accept' @{ id = $attente.id })
$page = Interroger-Console 'pcs'
Verifier 'un seul PC, avec la nouvelle clé' (@($page.pcs).Count -eq 1 -and @($page.pcs)[0].id -eq $attente.id -and @($page.pending).Count -eq 0) ($page | ConvertTo-Json -Depth 4 -Compress)
Verifier 'envoi suivant : reçu' ((Faire-Passer) -eq 0) (Dernier-Resultat)
Verifier 'choix retenu pour les prochaines mises à jour' ((Get-ItemProperty $cleProduit).Agent -eq '1') (Get-ItemProperty $cleProduit).Agent
Verifier 'mauvaise adresse : refusée, code 1' ((Lancer-Agent '-Installer -Serveur ftp://localhost/xdr/') -eq 1 -and $script:Dit -match 'Adresse de console incorrecte') $script:Dit
Controler-Agent 0
# par son nom, un PC Windows se joint souvent en IPv6 (fe80::…%14) : navigateur et agent doivent passer quand même
$parNom = 'http://' + $env:COMPUTERNAME + '/xdr/'
Write-Host ('  adresses de ce PC : ' + ([System.Net.Dns]::GetHostAddresses($env:COMPUTERNAME) -join ', '))
foreach ($famille in @('-4', '-6')) {
    $dit = Natif 'curl.exe' @($famille, '-sS', '-w', ' %{http_code} %{remote_ip}', ($parNom + 'api.php?action=session'))
    Verifier ('console appelée par le nom du PC, curl ' + $famille) ($dit -match '"version":"[\s\S]* 200 ') $dit
}
Verifier 'agent : console appelée par le nom du PC' ((Lancer-Agent ('-Installer -Serveur ' + $parNom)) -eq 0 -and (Lire-Reglages).serveur -eq $parNom.ToLowerInvariant()) $script:Dit
Controler-Agent 0
Verifier 'toujours reconnu comme le serveur, qu''on ne propose pas d''isoler' ((Premier-Pc).server) (Premier-Pc).ip

# =============================================================================
Titre 'README.md : HTTPS pour la console'
$guide = [System.IO.File]::ReadAllText($dossierZip + '\xdr\README.md') -replace "`r"
$chapitre = [regex]::Match($guide, '(?s)### HTTPS pour la console.*?\n---\n').Value
$lignes = @([regex]::Match($chapitre, '(?s)```powershell\n(.*?)\n```').Groups[1].Value -split "`n")
$confiance = [regex]::Match($chapitre, '(?m)^certutil .*$').Value
Verifier 'commandes du guide trouvées' ($lignes.Count -eq 4 -and $lignes[3] -match '^Import-Certificate' -and $confiance -ne '') ($lignes -join ' | ')
foreach ($ligne in $lignes[0..2]) { Write-Host ('  > ' + $ligne); Invoke-Expression $ligne | Out-Null }
# Étape 2 du guide, faite à la main dans le Gestionnaire IIS
Write-Host ('  ' + (Natif 'netsh.exe' @('http', 'add', 'sslcert', 'ipport=0.0.0.0:443', ('certhash=' + $c.Thumbprint), 'appid={4dc3e181-e14b-4a21-b022-59fc669b0914}', 'certstorename=MY')))
Write-Host ('  ' + (Natif $appcmd @('set', 'site', '/site.name:Default Web Site', "/+bindings.[protocol='https',bindingInformation='*:443:']")))
$https = 'https://' + $ip + '/xdr/'
$avant = (Lire-Reglages).serveur
Verifier 'certificat inconnu de ce PC : refus, code 1' ((Lancer-Agent ('-Installer -Serveur ' + $https)) -eq 1)
Verifier 'le message parle du certificat' ($script:Dit -match 'certificat https') $script:Dit
Verifier 'l''agent déjà installé n''a pas bougé' ((Lire-Reglages).serveur -eq $avant) (Lire-Reglages).serveur
Push-Location 'C:\'
Write-Host (Natif 'cmd.exe' @('/c', $confiance))
Pop-Location
Verifier 'adresse IP en https' ((Lancer-Agent ('-Installer -Serveur ' + $https)) -eq 0 -and (Lire-Reglages).serveur -eq $https) $script:Dit
Controler-Agent 0
Verifier 'nom du PC en https' ((Lancer-Agent ('-Installer -Serveur https://' + $env:COMPUTERNAME + '/xdr/')) -eq 0) $script:Dit
Controler-Agent 0
# l'agent se connecte à l'adresse IP qu'il a vérifiée, mais le certificat doit porter le nom demandé
Add-Content -LiteralPath (Join-Path $env:windir 'System32\drivers\etc\hosts') -Value ("`r`n" + $ip + ' autre-nom.test') -Encoding ASCII
Verifier 'autre nom de ce PC, absent du certificat : refus' ((Lancer-Agent '-Installer -Serveur https://autre-nom.test/xdr/') -eq 1 -and $script:Dit -match 'certificat https') $script:Dit
$edge = @(@(${env:ProgramFiles(x86)}, $env:ProgramFiles) | ForEach-Object { Join-Path $_ 'Microsoft\Edge\Application\msedge.exe' } | Where-Object { Test-Path $_ })[0]
$vu = Join-Path $env:TEMP 'edge.html'
foreach ($adresse in @($https, ('https://' + $env:COMPUTERNAME + '/xdr/'))) {
    $p = Start-Process -FilePath $edge -ArgumentList ('--headless=new --do-not-de-elevate --disable-gpu --no-first-run --user-data-dir="' + (Join-Path $env:TEMP 'edge') + '" --virtual-time-budget=5000 --dump-dom ' + $adresse) -RedirectStandardOutput $vu -PassThru
    if (-not $p.WaitForExit(90000)) { $p.Kill() }
    Start-Sleep -Seconds 2
    $html = [string](Get-Content -LiteralPath $vu -Raw -Encoding UTF8) # lecture possible même si Edge tient encore le fichier
    Verifier ('Edge ouvre ' + $adresse + ' sans avertissement') ($html -match '<title>[^<]*Sentinelle' -and $html -notmatch 'ERR_CERT') $html.Substring(0, [Math]::Min(300, $html.Length))
}
Invoke-Expression $lignes[3] | Out-Null

Titre 'Désinstallation du serveur : l''agent part avec lui'
[void](Lancer $desinstaller '/S')
$limite = (Get-Date).AddSeconds(90)
while ((Test-Path $programme) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
Verifier 'programme retiré' (-not (Test-Path $programme) -and -not (Test-Path $cleProduit))
Controler-SansAgent 'à la fin'

Conclure
