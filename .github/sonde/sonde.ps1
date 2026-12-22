$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$d = 'C:\Sonde'
New-Item -ItemType Directory $d -Force | Out-Null
icacls.exe $d /grant '*S-1-5-19:(OI)(CI)M' | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'lecture.ps1') $d
Write-Host '=== Protection activee, exclusions retirees, fichier d essai EICAR'
Set-MpPreference -DisableRealtimeMonitoring $false
Remove-MpPreference -ExclusionPath 'C:\', 'D:\'
Start-Sleep -Seconds 10
Get-MpPreference | Select-Object -Property @('DisableRealtimeMonitoring', 'ExclusionPath') | Format-List | Out-String | Write-Host
Write-Host ('  temps reel : ' + (Get-MpComputerStatus).RealTimeProtectionEnabled)
$eicar = 'X5O!P%@AP[4\PZX54(P^)7CC)7}$' + 'EICAR-STANDARD-' + 'ANTIVIRUS-TEST-FILE!$H+H*'
try { [System.IO.File]::WriteAllText('C:\Sonde\eicar.com', $eicar); Write-Host '  ecrit' } catch { Write-Host ('  ecriture : ' + $_.Exception.Message) }
Start-Sleep -Seconds 4
try { [void][System.IO.File]::ReadAllText('C:\Sonde\eicar.com'); Write-Host '  fichier encore lisible' } catch { Write-Host ('  lecture : ' + $_.Exception.Message) }
Start-Sleep -Seconds 25
Write-Host ('  fichier present : ' + (Test-Path 'C:\Sonde\eicar.com'))
Add-MpPreference -ExclusionPath 'C:\SondeExclue'
Start-Sleep -Seconds 5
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
exit 0
