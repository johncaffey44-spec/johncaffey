<#
    Essai de l'agent sur un vrai Windows, lancé par .github/workflows/sentinelle-installateur.yml sur des machines jetables.

    L'agent parle à un faux serveur, dont l'essai choisit les réponses. Avec la vraie console : Essayer-Suivi.ps1.
#>
param(
    [Parameter(Mandatory = $true)][string]$Dossier,   # contient le .exe et le .zip construits
    [string]$Resultats = 'resultats'                  # journaux et fichier « État envoyé »
)
. (Join-Path $PSScriptRoot 'Outils-Essais.ps1')

# =============================================================================
Titre 'Ce PC'
$os = Get-CimInstance Win32_OperatingSystem
Write-Host ('  ' + $os.Caption + ' ' + $os.Version + ', ' + $env:PROCESSOR_ARCHITECTURE + ', PowerShell ' + $PSVersionTable.PSVersion + ', démarré ' + $os.LastBootUpTime)
$passerelle = @(Get-NetIPConfiguration | Where-Object { $null -ne $_.IPv4DefaultGateway })[0]
$ip = [string]$passerelle.IPv4Address[0].IPAddress
$box = [string]$passerelle.IPv4DefaultGateway[0].NextHop
$mp = Preparer-Protections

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
$chemin = Get-Chemin ([Uri]'https://github.com/xdr/')
Verifier 'console sur un autre appareil : l''adresse MAC de la box sert de repère' (-not $chemin.Local -and $chemin.Reperes -contains $macBox) (($chemin.Reperes -join ' ') + ' ' + $chemin.Ip)
Verifier 'rien ne répond à cette adresse : pas de chemin' ($null -eq (Get-Chemin ([Uri]('http://' + $ip + ':8097/xdr/'))))
foreach ($nom in @($ip, 'localhost', $env:COMPUTERNAME)) {
    $chemin = Get-Chemin ([Uri]('http://' + $nom + ':8099/xdr/'))
    Verifier ('console sur ce PC, appelée ' + $nom + ' : reconnue') ($null -ne $chemin -and $chemin.Local) $chemin.Ip
}
$fichierReglages = Join-Path $dossierAgent 'agent.json'
$bons = [System.IO.File]::ReadAllText($fichierReglages)
Remove-Item (Join-Path $script:DossierFaux 'message.json')
[System.IO.File]::WriteAllText($fichierReglages, ($bons -replace '"serveur": "[^"]*"', '"serveur": "https://github.com/xdr/"' -replace '"reperes": \[\]', '"reperes": ["02-00-00-00-00-01"]'))
Verifier 'autre réseau : résultat 13, rien ne part' ((Faire-Passer) -eq 13) (Dernier-Resultat)
[System.IO.File]::WriteAllText($fichierReglages, '')
Verifier 'réglages illisibles : résultat 1, et il le dit' ((Faire-Passer) -eq 1 -and (Dernier-Resultat) -match 'réglages illisibles') (Dernier-Resultat)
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

Conclure
