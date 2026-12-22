# Sonde temporaire 2 : ce qu'un compte limite voit d'une menace detectee
param([string]$Sortie)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$env:PSModulePath = "$PSHOME\Modules"
$r = [ordered]@{}
function Essai([string]$Nom, [scriptblock]$Bloc) {
    $c = [System.Diagnostics.Stopwatch]::StartNew()
    try { $v = & $Bloc } catch { $v = 'ERREUR ' + $_.Exception.GetType().Name + ' : ' + $_.Exception.Message }
    $script:r[$Nom] = [ordered]@{ ms = [int]$c.ElapsedMilliseconds; v = $v }
}
Essai 'compte' { [System.Security.Principal.WindowsIdentity]::GetCurrent().Name }
Essai 'detections' { @(Get-CimInstance -Namespace root/Microsoft/Windows/Defender -ClassName MSFT_MpThreatDetection | ForEach-Object { $x = $_; ($x.CimInstanceProperties | ForEach-Object { $_.Name + '=' + (@($_.Value) -join ',') }) -join ' ; ' }) }
Essai 'menaces' { @(Get-CimInstance -Namespace root/Microsoft/Windows/Defender -ClassName MSFT_MpThreat | ForEach-Object { $x = $_; ($x.CimInstanceProperties | ForEach-Object { $_.Name + '=' + (@($_.Value) -join ',') }) -join ' ; ' }) }
Essai 'journal-menaces' { @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1116, 1117, 1118, 1119 } -MaxEvents 6 | ForEach-Object { $e = $_; $x = [xml]$e.ToXml(); [string]$e.Id + ' | ' + ((@($x.Event.EventData.Data) | ForEach-Object { $_.Name + '=' + $_.'#text' }) -join ' ; ') }) }
Essai 'journal-reglages' { @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 5007 } -MaxEvents 8 | ForEach-Object { $e = $_; $x = [xml]$e.ToXml(); (@($x.Event.EventData.Data) | ForEach-Object { $_.Name + '=' + $_.'#text' }) -join ' ; ' }) }
Essai 'preference-exclusions' { $p = Get-CimInstance -Namespace root/Microsoft/Windows/Defender -ClassName MSFT_MpPreference; 'chemins ' + (@($p.ExclusionPath) -join ',') + ' ; extensions ' + (@($p.ExclusionExtension) -join ',') + ' ; pua ' + $p.PUAProtection + ' ; temps reel coupe ' + $p.DisableRealtimeMonitoring }
Essai 'pause' { $k = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'; ($k.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { $_.Name + '=' + $_.Value }) -join ' ; ' }
Essai 'service-maj' { [string](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\wuauserv').Start }
Essai 'secure-boot-certificats' { $k = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\Servicing'; ($k.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { $_.Name + '=' + $_.Value }) -join ' ; ' }
Essai 'correctifs-brut' { @(Get-CimInstance Win32_QuickFixEngineering | ForEach-Object { $_.HotFixID + ' ' + $_.CimInstanceProperties['InstalledOn'].Value + ' ' + $_.Description }) }
Essai 'cbs-net' { $b = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64).OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages'); $n = $b.GetSubKeyNames(); 'cles ' + $n.Count; foreach ($s in $n) { if ($s.StartsWith('Package_for_RollupFix')) { $q = $b.OpenSubKey($s); $h = [int64]$q.GetValue('InstallTimeHigh', 0); $l = [int64]$q.GetValue('InstallTimeLow', 0); if ($l -lt 0) { $l += 4294967296 }; $s + ' etat ' + $q.GetValue('CurrentState') + ' ' + [DateTime]::FromFileTimeUtc($h * 4294967296 + $l).ToString('s') } } }
Essai 'cartes-physiques' { @(Get-CimInstance Win32_NetworkAdapter -Filter 'PhysicalAdapter=TRUE' | ForEach-Object { $_.Name + ' | ' + $_.PNPDeviceID.Split('\')[0] + ' | actif ' + $_.NetEnabled + ' | mac ' + ([string]$_.MACAddress).Length }) }
[System.IO.File]::WriteAllText($Sortie, ($r | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
