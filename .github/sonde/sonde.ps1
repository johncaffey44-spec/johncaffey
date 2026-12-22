$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$d = 'C:\Sonde'
New-Item -ItemType Directory $d -Force | Out-Null
icacls.exe $d /grant '*S-1-5-19:(OI)(CI)M' | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'lecture.ps1') $d

Write-Host '=== Cle de signature du PC'
$p = New-Object System.Security.Cryptography.CngKeyCreationParameters
$p.Provider = [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider
$p.KeyCreationOptions = [System.Security.Cryptography.CngKeyCreationOptions]'MachineKey, OverwriteExistingKey'
$p.ExportPolicy = [System.Security.Cryptography.CngExportPolicies]::None
$p.KeyUsage = [System.Security.Cryptography.CngKeyUsages]::Signing
$p.Parameters.Add((New-Object System.Security.Cryptography.CngProperty('Length', [System.BitConverter]::GetBytes(3072), [System.Security.Cryptography.CngPropertyOptions]::None)))
$c = [System.Diagnostics.Stopwatch]::StartNew()
$k = [System.Security.Cryptography.CngKey]::Create((New-Object System.Security.Cryptography.CngAlgorithm('RSA')), 'SondeAgent', $p)
Write-Host ('  creee en ' + $c.ElapsedMilliseconds + ' ms, fichier ' + $k.UniqueName)
$sd = New-Object System.Security.AccessControl.RawSecurityDescriptor('D:P(A;;GAFA;;;SY)(A;;GAFA;;;BA)(A;;GRFR;;;LS)')
$octets = New-Object byte[] $sd.BinaryLength
$sd.GetBinaryForm($octets, 0)
$dacl = [System.Enum]::ToObject([System.Security.Cryptography.CngPropertyOptions], 4)
try { $k.SetProperty((New-Object System.Security.Cryptography.CngProperty('Security Descr', $octets, $dacl))); Write-Host '  droits poses' } catch { Write-Host ('  droits : ' + $_.Exception.Message) }
Get-ChildItem 'C:\ProgramData\Microsoft\Crypto' -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $k.UniqueName } | ForEach-Object { Write-Host ('  ' + $_.FullName); icacls.exe $_.FullName }

Write-Host '=== Defender au depart'
Get-MpComputerStatus | Select-Object -Property @('AMRunningMode', 'AMServiceEnabled', 'AntivirusEnabled', 'RealTimeProtectionEnabled', 'IsTamperProtected', 'AntivirusSignatureAge', 'AntivirusSignatureLastUpdated') | Format-List | Out-String | Write-Host
Get-MpPreference | Select-Object -Property @('DisableRealtimeMonitoring', 'ExclusionPath', 'ExclusionExtension') | Format-List | Out-String | Write-Host

Write-Host '=== Tache lancee par les evenements'
$xml = @'
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Triggers>
    <EventTrigger><Enabled>true</Enabled><Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="Microsoft-Windows-Windows Defender/Operational"&gt;&lt;Select Path="Microsoft-Windows-Windows Defender/Operational"&gt;*[System[(EventID=1006 or EventID=1116 or EventID=1117 or EventID=5000 or EventID=5001 or EventID=5010 or EventID=5012)]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription></EventTrigger>
    <EventTrigger><Enabled>true</Enabled><Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="Microsoft-Windows-Windows Firewall With Advanced Security/Firewall"&gt;&lt;Select Path="Microsoft-Windows-Windows Firewall With Advanced Security/Firewall"&gt;*[System[(EventID=2002 or EventID=2003 or EventID=2082 or EventID=2083)]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription></EventTrigger>
  </Triggers>
  <Principals><Principal id="Author"><UserId>S-1-5-19</UserId><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings><MultipleInstancesPolicy>Queue</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><Enabled>true</Enabled></Settings>
  <Actions Context="Author"><Exec><Command>cmd.exe</Command><Arguments>/c "echo %date% %time% &gt;&gt; C:\Sonde\evenements.txt"</Arguments></Exec></Actions>
</Task>
'@
try { Register-ScheduledTask -TaskName 'SondeEvenements' -Xml $xml -Force -ErrorAction Stop | Out-Null; Write-Host '  tache creee' } catch { Write-Host ('  ' + $_.Exception.Message) }

Write-Host '=== Protection en temps reel activee, fichier d essai EICAR'
Set-MpPreference -DisableRealtimeMonitoring $false
Start-Sleep -Seconds 15
Write-Host ('  temps reel : ' + (Get-MpComputerStatus).RealTimeProtectionEnabled)
$eicar = 'X5O!P%@AP[4\PZX54(P^)7CC)7}$' + 'EICAR-STANDARD-' + 'ANTIVIRUS-TEST-FILE!$H+H*'
try { [System.IO.File]::WriteAllText('C:\Sonde\eicar.com', $eicar) } catch { Write-Host ('  ecriture : ' + $_.Exception.Message) }
Start-Sleep -Seconds 3
try { [void][System.IO.File]::ReadAllText('C:\Sonde\eicar.com'); Write-Host '  fichier encore lisible' } catch { Write-Host ('  lecture : ' + $_.Exception.Message) }
Start-Sleep -Seconds 25
Write-Host ('  fichier present : ' + (Test-Path 'C:\Sonde\eicar.com'))

Write-Host '=== Lecture par compte'
foreach ($compte in @(@('LocalService', 'NT AUTHORITY\LOCAL SERVICE'), @('Systeme', 'NT AUTHORITY\SYSTEM'))) {
    $nom = 'Sonde-' + $compte[0]
    $sortie = $d + '\' + $compte[0] + '.json'
    $a = New-ScheduledTaskAction -Execute "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument ('-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "C:\Sonde\lecture.ps1" -Sortie "' + $sortie + '"')
    $q = New-ScheduledTaskPrincipal -UserId $compte[1] -LogonType ServiceAccount
    Register-ScheduledTask -TaskName $nom -Action $a -Principal $q -Force | Out-Null
    Start-ScheduledTask -TaskName $nom
    $limite = (Get-Date).AddSeconds(240)
    do { Start-Sleep -Seconds 2; $t = Get-ScheduledTask -TaskName $nom } while ($t.State -eq 'Running' -and (Get-Date) -lt $limite)
    Write-Host ('  ' + $nom + ' : etat ' + $t.State + ', resultat ' + (Get-ScheduledTaskInfo -TaskName $nom).LastTaskResult)
    if (Test-Path $sortie) { Write-Host ('::group::' + $nom); Write-Host ([System.IO.File]::ReadAllText($sortie)); Write-Host '::endgroup::' }
}
Write-Host '=== Tache lancee par les evenements : passages'
Set-MpPreference -DisableRealtimeMonitoring $true; Start-Sleep -Seconds 5
Set-NetFirewallProfile -Profile Private -Enabled False; Start-Sleep -Seconds 5; Set-NetFirewallProfile -Profile Private -Enabled True; Start-Sleep -Seconds 5
if (Test-Path C:\Sonde\evenements.txt) { Get-Content C:\Sonde\evenements.txt } else { Write-Host '  aucun' }
Get-WinEvent -LogName 'Microsoft-Windows-Windows Firewall With Advanced Security/Firewall' -MaxEvents 4 | ForEach-Object { Write-Host ('  parefeu : ' + $_.Id + ' ' + $_.TimeCreated) }
exit 0
