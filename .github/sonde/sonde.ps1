# Sonde temporaire : ce que Windows accepte comme certificat maison (sera retirée)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'GitHub seulement' }
$x509 = 'System.Security.Cryptography.X509Certificates.'
$chrono = [System.Diagnostics.Stopwatch]::StartNew()
function Titre($t) { Write-Host ''; Write-Host ('=== ' + $t + ' === ' + [int]$chrono.Elapsed.TotalSeconds + ' s') }
function Natif([string]$Programme, [string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    $r = (& $Programme @Arguments 2>&1 | ForEach-Object { [string]$_ }) -join "`n"
    $script:CodeNatif = $LASTEXITCODE
    return $r
}

function ConvertTo-Der([byte]$Balise, [byte[]]$Contenu) {
    $taille = $Contenu.Length
    if ($taille -lt 128) { $entete = [byte[]]@($Balise, $taille) }
    elseif ($taille -lt 256) { $entete = [byte[]]@($Balise, 0x81, $taille) }
    else { $entete = [byte[]]@($Balise, 0x82, ($taille -shr 8), ($taille -band 255)) }
    return , [byte[]]($entete + $Contenu)
}
function Get-LimitesNoms([string[]]$Noms, [string[]]$Adresses) {
    $liste = [byte[]]@()
    foreach ($nom in $Noms) { $liste += ConvertTo-Der 0x30 (ConvertTo-Der 0x82 ([System.Text.Encoding]::ASCII.GetBytes($nom))) }
    foreach ($ip in $Adresses) { $liste += ConvertTo-Der 0x30 (ConvertTo-Der 0x87 ([byte[]]([System.Net.IPAddress]::Parse($ip).GetAddressBytes() + @(255, 255, 255, 255)))) }
    return , (ConvertTo-Der 0x30 (ConvertTo-Der 0xA0 $liste))
}
function Nouvelle-Serie { $s = New-Object byte[] 16; [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($s); $s[0] = [byte](($s[0] -band 0x3F) + 1); return , $s }
function Nouvelle-Demande($Sujet, $Cle, $Extensions) {
    $d = New-Object ($x509 + 'CertificateRequest')($Sujet, $Cle, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    foreach ($e in $Extensions) { $d.CertificateExtensions.Add($e) }
    return $d
}
$oids = New-Object System.Security.Cryptography.OidCollection
[void]$oids.Add((New-Object System.Security.Cryptography.Oid '1.3.6.1.5.5.7.3.1'))
$usageServeur = New-Object ($x509 + 'X509EnhancedKeyUsageExtension')($oids, $false)
function Extension-Noms([string[]]$Noms, [string[]]$Adresses) {
    $liste = [byte[]]@()
    foreach ($nom in $Noms) { $liste += ConvertTo-Der 0x82 ([System.Text.Encoding]::ASCII.GetBytes($nom)) }
    foreach ($ip in $Adresses) { $liste += ConvertTo-Der 0x87 ([System.Net.IPAddress]::Parse($ip).GetAddressBytes()) }
    return (New-Object ($x509 + 'X509Extension')('2.5.29.17', (ConvertTo-Der 0x30 $liste), $false))
}

Titre 'Machine'
$os = Get-CimInstance Win32_OperatingSystem
Write-Host ($os.Caption + ' ' + $os.Version + ' ' + $env:PROCESSOR_ARCHITECTURE + ' ; .NET ' + (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full').Release + ' ; ' + (Natif 'curl.exe' @('--version')).Split("`n")[0])
$ip = [string]@(Get-NetIPConfiguration | Where-Object { $null -ne $_.IPv4DefaultGateway })[0].IPv4Address[0].IPAddress
Write-Host ('COMPUTERNAME ' + $env:COMPUTERNAME + ' ; nom DNS ' + [System.Net.Dns]::GetHostName() + ' ; ' + $ip)
Write-Host ('écoute sur 443 : ' + (@(Get-NetTCPConnection -State Listen -LocalPort 443 -ErrorAction SilentlyContinue | ForEach-Object { $_.LocalAddress + ' pid ' + $_.OwningProcess }) -join ' ; '))

Titre 'Racine en mémoire, feuilles signées, clé du serveur gardée par Windows'
$t = [System.Diagnostics.Stopwatch]::StartNew()
$noms = @([System.Net.Dns]::GetHostName(), ([System.Net.Dns]::GetHostName() + '.local'), 'localhost')
$cleRacine = New-Object System.Security.Cryptography.RSACng 3072
$sujetRacine = New-Object ($x509 + 'X500DistinguishedName') ('CN="Sentinelle XDR - ' + $env:COMPUTERNAME + ' - essai"')
$debut = [DateTimeOffset]::UtcNow.AddDays(-1)
$demande = Nouvelle-Demande $sujetRacine $cleRacine @()
$ski = New-Object ($x509 + 'X509SubjectKeyIdentifierExtension')($demande.PublicKey, $false)
foreach ($e in @(
        (New-Object ($x509 + 'X509BasicConstraintsExtension')($true, $true, 0, $true)),
        (New-Object ($x509 + 'X509KeyUsageExtension')([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign, $true)),
        $usageServeur, $ski,
        (New-Object ($x509 + 'X509Extension')('2.5.29.30', (Get-LimitesNoms $noms @($ip)), $true)))) { $demande.CertificateExtensions.Add($e) }
$signature = [System.Security.Cryptography.X509Certificates.X509SignatureGenerator]::CreateForRSA($cleRacine, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
$racine = $demande.Create($sujetRacine, $signature, $debut, $debut.AddDays(3700), (Nouvelle-Serie))
Write-Host ('racine : ' + $t.ElapsedMilliseconds + ' ms, clé privée attachée ' + $racine.HasPrivateKey + ', éphémère ' + $cleRacine.Key.IsEphemeral)
$valeurSki = [byte[]]($ski.RawData[2..($ski.RawData.Length - 1)])
$aki = New-Object ($x509 + 'X509Extension')('2.5.29.35', (ConvertTo-Der 0x30 (ConvertTo-Der 0x80 $valeurSki)), $false)

$p = New-Object System.Security.Cryptography.CngKeyCreationParameters
$p.Provider = [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider
$p.KeyCreationOptions = [System.Security.Cryptography.CngKeyCreationOptions]'MachineKey, OverwriteExistingKey'
$p.ExportPolicy = [System.Security.Cryptography.CngExportPolicies]::None
$p.Parameters.Add((New-Object System.Security.Cryptography.CngProperty('Length', [BitConverter]::GetBytes(3072), [System.Security.Cryptography.CngPropertyOptions]::None)))
$cng = [System.Security.Cryptography.CngKey]::Create((New-Object System.Security.Cryptography.CngAlgorithm('RSA')), 'Sentinelle-XDR-Sonde', $p)
$cleServeur = New-Object System.Security.Cryptography.RSACng $cng
$fichierCle = Join-Path $env:ProgramData ('Microsoft\Crypto\Keys\' + $cng.UniqueName)
Write-Host ('fichier de clé : ' + (Test-Path -LiteralPath $fichierCle) + ' ; droits : ' + (@((Get-Acl -LiteralPath $fichierCle).Access | ForEach-Object { [string]$_.IdentityReference + ' ' + $_.FileSystemRights }) -join ' ; '))
function Nouvelle-Feuille($Nom, $Noms, $Adresses, $Debut, $Fin) {
    $sujet = New-Object ($x509 + 'X500DistinguishedName') ('CN="' + $Nom + '"')
    $d = Nouvelle-Demande $sujet $cleServeur @(
        (New-Object ($x509 + 'X509BasicConstraintsExtension')($false, $false, 0, $true)),
        (New-Object ($x509 + 'X509KeyUsageExtension')([System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]'DigitalSignature, KeyEncipherment', $true)),
        $usageServeur, (Extension-Noms $Noms $Adresses), $aki)
    $c = $d.Create($racine.SubjectName, $signature, $Debut, $Fin, (Nouvelle-Serie))
    $avec = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::CopyWithPrivateKey($c, $cleServeur)
    $avec.FriendlyName = 'Sentinelle XDR (sonde)'
    return $avec
}
$feuille1 = Nouvelle-Feuille $env:COMPUTERNAME $noms @($ip) $debut $debut.AddDays(800)
$feuille2 = Nouvelle-Feuille $env:COMPUTERNAME $noms @($ip) $debut $debut.AddDays(790)
$future = Nouvelle-Feuille $env:COMPUTERNAME $noms @($ip) $debut.AddDays(730) $debut.AddDays(1530)
$piegeNom = Nouvelle-Feuille 'autre-nom.test' @('autre-nom.test') @() $debut $debut.AddDays(100)
$piegeIp = Nouvelle-Feuille '127.0.0.2' @() @('127.0.0.2') $debut $debut.AddDays(100)
$cleRacine.Dispose()
Write-Host ('tout est signé en ' + $t.ElapsedMilliseconds + ' ms')
$magasin = New-Object ($x509 + 'X509Store')('My', 'LocalMachine')
$magasin.Open('ReadWrite')
foreach ($c in @($feuille1, $feuille2, $future, $piegeNom, $piegeIp)) { $magasin.Add($c) }
$magasin.Close()
foreach ($c in @(Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Issuer -eq $racine.Subject })) { Write-Host ('  ' + $c.Thumbprint + ' ' + $c.Subject + ' ' + $c.NotBefore.ToString('s') + ' -> ' + $c.NotAfter.ToString('s') + ' clé ' + $c.HasPrivateKey + ' « ' + $c.FriendlyName + ' »') }
$fichierRacine = Join-Path $env:RUNNER_TEMP 'racine.cer'
[System.IO.File]::WriteAllBytes($fichierRacine, $racine.RawData)
Write-Host (Natif 'certutil.exe' @('-dump', $fichierRacine))

Titre 'Liaisons http.sys'
$appid = 'appid={4dc3e181-e14b-4a21-b022-59fc669b0914}'
foreach ($l in @(@(8443, $feuille1, 'disablelegacytls=enable'), @(8444, $piegeNom, ''), @(8445, $piegeIp, ''))) {
    $a = @('http', 'add', 'sslcert', ('ipport=0.0.0.0:' + $l[0]), ('certhash=' + $l[1].Thumbprint), $appid, 'certstorename=MY')
    if ($l[2] -ne '') { $a += $l[2] }
    $r = Natif 'netsh.exe' $a
    Write-Host ([string]$l[0] + ' ' + $l[2] + ' : code ' + $script:CodeNatif + ' ' + $r.Trim())
}
Write-Host (Natif 'netsh.exe' @('http', 'show', 'sslcert', 'ipport=0.0.0.0:8443')) ; Write-Host ('code ' + $script:CodeNatif)
Write-Host (Natif 'netsh.exe' @('http', 'show', 'sslcert', 'ipport=0.0.0.0:9999')) ; Write-Host ('sans liaison : code ' + $script:CodeNatif)
$serveur = Start-Job {
    $h = New-Object System.Net.HttpListener
    foreach ($port in 8443, 8444, 8445) { $h.Prefixes.Add('https://+:' + $port + '/') }
    $h.Start()
    while ($true) {
        $c = $h.GetContext()
        $o = [System.Text.Encoding]::UTF8.GetBytes('<!doctype html><title>Sentinelle sonde</title><p>bonjour ' + $c.Request.Url.Port + '</p>')
        $c.Response.ContentType = 'text/html; charset=utf-8'; $c.Response.OutputStream.Write($o, 0, $o.Length); $c.Response.Close()
    }
}
Start-Sleep -Seconds 5
Receive-Job $serveur
Write-Host ('écoute : ' + (@(Get-NetTCPConnection -State Listen | Where-Object { @(8443, 8444, 8445) -contains $_.LocalPort } | ForEach-Object { $_.LocalAddress + ':' + $_.LocalPort + ' pid ' + $_.OwningProcess }) -join ' ; '))
Add-Content -LiteralPath (Join-Path $env:windir 'System32\drivers\etc\hosts') -Value ("`r`n" + $ip + ' autre-nom.test') -Encoding ASCII

$adresses = @(('https://' + $ip + ':8443/'), ('https://' + $env:COMPUTERNAME + ':8443/'), 'https://localhost:8443/', 'https://autre-nom.test:8444/', 'https://127.0.0.2:8445/')
function Essai-Net([string]$Url) {
    try { $q = [System.Net.HttpWebRequest]::Create($Url); $q.Timeout = 20000; $q.KeepAlive = $false; $r = $q.GetResponse(); $c = [int]$r.StatusCode; $r.Close(); return ('OK ' + $c) }
    catch { $e = $_.Exception; while ($null -ne $e.InnerException -and $e -isnot [System.Net.WebException]) { $e = $e.InnerException }; $d = $e; while ($null -ne $d.InnerException) { $d = $d.InnerException }; return ('REFUS ' + [string]$e.Status + ' : ' + $d.Message) }
}
function Essai-Clients([string]$Quand) {
    Titre $Quand
    foreach ($a in $adresses) {
        Write-Host ('  ' + $a)
        Write-Host ('     .NET  : ' + (Essai-Net $a))
        $r = Natif 'curl.exe' @('-sS', '-o', 'NUL', '-w', 'code %{http_code}', $a); Write-Host ('     curl  : ' + $script:CodeNatif + ' ' + $r)
        $r = Natif 'curl.exe' @('-sS', '--ssl-no-revoke', '-o', 'NUL', '-w', 'code %{http_code}', $a); Write-Host ('     curl --ssl-no-revoke : ' + $script:CodeNatif + ' ' + $r)
    }
}
$edge = @(@(${env:ProgramFiles(x86)}, $env:ProgramFiles) | ForEach-Object { Join-Path $_ 'Microsoft\Edge\Application\msedge.exe' } | Where-Object { Test-Path $_ })[0]
Write-Host ('Edge ' + (Get-Item $edge).VersionInfo.ProductVersion)
function Essai-Edge([string]$Url) {
    $vu = Join-Path $env:RUNNER_TEMP 'edge.html'
    $p = Start-Process -FilePath $edge -ArgumentList ('--headless=new --do-not-de-elevate --disable-gpu --no-first-run --user-data-dir="' + (Join-Path $env:RUNNER_TEMP 'edge') + '" --virtual-time-budget=5000 --dump-dom ' + $Url) -RedirectStandardOutput $vu -PassThru
    if (-not $p.WaitForExit(90000)) { $p.Kill() }
    Start-Sleep -Seconds 2
    $h = [string](Get-Content -LiteralPath $vu -Raw -Encoding UTF8)
    if ($h -match 'bonjour \d+') { return $Matches[0] }
    $e = @([regex]::Matches($h, 'ERR_[A-Z_]+') | ForEach-Object { $_.Value } | Select-Object -Unique) -join ','
    return ('REFUS ' + $e + ' (' + $h.Length + ' caractères)')
}
Essai-Clients 'Avant confiance'
Write-Host ('  Edge ' + $adresses[0] + ' : ' + (Essai-Edge $adresses[0]))
$magasin = New-Object ($x509 + 'X509Store')('Root', 'LocalMachine'); $magasin.Open('ReadWrite'); $magasin.Add((New-Object ($x509 + 'X509Certificate2') $fichierRacine)); $magasin.Close()
Essai-Clients 'Après confiance (magasin Racine de la machine)'
foreach ($a in $adresses) { Write-Host ('  Edge ' + $a + ' : ' + (Essai-Edge $a)) }
foreach ($c in @($feuille1, $piegeNom, $piegeIp)) {
    $ch = New-Object ($x509 + 'X509Chain') $true; $ch.ChainPolicy.RevocationMode = 'NoCheck'
    $ok = $ch.Build($c); Write-Host ('  chaîne Windows ' + $c.Subject + ' : ' + $ok + ' ' + (@($ch.ChainStatus | ForEach-Object { [string]$_.Status }) -join ','))
}

Titre 'Firefox'
$ff = @(@($env:ProgramFiles, ${env:ProgramFiles(x86)}) | ForEach-Object { Join-Path $_ 'Mozilla Firefox\firefox.exe' } | Where-Object { Test-Path $_ })[0]
Write-Host ('Firefox : ' + $ff)
if ($ff) {
    foreach ($a in $adresses) {
        $photo = Join-Path $env:RUNNER_TEMP ('ff-' + ($a -replace '[^a-z0-9]', '') + '.png')
        $p = Start-Process -FilePath $ff -ArgumentList ('--headless --no-remote --screenshot "' + $photo + '" ' + $a) -PassThru
        if (-not $p.WaitForExit(60000)) { $p.Kill() }
        Write-Host ('  ' + $a + ' : photo ' + (Test-Path $photo))
        if (Test-Path $photo) { New-Item -ItemType Directory resultats -Force | Out-Null; Copy-Item $photo resultats }
    }
}

Titre 'PHP'
$php = Get-Command php.exe -ErrorAction SilentlyContinue
if ($php) {
    $pem = Join-Path $env:RUNNER_TEMP 'racine.pem'
    [System.IO.File]::WriteAllText($pem, "-----BEGIN CERTIFICATE-----`n" + [Convert]::ToBase64String($racine.RawData, 'InsertLineBreaks') + "`n-----END CERTIFICATE-----`n")
    $essai = Join-Path $env:RUNNER_TEMP 'essai.php'
    [System.IO.File]::WriteAllText($essai, '<?php foreach ([["localhost",8443,"localhost"],["127.0.0.1",8443,"localhost"],["autre-nom.test",8444,"autre-nom.test"]] as [$h,$p,$n]) { $c = stream_context_create(["ssl"=>["cafile"=>$argv[1],"peer_name"=>$n,"capture_peer_cert"=>true,"verify_peer"=>true]]); $t = microtime(true); $s = @stream_socket_client("ssl://$h:$p", $e, $m, 5, STREAM_CLIENT_CONNECT, $c); echo $h, " ", $s ? "OK" : "REFUS $e $m " . (error_get_last()["message"] ?? ""), " ", round(1000*(microtime(true)-$t)), " ms"; if ($s) { $x = openssl_x509_parse(stream_context_get_params($s)["options"]["ssl"]["peer_certificate"]); echo " fin ", date("c", $x["validTo_time_t"]); } echo "\n"; }')
    Write-Host ((Natif $php.Source @('-v')).Split("`n")[0])
    Write-Host (Natif $php.Source @($essai, $pem))
} else { Write-Host 'pas de PHP ici' }

Titre 'Versions de TLS (disablelegacytls sur 8443 seulement)'
foreach ($v in '1.0', '1.1', '1.2', '1.3') {
    foreach ($port in 8443, 8444) {
        $r = Natif 'curl.exe' @('-k', '-sS', ('--tlsv' + $v), '--tls-max', $v, '-o', 'NUL', '-w', 'code %{http_code}', ('https://' + $ip + ':' + $port + '/')); Write-Host ('  TLS ' + $v + ' port ' + $port + ' : ' + $script:CodeNatif + ' ' + $r)
    }
}

Titre 'Changement de certificat sans coupure'
function Certificat-Servi {
    $tcp = New-Object System.Net.Sockets.TcpClient($ip, 8443)
    $ssl = New-Object System.Net.Security.SslStream($tcp.GetStream(), $false, { $true })
    $ssl.AuthenticateAsClient($ip)
    $s = $ssl.RemoteCertificate.GetCertHashString(); $ssl.Close(); $tcp.Close(); return $s
}
Write-Host ('  servi : ' + (Certificat-Servi) + ' (feuille 1 : ' + $feuille1.Thumbprint + ')')
$r = Natif 'netsh.exe' @('http', 'update', 'sslcert', 'ipport=0.0.0.0:8443', ('certhash=' + $feuille2.Thumbprint), $appid, 'certstorename=MY')
Write-Host ('  update : code ' + $script:CodeNatif + ' ' + $r.Trim())
Write-Host ('  servi : ' + (Certificat-Servi) + ' (feuille 2 : ' + $feuille2.Thumbprint + ')')
Write-Host (Natif 'netsh.exe' @('http', 'show', 'sslcert', 'ipport=0.0.0.0:8443'))
# même chose par une tâche programmée, compte Système, commande écrite dans la tâche
$commande = '$c = @(Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Issuer -eq ''' + $racine.Subject + ''' -and $_.NotBefore -lt (Get-Date) -and $_.Subject -eq ''CN=' + $env:COMPUTERNAME + ''' } | Sort-Object NotAfter)[-1]; netsh.exe http update sslcert ipport=0.0.0.0:8443 (''certhash='' + $c.Thumbprint) ''appid={4dc3e181-e14b-4a21-b022-59fc669b0914}'' certstorename=MY'
Write-Host ('  sujet de la racine : ' + $racine.Subject)
$action = New-ScheduledTaskAction -Execute (Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe') -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "' + $commande + '; exit $LASTEXITCODE"')
Register-ScheduledTask -TaskName 'Sonde HTTPS' -Action $action -Principal (New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest) -Trigger (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At 4am) -Force | Out-Null
Start-ScheduledTask 'Sonde HTTPS'
do { Start-Sleep -Milliseconds 500 } while (@(267009, 267011, 267045) -contains [int64](Get-ScheduledTaskInfo 'Sonde HTTPS').LastTaskResult)
Write-Host ('  tâche : ' + (Get-ScheduledTaskInfo 'Sonde HTTPS').LastTaskResult + ' ; servi : ' + (Certificat-Servi) + ' (attendu : feuille 1)')
Unregister-ScheduledTask 'Sonde HTTPS' -Confirm:$false

Titre 'Retrait'
foreach ($port in 8443, 8444, 8445) { $r = Natif 'netsh.exe' @('http', 'delete', 'sslcert', ('ipport=0.0.0.0:' + $port)); Write-Host ('  ' + $port + ' : ' + $script:CodeNatif + ' ' + $r.Trim()) }
Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Issuer -eq $racine.Subject } | Remove-Item
Get-ChildItem Cert:\LocalMachine\Root | Where-Object { $_.Thumbprint -eq $racine.Thumbprint } | Remove-Item
Write-Host ('  clé encore là : ' + (Test-Path -LiteralPath $fichierCle))
[System.Security.Cryptography.CngKey]::Open('Sentinelle-XDR-Sonde', [System.Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider, [System.Security.Cryptography.CngKeyOpenOptions]::MachineKey).Delete()
Write-Host ('  clé après suppression : ' + (Test-Path -LiteralPath $fichierCle))
Titre 'Fin'
