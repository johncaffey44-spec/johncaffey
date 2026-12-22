<#
    Essai de l'agent sur un vrai Windows, lancé par .github/workflows/sentinelle-installateur.yml sur des machines jetables.

    D'abord face à un faux serveur, dont l'essai choisit les réponses. Ensuite avec la vraie console, dans IIS :
    accord donné, pare-feu coupé, antivirus coupé, virus d'essai EICAR, exclusion ajoutée, départ de l'agent.
#>
param(
    [Parameter(Mandatory = $true)][string]$Dossier,   # contient le .exe et le .zip construits
    [string]$Resultats = 'resultats'                  # journaux et fichier « État envoyé »
)
. (Join-Path $PSScriptRoot 'Outils-Essais.ps1')

# Fait passer l'agent tout de suite (la minute d'attente entre deux envois est sautée) ; rend son résultat
function Faire-Passer {
    $enCours = @(267009, 267011, 267045) # en cours, jamais lancée, en file d'attente
    $fichier = Join-Path $dossierAgent 'etat\memoire.json'
    $limite = (Get-Date).AddSeconds(150)
    while ($enCours -contains (Resultat-Agent) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
    [System.IO.File]::WriteAllText($fichier, ([System.IO.File]::ReadAllText($fichier) -replace '"essai": \d+', '"essai": 0'))
    Start-ScheduledTask -TaskName $tacheAgent
    do { # l'agent note son essai dès qu'il commence, sauf si Windows le bride (résultat 20)
        Start-Sleep -Milliseconds 700
        $resultat = Resultat-Agent
    } while (($enCours -contains $resultat -or ($resultat -ne 20 -and [int64](Lire-Memoire).essai -eq 0)) -and (Get-Date) -lt $limite)
    return $resultat
}
function Dernier-Resultat { return [string](Lire-Memoire).resultats[0] }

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
# comme chez vous : protection en temps réel, aucune exclusion (ces machines excluent leurs disques entiers), pare-feu activé
Set-MpPreference -DisableRealtimeMonitoring $false
Remove-MpPreference -ExclusionPath 'C:\', 'D:\'
Set-NetFirewallProfile -All -Enabled True
try { Update-MpSignature -ErrorAction Stop } catch { Write-Host ('  mise à jour de Defender : ' + $_.Exception.Message) }
$limite = (Get-Date).AddSeconds(240)
do { # Defender redémarre s'il vient de se mettre à jour
    Start-Sleep -Seconds 5
    try { $mp = Get-MpComputerStatus -ErrorAction Stop } catch { $mp = $null }
} while (($null -eq $mp -or -not $mp.RealTimeProtectionEnabled) -and (Get-Date) -lt $limite)
Write-Host ('  Microsoft Defender : ' + $mp.AMRunningMode + ', temps réel ' + $mp.RealTimeProtectionEnabled + ', protégé contre les falsifications ' + $mp.IsTamperProtected + ', définitions du ' + $mp.AntivirusSignatureLastUpdated)

Titre 'Ce que Microsoft Defender pense des fichiers à télécharger'
$dossierZip = Join-Path $env:RUNNER_TEMP 'zip'
Expand-Archive -LiteralPath $zip -DestinationPath $dossierZip
$analyseur = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
foreach ($f in @($setup, $zip, ($dossierZip + '\xdr'))) {
    $sortie = Natif $analyseur @('-Scan', '-ScanType', '3', '-File', $f, '-DisableRemediation')
    Verifier ('aucune menace : ' + (Split-Path -Leaf $f)) ($LASTEXITCODE -eq 0) ([string]$LASTEXITCODE + ' ' + $sortie)
}

# =============================================================================
Titre 'Serveur trop ancien, ou absent : rien ne reste, et le raccourci est créé quand même'
$fauxServeur = 'http://' + $ip + ':8099/xdr/'
$poste = '/S /MODE=poste /SERVEUR=' + $fauxServeur + ' /AGENT=1'
Ouvrir-FauxServeur 8099
Regler-FauxServeur '1.3.0'
Verifier 'console 1.3.0 : code 4' ((Lancer $setup $poste) -eq 4)
Controler-SansAgent 'avec une console 1.3.0'
Verifier 'raccourci vers la console' ($null -ne (Raccourci (Join-Path $menu 'Sentinelle XDR.lnk')))
Verifier 'console absente : code 4' ((Lancer $setup ('/S /MODE=poste /SERVEUR=http://' + $ip + ':8098/xdr/ /AGENT=1')) -eq 4)
Controler-SansAgent 'avec une console absente'

Titre 'Premier envoi, en attente d''accord'
# un lien mis à la place du dossier « etat » ne doit pas mener l'installateur ailleurs
$cible = Join-Path $env:RUNNER_TEMP 'cible'
New-Item -ItemType Directory $cible | Out-Null
Set-Content (Join-Path $cible 'etat-envoye.txt') 'fichier étranger'
New-Item -ItemType Directory $dossierAgent | Out-Null
[void](Natif 'cmd.exe' @('/d', '/c', 'mklink', '/J', ($dossierAgent + '\etat'), $cible))
Regler-FauxServeur '1.4.0' 202 '{"ok":true,"data":{"state":"pending"}}'
Verifier 'installation : code 0' ((Lancer $setup $poste) -eq 0)
Controler-Agent 10
Montrer-Agent
Verifier 'le lien « etat » est remplacé par un vrai dossier, sa cible est intacte' ((Get-Content (Join-Path $cible 'etat-envoye.txt')) -eq 'fichier étranger' -and @(Get-ChildItem $cible).Count -eq 1)
$reglages = Lire-Reglages
$message = Lire-Message
$r = $message.Rapport
Verifier 'message signé par la clé de ce PC' $message.Signe
Verifier 'le PC garde la trace exacte de ce qui est parti' ($message.Texte -ceq [System.IO.File]::ReadAllText($fichierEnvoi))
Verifier 'clé de 3072 bits' ([Convert]::FromBase64String($reglages.n).Length -eq 384)
Verifier 'l''installation est retenue' ((Get-ItemProperty $cleProduit).Agent -eq '1')

Titre 'Le rapport dit la même chose que Windows'
Write-Host $message.Texte
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
Verifier 'champs envoyés' ((@($r.PSObject.Properties | ForEach-Object { $_.Name }) -join ' ') -eq 'type seq ts agent name up laptop net os av fwp def threats excl fw wu sys') (@($r.PSObject.Properties | ForEach-Object { $_.Name }) -join ' ')
Verifier 'nom du PC' ($r.name -eq [System.Net.Dns]::GetHostName()) $r.name
Verifier 'version de Windows' ($r.os.name -eq $os.Caption -and $r.os.build -eq [int]$cv.CurrentBuild -and $r.os.rev -eq [int]$cv.UBR -and $r.os.edition -eq $cv.EditionID -and $r.os.server -eq ($os.ProductType -ne 1)) ($r.os | ConvertTo-Json -Compress)
Verifier 'durée de fonctionnement' ([Math]::Abs($r.up - ((Get-Date) - $os.LastBootUpTime).TotalSeconds) -lt 180) $r.up
Verifier 'heure du PC' ([Math]::Abs($r.ts - [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -lt 180) $r.ts
$carte = Get-NetAdapter -InterfaceIndex $passerelle.InterfaceIndex
Verifier 'carte réseau' (@($r.net | Where-Object { $_.ip -eq $ip -and $_.mac -eq $carte.MacAddress }).Count -eq 1) ($r.net | ConvertTo-Json -Compress)
Verifier 'Microsoft Defender' ($r.def.mode -eq $mp.AMRunningMode -and $r.def.realtime -eq $mp.RealTimeProtectionEnabled -and $r.def.tamper -eq $mp.IsTamperProtected -and $r.def.on -eq $mp.AntivirusEnabled) ($r.def | ConvertTo-Json -Compress)
Verifier 'date des définitions' ([Math]::Abs($r.def.sig - ([DateTimeOffset]$mp.AntivirusSignatureLastUpdated).ToUnixTimeSeconds()) -lt 7200) $r.def.sig
foreach ($profil in @('Domain', 'Private', 'Public')) { Verifier ('pare-feu, profil ' + $profil) ($r.fw.$profil.on -eq ([string](Get-NetFirewallProfile -Name $profil).Enabled -eq 'True')) ($r.fw | ConvertTo-Json -Compress) }
$correctif = @(Get-HotFix | Where-Object { $null -ne $_.InstalledOn } | Sort-Object InstalledOn | Select-Object -Last 1)[0]
Verifier 'date du dernier correctif' ($null -ne $correctif -and [Math]::Abs($r.wu.patch - ([DateTimeOffset]$correctif.InstalledOn).ToUnixTimeSeconds()) -lt 4 * 86400) ([string]$r.wu.patch + ' ' + $correctif.InstalledOn)
$disque = Get-PSDrive -Name $env:SystemDrive.Substring(0, 1)
Verifier 'disque' ([Math]::Abs($r.sys.disk - $disque.Used - $disque.Free) -lt 1e8 -and [Math]::Abs($r.sys.free - $disque.Free) -lt 2e9) ($r.sys | ConvertTo-Json -Compress)
if ($r.os.server) { Verifier 'Windows Server : pas de Centre de sécurité' ($null -eq $r.av -and $null -eq $r.fwp) }
else { Verifier 'antivirus déclarés à Windows' (@($r.av).Count -ge 1 -and @($r.av)[0].name -match 'Defender') ($r.av | ConvertTo-Json -Compress) }
Verifier 'tout a pu être lu avec le compte limité' ([System.IO.File]::ReadAllText($fichierLisible) -notmatch 'PAS LAISSÉ LIRE') ([regex]::Match([System.IO.File]::ReadAllText($fichierLisible), 'PAS LAISSÉ LIRE[\s\S]*').Value)
Verifier 'ni utilisateur, ni dossier dans ce qui part' ($message.Texte -notmatch [regex]::Escape($env:USERNAME) -and $message.Texte -notmatch '[A-Za-z]:\\')

Titre 'Réponses de la console'
$numero = $r.seq
foreach ($cas in @(
        @(200, '{"ok":true,"data":{"state":"ok"}}', 0, 'Reçu par la console'),
        @(202, '{"ok":true,"data":{"state":"pending"}}', 10, 'attend votre accord'),
        @(403, '{"ok":false,"error":"Ce PC a été refusé dans la console.","code":"refused"}', 11, 'a été refusé dans la console'),
        @(403, '{"ok":false,"error":"Signature incorrecte."}', 15, 'La console répond : Signature incorrecte'),
        @(401, '{"ok":false,"error":"Session expirée","code":"auth"}', 14, 'trop ancienne'),
        @(404, '<html>introuvable</html>', 14, 'trop ancienne'),
        @(500, '<html>erreur</html>', 15, 'code HTTP 500'))) {
    Regler-FauxServeur '1.4.0' $cas[0] $cas[1]
    $resultat = Faire-Passer
    $dit = (Dernier-Resultat).Replace([string][char]160, ' ')
    Verifier ('réponse ' + $cas[0] + ' : résultat ' + $cas[2]) ($resultat -eq $cas[2] -and $dit -match $cas[3]) ([string]$resultat + ' ' + $dit)
}
$suivant = Lire-Message
Verifier 'chaque message porte un numéro plus grand' ($suivant.Signe -and $suivant.Rapport.seq -ge $numero + 7) ([string]$numero + ' ' + $suivant.Rapport.seq)
Verifier 'les derniers essais se lisent sur le PC' ([regex]::Matches([System.IO.File]::ReadAllText($fichierLisible), '(?m)^\d\d/\d\d/\d{4} \d\d:\d\d:\d\d  ').Count -ge 8)

Titre 'Seulement depuis la maison'
$agent = Join-Path $dossierAgent 'Agent-Sentinelle.ps1'
$jetons = $null; $erreurs = $null
$arbre = [System.Management.Automation.Language.Parser]::ParseFile($agent, [ref]$jetons, [ref]$erreurs)
foreach ($fonction in $arbre.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($fonction.Extent.Text)) }
$macBox = Get-Mac $box
Verifier 'adresse MAC de la box' ($macBox -eq [string]@(Get-NetNeighbor -IPAddress $box)[0].LinkLayerAddress -and $macBox -ne '') ($box + ' ' + $macBox)
$chemin = Get-Chemin ([Uri]('http://' + $box + '/xdr/'))
Verifier 'console sur un autre appareil : son adresse MAC sert de repère' (-not $chemin.Local -and $chemin.Reperes -contains $macBox) ($chemin | ConvertTo-Json -Compress)
Verifier 'console sur ce PC : reconnue par toutes ses adresses' ((Get-Chemin ([Uri]$fauxServeur)).Local -and (Get-Chemin ([Uri]'http://localhost/xdr/')).Local -and (Get-Chemin ([Uri]('http://' + $env:COMPUTERNAME + '/xdr/'))).Local)
$fichierReglages = Join-Path $dossierAgent 'agent.json'
$bons = [System.IO.File]::ReadAllText($fichierReglages)
Remove-Item (Join-Path $script:DossierFaux 'message.json')
[System.IO.File]::WriteAllText($fichierReglages, ($bons -replace '"serveur": "[^"]*"', '"serveur": "https://github.com/xdr/"' -replace '"reperes": \[\]', '"reperes": ["02-00-00-00-00-01"]'))
Verifier 'autre réseau : résultat 13, rien ne part' ((Faire-Passer) -eq 13) (Dernier-Resultat)
[System.IO.File]::WriteAllText($fichierReglages, $bons)
Fermer-FauxServeur
Verifier 'console éteinte : résultat 12' ((Faire-Passer) -eq 12) (Dernier-Resultat)

Titre 'Clé de signature'
$dossierCle = Join-Path $env:SystemDrive 'EssaiCle'
New-Item -ItemType Directory $dossierCle | Out-Null
[void](Natif 'icacls.exe' @($dossierCle, '/grant', '*S-1-5-19:(OI)(CI)M', '*S-1-5-20:(OI)(CI)M'))
Set-Content (Join-Path $dossierCle 'signer.ps1') @'
param([string]$Sortie)
try {
    $cle = [System.Security.Cryptography.CngKey]::Open('Sentinelle-XDR-Agent', [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider, [System.Security.Cryptography.CngKeyOpenOptions]::MachineKey)
    [void](New-Object System.Security.Cryptography.RSACng $cle).SignData([byte[]](1, 2, 3), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $r = 'signe'
} catch { $r = 'refus : ' + $_.Exception.Message }
[System.IO.File]::WriteAllText($Sortie, $r)
'@
foreach ($compte in @(@('LOCAL SERVICE', '^signe$', 'l''agent peut signer'), @('NETWORK SERVICE', '^refus', 'un autre compte de service ne peut pas signer à sa place'))) {
    $sortie = Join-Path $dossierCle ($compte[0] + '.txt')
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $dossierCle + '\signer.ps1" "' + $sortie + '"')
    Register-ScheduledTask -TaskName 'EssaiCle' -Action $action -Principal (New-ScheduledTaskPrincipal -UserId ('NT AUTHORITY\' + $compte[0]) -LogonType ServiceAccount) -Force | Out-Null
    Start-ScheduledTask -TaskName 'EssaiCle'
    $limite = (Get-Date).AddSeconds(60)
    while (-not (Test-Path $sortie) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
    Start-Sleep -Milliseconds 500
    $dit = [string](Get-Content $sortie -ErrorAction SilentlyContinue)
    Verifier $compte[2] ($dit -match $compte[1]) $dit
}
Unregister-ScheduledTask -TaskName 'EssaiCle' -Confirm:$false
$cle = [System.Security.Cryptography.CngKey]::Open('Sentinelle-XDR-Agent', [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider, [System.Security.Cryptography.CngKeyOpenOptions]::MachineKey)
$copie = ''
try { [void]$cle.Export([System.Security.Cryptography.CngKeyBlobFormat]::GenericPrivateBlob); $copie = 'exportée' } catch { $copie = 'refus' }
$cle.Dispose()
Verifier 'la clé privée ne s''exporte pas' ($copie -eq 'refus') $copie

Titre 'Scripts bridés par Windows (Contrôle intelligent des applications, stratégie)'
[Environment]::SetEnvironmentVariable('__PSLockdownPolicy', '4', 'Machine') # réglage d'essai de PowerShell : même bride
Verifier 'l''agent s''arrête et le dit' ((Faire-Passer) -eq 20 -and [System.IO.File]::ReadAllText($fichierLisible) -match 'Contrôle intelligent des applications') ([string](Resultat-Agent) + ' ' + [System.IO.File]::ReadAllText($fichierLisible))
Verifier 'mise à jour : code 4, l''agent en place n''est pas retiré' ((Lancer $setup '/S') -eq 4 -and (Test-Path $agent) -and (Test-Path $fichierReglages))
[void](Lancer $desinstaller '/S')
$limite = (Get-Date).AddSeconds(60)
while ((Test-Path $programme) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
Verifier 'désinstallation possible malgré tout' (-not (Test-Path $programme) -and -not (Test-Path $raccourciAgent) -and $null -eq (Get-ScheduledTask -TaskName $tacheAgent -ErrorAction SilentlyContinue))
[Environment]::SetEnvironmentVariable('__PSLockdownPolicy', $null, 'Machine')
Verifier 'seule la clé reste, inutile sans l''agent' (Cle-Agent)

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
$ancienneCle = $reglages.code
Verifier 'installation de l''agent' ((Lancer $setup '/S /AGENT=1 /BUREAU=0') -eq 0)
Controler-Agent 10
$reglages = Lire-Reglages
Verifier 'une clé laissée par une ancienne installation n''est pas reprise' ($reglages.code -ne $ancienneCle) $reglages.code
$page = Interroger-Console 'pcs'
$attente = @($page.pending)[0]
Verifier 'un seul PC en attente, plus aucun PC de démonstration' (@($page.pending).Count -eq 1 -and @($page.pcs).Count -eq 0) ($page | ConvertTo-Json -Depth 6 -Compress)
Verifier 'même code sur le PC et dans la console' ($attente.code -eq $reglages.code -and $attente.name -eq [System.Net.Dns]::GetHostName()) ([string]$attente.code + ' ' + $reglages.code)
[void](Interroger-Console 'pc_accept' @{ id = $attente.id })
Verifier 'envoi suivant : reçu' ((Faire-Passer) -eq 0) (Dernier-Resultat)
$pc = Premier-Pc
Write-Host ($pc | ConvertTo-Json -Depth 6)
Verifier 'le PC est suivi, et reconnu comme le serveur' ($pc.id -eq $attente.id -and $pc.server -and $pc.status -eq 'active') $pc.status
Verifier 'l''agent est à jour pour cette console' (@($pc.advice | Where-Object { $_ -match 'Agent à mettre à jour' }).Count -eq 0 -and $r.agent -eq $page.agent) ([string]$r.agent + ' ' + $page.agent)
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
Add-MpPreference -ExclusionPath 'C:\EssaiExclusion'
Start-Sleep -Seconds 5
[void](Faire-Passer)
$alerte = Attendre-Alerte 'pc_excl' 10
Verifier 'exclusion signalée, sans le dossier' ($null -ne $alerte -and [System.IO.File]::ReadAllText($fichierEnvoi) -notmatch 'EssaiExclusion') (Lire-Json $fichierEnvoi).excl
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
$commande = '-NoProfile -ExecutionPolicy Bypass -File "' + $dossierZip + '\xdr\tools\Agent-Sentinelle.ps1"'
Verifier 'commande du guide' ((Lancer 'powershell.exe' ($commande + ' -Installer -Serveur http://localhost/xdr/')) -eq 0)
Controler-Agent 10
$page = Interroger-Console 'pcs'
$attente = @($page.pending)[0]
Verifier 'la console propose de remplacer l''ancien' ($attente.replaces -eq $pc.name) $attente.replaces
[void](Interroger-Console 'pc_accept' @{ id = $attente.id })
$page = Interroger-Console 'pcs'
Verifier 'un seul PC, avec la nouvelle clé' (@($page.pcs).Count -eq 1 -and @($page.pcs)[0].id -eq $attente.id -and @($page.pending).Count -eq 0) ($page | ConvertTo-Json -Depth 4 -Compress)
Verifier 'envoi suivant : reçu' ((Faire-Passer) -eq 0) (Dernier-Resultat)
Verifier 'choix retenu pour les prochaines mises à jour' ((Get-ItemProperty $cleProduit).Agent -eq '1') (Get-ItemProperty $cleProduit).Agent
Verifier 'mauvaise adresse : refusée, code 1' ((Lancer 'powershell.exe' ($commande + ' -Installer -Serveur ftp://localhost/xdr/')) -eq 1)
Controler-Agent 0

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
$rapport = Join-Path $env:TEMP 'rapport-https'
New-Item -ItemType Directory -Path $rapport -Force | Out-Null
Verifier 'certificat inconnu de ce PC : refus, code 1' ((Lancer 'powershell.exe' ($commande + ' -Installer -Serveur ' + $https + ' -Rapport "' + $rapport + '"')) -eq 1)
$dit = [System.IO.File]::ReadAllText((Join-Path $rapport 'agent.ini'))
Verifier 'le message parle du certificat' ($dit -match 'certificat https') $dit
Verifier 'l''agent déjà installé n''a pas bougé' ((Lire-Reglages).serveur -eq $base) (Lire-Reglages).serveur
Push-Location 'C:\'
Write-Host (Natif 'cmd.exe' @('/c', $confiance))
Pop-Location
Verifier 'adresse IP en https' ((Lancer 'powershell.exe' ($commande + ' -Installer -Serveur ' + $https)) -eq 0 -and (Lire-Reglages).serveur -eq $https) (Lire-Reglages).serveur
Controler-Agent 0
Verifier 'nom du PC en https' ((Lancer 'powershell.exe' ($commande + ' -Installer -Serveur https://' + $env:COMPUTERNAME + '/xdr/')) -eq 0)
Controler-Agent 0
$edge = @(@(${env:ProgramFiles(x86)}, $env:ProgramFiles) | ForEach-Object { Join-Path $_ 'Microsoft\Edge\Application\msedge.exe' } | Where-Object { Test-Path $_ })[0]
$vu = Join-Path $env:TEMP 'edge.html'
$p = Start-Process -FilePath $edge -ArgumentList ('--headless=new --do-not-de-elevate --disable-gpu --no-first-run --user-data-dir="' + (Join-Path $env:TEMP 'edge') + '" --virtual-time-budget=5000 --dump-dom ' + $https) -RedirectStandardOutput $vu -PassThru
if (-not $p.WaitForExit(90000)) { $p.Kill() }
$html = [System.IO.File]::ReadAllText($vu)
Verifier 'Edge ouvre la console sans avertissement' ($html -match '<title>[^<]*Sentinelle' -and $html -notmatch 'ERR_CERT') $html.Substring(0, [Math]::Min(300, $html.Length))
Invoke-Expression $lignes[3] | Out-Null

Titre 'Désinstallation du serveur : l''agent part avec lui'
[void](Lancer $desinstaller '/S')
$limite = (Get-Date).AddSeconds(90)
while ((Test-Path $programme) -and (Get-Date) -lt $limite) { Start-Sleep -Milliseconds 500 }
Verifier 'programme retiré' (-not (Test-Path $programme) -and -not (Test-Path $cleProduit))
Controler-SansAgent 'à la fin'

Conclure
