# Sonde temporaire : ce qu'un compte de service peut lire (resultats en JSON)
param([string]$Sortie)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$env:PSModulePath = "$PSHOME\Modules"
$r = [ordered]@{}
$total = [System.Diagnostics.Stopwatch]::StartNew()
function Essai([string]$Nom, [scriptblock]$Bloc) {
    $c = [System.Diagnostics.Stopwatch]::StartNew()
    try { $v = & $Bloc } catch { $v = 'ERREUR ' + $_.Exception.GetType().Name + ' : ' + $_.Exception.Message }
    $script:r[$Nom] = [ordered]@{ ms = [int]$c.ElapsedMilliseconds; v = $v }
}
Essai 'compte' { [System.Security.Principal.WindowsIdentity]::GetCurrent().Name }
Essai 'admin' { ([System.Security.Principal.WindowsPrincipal][System.Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator) }
Essai 'sc2-antivirus' { @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct | ForEach-Object { $_.displayName + ' | ' + ('0x{0:X6}' -f $_.productState) + ' | ' + $_.timestamp }) }
Essai 'sc2-parefeu' { @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName FirewallProduct | ForEach-Object { $_.displayName + ' | ' + ('0x{0:X6}' -f $_.productState) }) }
Essai 'defender-cim' { $s = Get-CimInstance -Namespace root/Microsoft/Windows/Defender -ClassName MSFT_MpComputerStatus; $o = [ordered]@{}; foreach ($p in $s.CimInstanceProperties) { if ($p.Name -ne 'ComputerID') { $o[$p.Name] = [string]$p.Value } }; $o }
Essai 'defender-detections' { @(Get-CimInstance -Namespace root/Microsoft/Windows/Defender -ClassName MSFT_MpThreatDetection | ForEach-Object { 'id ' + $_.ThreatID + ' statut ' + $_.ThreatStatusID + ' execution ' + $_.CurrentThreatExecutionStatusID + ' reussi ' + $_.ActionSuccess + ' detecte ' + $_.InitialDetectionTime + ' change ' + $_.LastThreatStatusChangeTime }) }
Essai 'defender-menaces' { @(Get-CimInstance -Namespace root/Microsoft/Windows/Defender -ClassName MSFT_MpThreat | ForEach-Object { 'id ' + $_.ThreatID + ' ' + $_.ThreatName + ' gravite ' + $_.SeverityID + ' active ' + $_.IsActive + ' execute ' + $_.DidThreatExecute }) }
Essai 'defender-journal' { @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1116, 1117, 5000, 5001 } -MaxEvents 8 | ForEach-Object { [string]$_.Id + ' ' + $_.TimeCreated }) }
Essai 'parefeu-cmdlet' { @(Get-NetFirewallProfile -PolicyStore ActiveStore | ForEach-Object { $_.Name + ' ' + $_.Enabled + ' entrant ' + $_.DefaultInboundAction }) }
Essai 'parefeu-com' { $f = New-Object -ComObject HNetCfg.FwPolicy2; 'profils actifs ' + $f.CurrentProfileTypes; foreach ($t in 1, 2, 4) { [string]$t + ' actif ' + $f.FirewallEnabled($t) + ' entrant ' + $f.DefaultInboundAction($t) + ' tout bloquer ' + $f.BlockAllInboundTraffic($t) } }
Essai 'maj-recherche-locale' { $s = New-Object -ComObject Microsoft.Update.Session; $q = $s.CreateUpdateSearcher(); $q.Online = $false; $t = $q.Search('IsInstalled=0 and IsHidden=0'); 'resultat ' + $t.ResultCode + ', ' + $t.Updates.Count + ' en attente'; foreach ($u in $t.Updates) { $u.Title + ' | ' + $u.MsrcSeverity + ' | ' + $u.LastDeploymentChangeTime + ' | ' + (@($u.KBArticleIDs) -join ',') + ' | ' + (@($u.Categories | ForEach-Object { $_.CategoryID }) -join ',') } }
Essai 'maj-auto' { $a = New-Object -ComObject Microsoft.Update.AutoUpdate; 'recherche ' + $a.Results.LastSearchSuccessDate + ', installation ' + $a.Results.LastInstallationSuccessDate + ', service ' + $a.ServiceEnabled }
Essai 'maj-redemarrage' { (New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired }
Essai 'maj-historique' { $q = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher(); $n = $q.GetTotalHistoryCount(); [string]$n; if ($n -gt 0) { foreach ($h in $q.QueryHistory(0, [Math]::Min($n, 6))) { [string]$h.Date + ' ' + $h.Title + ' op ' + $h.Operation + ' res ' + $h.ResultCode } } }
Essai 'correctifs' { @(Get-CimInstance Win32_QuickFixEngineering | ForEach-Object { $_.HotFixID + ' | ' + $_.Description + ' | ' + $_.InstalledOn }) }
Essai 'cbs' { $k = Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages' | Where-Object { $_.PSChildName -like 'Package_for_RollupFix*' }; @($k | ForEach-Object { $v = Get-ItemProperty $_.PSPath; $_.PSChildName + ' | etat ' + $v.CurrentState + ' | ' + [DateTime]::FromFileTimeUtc([int64]$v.InstallTimeHigh * 4294967296 + [int64]$v.InstallTimeLow) }) }
Essai 'cbs-redemarrage' { Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending' }
Essai 'version' { $v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'; $v.ProductName + ' | ' + $v.DisplayVersion + ' | ' + $v.CurrentBuild + '.' + $v.UBR + ' | ' + $v.EditionID + ' | ' + $v.InstallationType }
Essai 'os' { $o = Get-CimInstance Win32_OperatingSystem; $o.Caption + ' | demarre ' + $o.LastBootUpTime + ' | ' + $o.OSArchitecture + ' | type ' + $o.ProductType + ' | installe ' + $o.InstallDate }
Essai 'materiel' { $c = Get-CimInstance Win32_ComputerSystem; [string]$c.PCSystemType + ' | ' + [string]$c.PCSystemTypeEx + ' | batterie ' + @(Get-CimInstance Win32_Battery).Count }
Essai 'secure-boot' { (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State').UEFISecureBootEnabled }
Essai 'uac' { $u = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; [string]$u.EnableLUA + ' invite ' + $u.ConsentPromptBehaviorAdmin }
Essai 'bureau-distance' { [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server').fDenyTSConnections + ' nla ' + (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp').UserAuthentication }
Essai 'smb1' { 'client mrxsmb10 : ' + (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10' -ErrorAction SilentlyContinue).Start + ' ; serveur SMB1 : ' + (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters').SMB1 }
Essai 'bitlocker-shell' { $x = (New-Object -ComObject Shell.Application).NameSpace('C:'); if ($null -eq $x) { 'rien' } else { [string]$x.Self.ExtendedProperty('System.Volume.BitLockerProtection') } }
Essai 'bitlocker-cim' { @(Get-CimInstance -Namespace root/cimv2/Security/MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume | ForEach-Object { $_.DriveLetter + ' ' + $_.ProtectionStatus }) }
Essai 'disques' { @([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | ForEach-Object { $_.Name + ' ' + $_.TotalSize + ' ' + $_.AvailableFreeSpace }) }
Essai 'cartes' { @(Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=TRUE' | ForEach-Object { $_.Description + ' | ' + ($_.MACAddress.Length) + ' | ' + @($_.IPAddress).Count + ' ip | passerelle ' + @($_.DefaultIPGateway).Count }) }
Essai 'passerelle-voisin' { $g = @(Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetRoute -Filter "DestinationPrefix='0.0.0.0/0'"); foreach ($x in $g) { $n = Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetNeighbor -Filter ("IPAddress='" + $x.NextHop + "'"); 'voisin trouve, longueur ' + ([string]$n.LinkLayerAddress).Length + ', etat ' + $n.State } }
Essai 'profil-reseau' { @(Get-CimInstance -Namespace root/StandardCimv2 -ClassName MSFT_NetConnectionProfile | ForEach-Object { 'categorie ' + $_.NetworkCategory + ' ipv4 ' + $_.IPv4Connectivity }) }
Essai 'cle-signature' { $k = [System.Security.Cryptography.CngKey]::Open('SondeAgent', [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider, [System.Security.Cryptography.CngKeyOpenOptions]::MachineKey); $rsa = New-Object System.Security.Cryptography.RSACng $k; $s = $rsa.SignData([byte[]](1, 2, 3), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1); 'signature de ' + $s.Length + ' octets, cle ' + $rsa.KeySize }
Essai 'cle-export' { $k = [System.Security.Cryptography.CngKey]::Open('SondeAgent', [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider, [System.Security.Cryptography.CngKeyOpenOptions]::MachineKey); (New-Object System.Security.Cryptography.RSACng $k).ExportParameters($true).D.Length }
Essai 'smart-app-control' { [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue).VerifiedAndReputablePolicyState }
Essai 'langage' { [string]$ExecutionContext.SessionState.LanguageMode + ' ' + (Get-ExecutionPolicy) }
$r['total'] = [ordered]@{ ms = [int]$total.ElapsedMilliseconds; v = [string][int](Get-Process -Id $PID).TotalProcessorTime.TotalMilliseconds + ' ms de processeur' }
[System.IO.File]::WriteAllText($Sortie, ($r | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
