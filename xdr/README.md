# Sentinelle XDR — la console de sécurité de la maison

Tableau de bord **local** pour surveiller et protéger le réseau d'une **Freebox** (pensé pour la Freebox Ultra), à installer sur **un PC Windows 11** de la maison (IIS et PHP 8.1 à 8.5, installés s'ils manquent). Les autres PC, téléphones et tablettes ouvrent sa console. Aucune donnée ne part dans un cloud. L'interface est en français, avec un thème sombre en dégradé bleu → rouge.

![Tableau de bord](docs/captures/tableau-de-bord.jpg)

> **Démonstration intégrée.** Tant que la Freebox n'est pas associée, Sentinelle tourne sur une Freebox **simulée** (17 appareils, trafic vivant, Player TV) avec un **incident fictif** à traiter : un module Wi-Fi inconnu ouvre un port telnet par UPnP, usurpe une adresse IP et contacte des domaines malveillants. Vous pouvez tout essayer sans rien risquer.

---

## Ce que fait Sentinelle

| Onglet | Ce que vous voyez et pouvez faire |
|---|---|
| **Tableau de bord** | Score de sécurité (A à E), débits Internet en direct, alertes récentes, tous les appareils avec leur icône, leur IP, leur connexion (Wi-Fi 2,4/5/6 GHz et signal, ou prise Ethernet), leurs débits et « ce qu'ils font en ce moment » (services détectés par DNS). |
| **Appareils** | Recherche et filtres (en ligne, Wi-Fi, Ethernet, nouveaux, coupés). Fiche complète par appareil : adresses, fabricant, profil, historique de trafic sur 6 h, journal, domaines consultés. **Actions** : couper Internet (30 min, 1 h, 2 h, 8 h ou jusqu'à nouvel ordre), rétablir, **isoler**, réveiller (Wake-on-LAN), renommer, marquer comme connu ou inconnu. |
| **Mes PC** | Pour chaque PC Windows équipé de l'agent : **antivirus, pare-feu, mises à jour, réglages de sécurité**, menaces trouvées par l'antivirus, version de Windows et date de ses derniers correctifs. Chaque problème est expliqué, avec le chemin exact pour le corriger. Un PC n'est suivi qu'après **votre accord**, code à l'appui. |
| **Enfants** | Pour chaque enfant (ses appareils regroupés) : **temps passé par application ou site**, **heures d'activité** (la nuit en évidence), détail jour par jour, dernières activités, alertes (activité la nuit, **contournement du filtrage** par VPN, DNS chiffré ou relais privé iCloud, site adulte bloqué). **Protections** par enfant : filtre adulte, recherche sécurisée et mode restreint YouTube, **applications bloquées** (TikTok, Snapchat, Fortnite…). Rapport de la semaine sur le téléphone. |
| **Trafic** | Historique sur 1 h, 24 h ou 7 jours (statistiques de la box), appareils les plus actifs, vue en tableau. |
| **Performances** | **Ce qui freine chaque appareil**, classé par impact, avec la correction : câble limité à 100 Mb/s, signal Wi-Fi faible, appareil resté en 2,4 GHz, canal encombré par les voisins, ligne saturée, fibre hors tolérance, box trop chaude. **Tests de débit** : « cet appareil » (téléphone, tablette ou PC que vous tenez, jusqu'au serveur) et « la fibre » (depuis le serveur). Disponibilité de la connexion et coupures relevées. **Rien n'est bridé** : aucun appareil n'est ralenti pour en accélérer un autre. |
| **Menaces** | Alertes expliquées en clair, avec la référence **MITRE ATT&CK** quand elle existe et une **correction en un clic** quand la box le permet. Vous pouvez aussi « accepter le risque », pour éviter de crouler sous les alertes. |
| **Contrôle d'accès** | Profils Freebox (un profil = les appareils d'une personne) : coupure immédiate ou minutée, **horaires** (ex. « 21 h 30 → 7 h, du dimanche au jeudi ») et semaine type visuelle. |
| **Exposition** | Tout ce qui est ouvert sur Internet : **pare-feu IPv6**, redirections de ports (avec niveau de risque), **UPnP** et ses ouvertures, DMZ, accès distant à Freebox OS, FTP, partage Windows. |
| **Wi-Fi** | Réseaux, chiffrement (WPA2, WPA3), canaux, filtrage par adresse MAC (liste noire ou liste blanche). La clé Wi-Fi n'est jamais affichée. |
| **Ma Freebox** | Modèle, version de Freebox OS, connexion fibre (puissance optique), IP publiques, DHCP, prises Ethernet, températures, redémarrage. **Mises à jour** : votre version comparée aux versions annoncées dans l'actualité. |
| **TV** | **Télécommande** du Player (allumer, chaînes, volume, muet, pause, numéro de chaîne), **chaînes** avec logo et programme en cours (touchez-en une pour la mettre sur la TV), **applications** (TV en direct, Replay, Netflix, YouTube, Prime Video, enregistrements, radio, et celles que vous utilisez sur le Player), actualités du Player. |
| **Actualités Free** | Univers Freebox et Freenews, rangés par thème (mises à jour, Freebox, Player, Free Mobile, sécurité…). |
| **Journal** | Événements du réseau (connexions, nouveaux appareils, coupures) et **audit** de toutes les actions et connexions à la console. |
| **Paramètres** | Association de la Freebox et droits accordés, mot de passe, connexion chiffrée (HTTPS), **double authentification (TOTP)**, seuils de détection, AdGuard Home, notifications sur téléphone, sources d'actualités, tâche planifiée, diagnostic de l'installation. |

**Détections incluses** : pare-feu IPv6 coupé · DMZ · UPnP et ports ouverts par UPnP · redirections dangereuses (RDP, SMB, Telnet, VNC, bases de données…) · administration de la box ouverte sur Internet · FTP distant ou anonyme · partage de la box sans mot de passe · Wi-Fi WEP/TKIP · WPS · **nouvel appareil** · **adresse IP revendiquée par deux appareils** (usurpation ARP) · **envoi massif inhabituel** (fuite de données ou botnet) · domaine malveillant · minage de cryptomonnaie · rafales de domaines inexistants (logiciel malveillant qui génère des adresses, DGA) · console Sentinelle en HTTP, ou HTTPS en panne · surveillance continue arrêtée · tentatives répétées de connexion.

**Sur les PC équipés de l'agent** : antivirus absent, coupé ou périmé · menace trouvée, autorisée ou non éliminée · **exclusion ajoutée à l'antivirus** · pare-feu coupé ou ouvert à toutes les connexions · correctifs en retard · Windows qui n'est plus corrigé, ou bientôt · mises à jour désactivées ou suspendues · redémarrage en attente · contrôle de compte d'utilisateur (UAC) coupé · bureau à distance mal protégé · SMBv1 · disque plein · horloge décalée · agent retiré ou muet.

---

## Ce que Sentinelle ne fait pas (à lire)

- **Ce n'est pas un XDR d'entreprise.** Un vrai XDR (CrowdStrike, SentinelOne, Microsoft Defender XDR…) voit les processus, les fichiers et les comptes de chaque ordinateur, et agit à distance dessus. Sentinelle observe le **réseau** à travers la Freebox (et le DNS, si vous ajoutez AdGuard Home) et, là où vous installez son agent, l'**état de la protection** des PC, rien de plus. Pour l'équivalent libre d'un XDR complet, regardez **Wazuh**.
- **L'agent ne protège pas un PC, il dit si le PC est protégé.** Il ne remplace ni Microsoft Defender ni Family Link, et n'existe que pour Windows 10 et 11 (ni téléphone, ni tablette, ni Mac, ni console).
- **Sentinelle ne voit pas le contenu** de la navigation (HTTPS). Avec AdGuard Home, elle voit les **noms de domaine** demandés. Un appareil qui utilise un DNS chiffré (DoH), un VPN ou le relais privé iCloud échappe à cette vue.
- **Couper Internet ≠ isoler du réseau local.** La Freebox coupe l'accès Internet d'un profil, mais l'appareil continue de parler aux autres appareils de la maison. Pour le Wi-Fi, Sentinelle ajoute un refus par adresse MAC, ce qui le sort du réseau. Pour un appareil **filaire**, il faut **débrancher le câble**, car la Freebox ne sait pas séparer un appareil filaire du reste du réseau (pas de VLAN).
- **Les horaires dépendent du PC serveur** au moment de la coupure : s'il est éteint à 21 h 30, la coupure n'a pas lieu. La fin de coupure, elle, est gérée par la box elle-même. Pour une garantie totale, doublez avec la planification de Freebox OS.
- **« Mises à jour à venir »** : Free ne publie pas de calendrier. Sentinelle repère les versions annoncées dans l'actualité et les compare à la vôtre. C'est une estimation, pas une information officielle.
- **Images des appareils** : Sentinelle affiche une icône selon le type et le fabricant détectés, pas une photo. Elle ne peut pas savoir à quoi ressemble votre appareil.
- **Légalité** : surveiller à son insu la navigation d'un adulte (conjoint compris) peut constituer un délit (articles 226-1 et 226-15 du Code pénal ; peines aggravées entre conjoints). Prévenez les personnes du foyer. Pour un enfant mineur, le contrôle parental est légitime : la CNIL recommande de l'en informer clairement.

---

## Installation

### Le fichier .exe, pour tous les PC de la maison

![L'installateur : rôle du PC, puis liste des changements](docs/captures/installateur.png)

`Sentinelle-XDR-Setup-1.5.1.exe` demande d'abord le rôle du PC :

| Rôle | Sur quels PC | Ce qu'il installe |
|---|---|---|
| **Serveur** | **un seul**, qui reste allumé, relié à la Freebox de préférence **en Ethernet** | la console, sa base de données et l'analyse du réseau chaque minute. Ajoute IIS et PHP 8.5 s'ils manquent |
| **Poste de consultation** | tous les autres | un raccourci « Sentinelle XDR » qui ouvre la console du serveur dans sa propre fenêtre (Edge ou Chrome) |

Dans les deux cas, la case **« Envoyer l'état de ce PC à la console »** ajoute l'**agent**, qui suit l'antivirus, le pare-feu et les mises à jour de ce PC : voir « Suivre l'état des PC Windows ». Décochée, rien ne tourne en arrière-plan sur un poste de consultation.

> **Pourquoi un seul serveur ?** Deux serveurs interrogeraient la box en double, appliqueraient les horaires de coupure deux fois, enverraient chaque alerte en double et tiendraient deux bases différentes. L'assistant prévient s'il trouve déjà un serveur sur le réseau.

1. **Sur le PC serveur**, lancez le fichier et choisissez **Serveur**. L'assistant analyse le PC **sans rien modifier**, montre la liste des changements, puis attend que vous cliquiez sur *Installer*. S'il manque IIS ou PHP, comptez quelques minutes.
2. À la fin, il ouvre Sentinelle : choisissez le mot de passe (10 caractères minimum). Pour la sécurité, cette étape n'est possible que **sur le serveur lui-même**.
3. Explorez la démonstration, puis passez à « Associer la Freebox » ci-dessous.
4. **Sur les autres PC**, lancez le même fichier, choisissez **Poste de consultation** et indiquez l'adresse du serveur (`http://ADRESSE-DU-PC/xdr/`). Le bouton *Tester* vérifie qu'il répond. L'assistant demande ensuite le **code du certificat**, que le serveur affiche à la fin de l'étape 1 : la console s'ouvre alors en HTTPS, sans avertissement. Avec l'agent, la dernière page affiche en plus le **code de ce PC**, à comparer dans la console.
5. **Sur un téléphone ou une tablette**, rien à installer : ouvrez cette même adresse dans le navigateur et suivez la page (voir « HTTPS de la console »).

Relancer le fichier sur le serveur le **met à jour**, sans toucher aux données (puis relancez-le sur les PC équipés de l'agent). **Mise à jour depuis la 1.4 ou avant** : la console passe en HTTPS, donc relancez aussi le fichier sur chaque autre PC, avec le code. La désinstallation se fait dans *Paramètres › Applications › Applications installées* ; elle conserve `C:\SentinelleDonnees`, IIS, PHP et AdGuard Home.

**« Windows a protégé votre ordinateur »** : ce fichier n'est pas signé (un certificat de signature est payant), Windows prévient donc que l'éditeur est inconnu. *Informations complémentaires* › *Exécuter quand même*. Si le navigateur retient le téléchargement pour la même raison, choisissez de le conserver dans la liste des téléchargements.

Si le **contrôle intelligent des applications** est activé sur un PC (Sécurité Windows › Contrôle des applications et du navigateur), il bloque les programmes inconnus et non signés, [sans exception possible](https://support.microsoft.com/fr-fr/windows/security/threat-malware-protection/smart-app-control-frequently-asked-questions) :

- **poste de consultation** : laissez-le activé. Ouvrez l'adresse du serveur dans Edge, puis **⋯** › *Autres outils* › *Applications* › *Installer ce site en tant qu'application* : le résultat est le même, mais sans l'agent : Windows bride les scripts non signés. Le certificat s'accepte alors à la main, avant d'installer l'application : voir ci-dessous ;
- **serveur** : il faut le désactiver. Un Windows à jour permet de le réactiver ensuite, mais il pourrait alors bloquer PHP ou l'analyse programmée.

**Accepter le certificat sans l'installateur** : ouvrez `http://ADRESSE-DU-PC/xdr/`, onglet *Mac, Linux* de la page d'aide, et téléchargez le certificat (*Conserver* si Edge hésite). Dans une invite de commandes **administrateur** (menu Démarrer › `cmd` › *Exécuter en tant qu'administrateur*), affichez ensuite son empreinte :

```bash
certutil -hashfile "%USERPROFILE%\Downloads\Sentinelle-XDR.crt" SHA256
```

Ses 16 premiers caractères doivent être ceux du code du certificat, lu sur l'écran du serveur. Sinon, supprimez le fichier. S'ils correspondent :

```bash
certutil -addstore Root "%USERPROFILE%\Downloads\Sentinelle-XDR.crt"
```

Pour le retirer un jour : `certlm.msc` › *Autorités de certification racines de confiance* › *Certificats* › « Sentinelle XDR ».

**Installation silencieuse** (invite de commandes administrateur) :

```bash
Sentinelle-XDR-Setup-1.5.1.exe /S /MODE=poste /SERVEUR=http://ADRESSE-DU-PC/xdr/ /CODE=1A2B-3C4D-5E6F-7081
```

| Option | Effet |
|---|---|
| `/S` | sans fenêtre. Seule, elle met à jour une installation existante, en gardant son rôle |
| `/MODE=serveur` ou `/MODE=poste` | rôle du PC |
| `/SERVEUR=http://…/xdr/` | adresse du serveur (poste) |
| `/CODE=…` | code du certificat (poste). Sans lui, un poste qui ne reconnaît pas déjà le serveur reste en `http://` : son raccourci ouvre alors une page d'aide |
| `/AGENT=1` ou `/AGENT=0` | ajoute l'agent, ou le retire. Sans cette option, une installation silencieuse ne l'ajoute jamais, et une mise à jour garde le choix déjà fait |
| `/BUREAU=0` | pas de raccourci sur le Bureau |
| `/HTTPS=0` | laisse la console en HTTP, ou l'y remet (serveur). À redonner à chaque mise à jour |
| `/PAREFEU=0` | ne touche ni au pare-feu ni au profil réseau (serveur) |
| `/ADGUARD=1` | installe aussi AdGuard Home (serveur) |

Code de sortie : 0 réussi, 1 échec (journal dans `C:\Program Files\Sentinelle XDR\journaux`), 2 options incorrectes, 3 refusé (Windows trop ancien, ou installation déjà ouverte), 4 tout est installé sauf l'agent (le plus souvent : serveur éteint, ou pas encore en 1.4.0), 5 certificat du serveur refusé, le plus souvent à cause d'un mauvais code : ce PC n'a pas été modifié.

### La version ZIP, pour choisir les dossiers

Elle installe le même serveur, avec le même script, mais permet de changer les dossiers, le site IIS ou le pool.

1. **Avant d'extraire, débloquez le ZIP** : clic droit sur le fichier › Propriétés › cochez **Débloquer** › OK. Puis clic droit › **Extraire tout**.
2. Double-cliquez sur **`INSTALLER.cmd`** et acceptez la demande d'administrateur. Si Windows affiche « Windows a protégé votre ordinateur » : *Informations complémentaires* › *Exécuter quand même*.
3. Le script **analyse d'abord, sans rien modifier**, puis affiche les changements prévus (`[à faire]`). Tapez **O** puis Entrée pour les appliquer.
4. À la fin, il donne les adresses à ouvrir, dont `http://localhost/xdr/` pour choisir le mot de passe sur le serveur.

**Ce que fait l'installation du serveur**, avec le .exe comme avec le ZIP. Elle reprend les leçons des installations déjà faites sur ce serveur (tutoriel IIS + PHP, Boussole, Missions) :

| Étape | Détail |
|---|---|
| Prérequis | seulement ce qui manque, jamais à la place d'un IIS ou d'un PHP existant : IIS avec FastCGI et filtrage des demandes, Visual C++ 2015-2022 x64 (**signature de Microsoft vérifiée**), PHP 8.5 officiel dans `C:\PHP` (**empreinte SHA-256 vérifiée**), réservé en écriture aux administrateurs. Tout est téléchargé et contrôlé **avant** de modifier Windows |
| Vérifications | IIS avec CGI/FastCGI, site « Default Web Site », PHP 8.1 ou plus et ses dépendances (Visual C++), branchement des `.php` sur PHP, `php.ini` (y compris le chemin entre guillemets que renvoie PHP 8.5) |
| `php.ini` | seulement si besoin, **après une copie** (`php.ini.avant-sentinelle-…`) : extensions `pdo_sqlite`, `curl`, `openssl`, `mbstring` ; PHP 8.5 : ligne `zend_extension=opcache` mise en commentaire et `register_argc_argv = Off` ; `open_basedir` complétée si vous l'utilisez. Votre fichier n'est pas réécrit : seules ces lignes changent |
| Application IIS | `/xdr` devient une **application à part**, dans son propre pool **« SentinelleXDR »**. Les visiteurs anonymes tournent sous l'identité de ce pool (avec `fastcgi.impersonate = 1`, PHP écrirait sinon sous `IUSR`). Si le dossier du site est ouvert en écriture à toutes les applications, celui de Sentinelle leur est refermé |
| Données | **`C:\SentinelleDonnees`, hors du site**, accessible au **seul pool de Sentinelle**, au système et aux administrateurs : aucune autre application du serveur ne peut lire la clé d'accès à votre Freebox. Une installation précédente (dossier `data` dans le site) y est déplacée |
| Copie | fichiers de l'application dans `C:\inetpub\wwwroot\xdr` ; jamais `config\config.php` ni les données. Seul le pool de Sentinelle est arrêté pendant la copie : vos autres applications continuent |
| Contrôle | l'API répond, tourne dans son pool, **écrit** ses données, et le code, les réglages et les certificats sont **invisibles depuis un navigateur**. En cas d'erreur IIS (500.19, 404.3, 500.21, 401.3, 503…), le script donne la cause probable |
| HTTPS | certificat fabriqué par ce PC, relié au port 443 (8443 si un autre site l'utilise déjà). Les autres sites et leurs certificats ne sont pas touchés. En cas d'échec, tout est remis comme avant et la console reste en HTTP. Voir « HTTPS de la console » |
| Tâches planifiées | « Sentinelle XDR » : une analyse par minute, lancée une première fois pour vérifier qu'elle marche. « Sentinelle XDR - Certificat HTTPS » : passe au certificat suivant tous les deux ans |
| Réseau | profil Public › Privé ; règles du pare-feu qui ouvrent les ports 80/443 à **tout Internet** limitées au réseau de la maison et aux VPN (Freebox, Tailscale) |
| AdGuard Home | proposé, facultatif : indispensable pour l'onglet Enfants (empreinte SHA-256 vérifiée) |

Le script se relance sans risque (c'est aussi la **mise à jour**) et écrit un **journal complet** : menu Démarrer › Sentinelle XDR › *Journaux d'installation* avec le .exe, à côté d'`INSTALLER.cmd` avec le ZIP (`journal-installation-sentinelle-….txt`).

**Options du ZIP** (invite de commandes administrateur, dans le dossier décompressé) :

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Installer-XDR.ps1 -Simulation
```

| Option | Effet |
|---|---|
| `-Simulation` | analyse et affiche le plan, sans rien modifier |
| `-DossierDonnees D:\SentinelleDonnees` | range les données ailleurs (un autre disque, par exemple) ; les mises à jour gardent ce dossier, même avec le .exe |
| `-DossierSite`, `-NomSite`, `-NomPool`, `-DossierPHP` | autre dossier, site IIS, pool, ou PHP ailleurs que dans celui d'IIS. À redonner à chaque mise à jour, avec le ZIP |
| `-SansHttps` | laisse la console en HTTP, ou l'y remet. À redonner à chaque mise à jour |
| `-SansPareFeu` | ne touche ni au pare-feu ni au profil réseau |
| `-AdGuard` / `-SansAdGuard` | installe AdGuard Home sans question / ne le propose pas |
| `-SansExtensions` | ne modifie jamais `php.ini` |
| `-Oui` | aucune question (AdGuard Home n'est alors installé qu'avec `-AdGuard`) |
| `-Desinstaller` | retire l'application, son pool et sa tâche ; **les données sont conservées** |

> L'installation est essayée à chaque modification sur de vrais Windows (détail dans « Ce qui a été vérifié »), mais pas sur votre serveur ni avec ses réglages. Si elle s'arrête, le message dit pourquoi, vos données n'ont pas été touchées, et le journal contient tout : envoyez-le si besoin.

### Installation manuelle (si le script échoue)

Invite de commandes **administrateur** :

1. **php.ini** (`C:\PHP\php.ini`) : retirez le `;` devant `extension=curl`, `extension=openssl`, `extension=pdo_sqlite` et `extension=mbstring`. En PHP 8.5, mettez un `;` devant une éventuelle ligne `zend_extension=opcache`. Si `open_basedir` est renseignée, ajoutez-y `;C:\SentinelleDonnees`.
2. Copiez le dossier dans `C:\inetpub\wwwroot\xdr` (sans `INSTALLER.cmd`, `docs` ni les fichiers `.md`).
3. Pool, application et identité (mêmes commandes que pour Missions) :

```bash
cd /d %windir%\system32\inetsrv
appcmd add apppool /name:SentinelleXDR /managedRuntimeVersion:"" /managedPipelineMode:Integrated
appcmd add app /site.name:"Default Web Site" /path:/xdr /physicalPath:"C:\inetpub\wwwroot\xdr"
appcmd set app "Default Web Site/xdr" /applicationPool:SentinelleXDR
appcmd set config "Default Web Site/xdr" -section:system.webServer/security/authentication/anonymousAuthentication /userName:"" /commit:apphost
```

4. Données hors du site, réservées au pool :

```bash
mkdir C:\SentinelleDonnees
icacls C:\SentinelleDonnees /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "IIS AppPool\SentinelleXDR:(OI)(CI)M"
icacls C:\SentinelleDonnees /remove:g "*S-1-5-32-545" "*S-1-5-11" "*S-1-1-0" "*S-1-5-32-568" "*S-1-5-17"
```

   Puis créez `C:\inetpub\wwwroot\xdr\config\config.php` (UTF-8 **sans** BOM) contenant : `<?php return ['data_dir' => 'C:/SentinelleDonnees'];`
5. Contrôle : `curl http://localhost/xdr/api.php?action=health` doit répondre `"writable":true` et `"pool":"SentinelleXDR"`.
6. Tâche planifiée : Sentinelle › Paramètres › **Surveillance continue** affiche la commande exacte, avec votre clé.
7. Pare-feu : aucune règle entrante HTTP/HTTPS ouverte à « Toute adresse » ; limitez-la au **sous-réseau local** (Pare-feu Windows Defender › Règles de trafic entrant › la règle › Étendue).

### Réserver le dossier de PHP aux administrateurs

Sous Windows 11, un dossier créé à la main à la racine de `C:` est **modifiable par tous les comptes du PC**. Si votre `C:\PHP` est dans ce cas, une application web piratée peut modifier PHP, donc atteindre toutes les autres applications, Sentinelle comprise. L'installation vous le signale (« Points à regarder »), mais n'y touche pas : ce PHP sert aussi à vos autres applications. Le PHP qu'elle installe elle-même est déjà protégé.

Dans un terminal **administrateur** (PowerShell ou invite de commandes), une ligne après l'autre :

1. Sauvegardez les droits actuels (la commande annonce 0 fichier traité, c'est normal : vérifiez que `C:\droits-php.txt` existe) :

```bash
icacls C:\PHP /save C:\droits-php.txt /T /C /Q
```

2. Gardez l'écriture là où PHP en a besoin (sessions, envois de fichiers, journal d'erreurs) :

```bash
icacls C:\PHP\temp /grant "*S-1-5-32-568:(OI)(CI)M" "*S-1-5-17:(OI)(CI)M"
icacls C:\PHP\logs /grant "*S-1-5-32-568:(OI)(CI)M" "*S-1-5-17:(OI)(CI)M"
```

   Regardez dans `php.ini` où mènent `session.save_path`, `upload_tmp_dir`, `sys_temp_dir` et `error_log` : pour tout autre sous-dossier de `C:\PHP`, lancez la même commande.

3. Passez le reste en lecture seule :

```bash
icacls C:\PHP /inheritance:d /grant:r "*S-1-5-32-545:(OI)(CI)RX" "*S-1-5-32-568:(OI)(CI)RX" "*S-1-5-17:(OI)(CI)RX"
icacls C:\PHP /remove:g "*S-1-5-11" "*S-1-1-0" /T /C /Q
```

4. Ouvrez vos autres applications et connectez-vous à chacune. En cas de problème, ceci remet les anciens droits :

```bash
icacls C:\ /restore C:\droits-php.txt /C /Q
```

Les codes `S-1-…` sont les mêmes dans toutes les langues de Windows : `S-1-5-32-568` désigne `IIS_IUSRS` (tous les pools), `S-1-5-17` `IUSR` (visiteurs anonymes), `S-1-5-32-545` Utilisateurs, `S-1-5-11` Utilisateurs authentifiés et `S-1-1-0` Tout le monde.

### HTTPS de la console

Sans HTTPS, votre mot de passe traverse le réseau de la maison en clair : un appareil piraté, ou un enfant débrouillard, peut le lire puis lever ses propres limites. L'installation du serveur met donc le HTTPS en place, et la console refuse ensuite toute connexion en clair venant d'un autre appareil.

> **Tutoriel illustré** (captures annotées, flèches et encadrés) : [`docs/Tutoriel-HTTPS.pdf`](docs/Tutoriel-HTTPS.pdf).

**À faire une fois sur chaque appareil**, car aucun ne peut connaître d'avance un certificat fabriqué chez vous :

| Appareil | À faire |
|---|---|
| **PC Windows** | lancez le `.exe`, « Poste de consultation », et saisissez le code du certificat |
| **iPhone, iPad** | ouvrez `http://ADRESSE-DU-PC/xdr/` dans Safari et suivez les étapes affichées, d'une traite : un profil téléchargé s'efface s'il n'est pas installé dans les 8 minutes |
| **Android** | même adresse, dans le navigateur. Comparez bien le code : Chrome y ignore les limites du certificat (voir plus bas). Android affichera ensuite « Il est possible que le réseau soit surveillé » ou « Autorité de certification installée » : c'est normal, il signale ainsi tout certificat ajouté à la main |
| **Mac, Linux** | même adresse : la page donne les étapes |
| **Appareil de passage** | n'installez rien, acceptez l'avertissement du navigateur : la connexion est chiffrée, mais rien ne prouve qu'elle mène à votre serveur |

**Où lire le code du certificat ?** Sur le serveur, à la fin de l'installation, puis dans Sentinelle : Paramètres › *Connexion chiffrée*. Il est aussi affiché sur les appareils déjà passés en HTTPS : « Mes PC » › *Ajouter un PC*. Ne le prenez jamais dans un message, ni sur la page d'aide ouverte en `http://` : c'est là qu'un intrus afficherait le sien.

![À gauche, le serveur affiche le code du certificat ; à droite, un autre PC le demande](docs/captures/code-certificat.png)

**Ensuite, changez le mot de passe de la console** s'il a déjà servi en HTTP : quelqu'un a pu le noter. Et gardez l'habitude de l'ouvrir par son raccourci : si l'adresse ne commence pas par `https://`, ou si le navigateur affiche « Non sécurisé », ne tapez pas le mot de passe (Chrome n'affiche plus de cadenas).

**Ce que vaut ce certificat**
- Il ne vaut que pour les noms et les adresses de **ce** serveur : volé ou détourné, il ne permettrait pas d'imiter votre banque. Windows, Edge, Chrome, Firefox et l'iPhone appliquent cette limite ; Chrome sur Android, non.
- La clé qui a signé les certificats n'est enregistrée nulle part. Celle du site reste sur le serveur, réservée à Windows et aux administrateurs, non exportable.
- Il est prêt pour dix ans : cinq certificats se relaient tout seuls, car un iPhone refuse ceux de plus de 825 jours. Les mises à jour ne changent pas le code.

**Si l'adresse du serveur change**, relancez l'installateur sur le serveur : il refait le certificat, et chaque appareil devra accepter le nouveau. Pour l'éviter, réservez l'adresse du PC : Freebox OS › Paramètres de la Freebox › DHCP › *Baux statiques*.

**Vos autres applications** du même site IIS s'ouvrent aussi en `https://`, avec ce certificat. Leur adresse en `http://` marche comme avant.

**Autres voies.** Avec un nom de domaine à vous, un certificat Let's Encrypt évite toute manipulation sur les appareils, mais il se renouvelle sans cesse et demande un accès au DNS de ce domaine : plus de réglages, pour le même chiffrement. Pour rester en HTTP malgré tout : `/HTTPS=0` (`.exe`) ou `-SansHttps` (ZIP).

---

## Associer la Freebox

> **Tutoriel illustré** (captures annotées, flèches et encadrés) : [`docs/Tutoriel-Associer-Freebox.pdf`](docs/Tutoriel-Associer-Freebox.pdf).

1. Paramètres › **Freebox** › **Associer ma Freebox**.
2. Allez devant la Freebox (le boîtier Server) : l'écran affiche une demande « Sentinelle XDR ». **Appuyez sur la flèche droite** pour accepter (vous avez environ 2 minutes).
3. **Accordez les droits**, faute de quoi la plupart des actions répondront « droit manquant » : ouvrez Freebox OS (`http://mafreebox.freebox.fr`) › Paramètres de la Freebox › **Gestion des accès** › onglet **Applications** › « Sentinelle XDR » › crayon, puis cochez :
   - « Modification des réglages de la Freebox » ;
   - « Accès au contrôle parental » ;
   - « Gestion des profils utilisateur » ;
   - « Contrôle du Freebox Player ».

   Le guide TV est déjà accordé par défaut. **Décochez en revanche ce dont Sentinelle n'a pas besoin** : toute nouvelle application reçoit d'office l'accès aux fichiers de la box, aux téléchargements, aux contacts, aux appels, aux enregistrements et aux machines virtuelles. Moins de droits, c'est moins de dégâts possibles si la clé d'accès était un jour volée.
4. **Fermez la porte** : Gestion des accès › Paramètres › décochez « Permettre les nouvelles demandes d'association ».
5. Dans Paramètres, la liste « Droits accordés à Sentinelle » doit afficher une coche pour chacun.

Par défaut, Sentinelle parle à la box en **HTTPS** (`https://mafreebox.freebox.fr`), en vérifiant le certificat avec les autorités Freebox fournies dans `certs/`. Elle bascule en HTTP local seulement si le HTTPS échoue (option désactivable).

### Créer les profils (pour couper Internet)

La Freebox coupe Internet **par profil**. Créez vos profils dans Freebox OS (Contrôle parental › Profils) et rangez-y les appareils de chacun. Si vous coupez un appareil qui n'a pas de profil, ou qui partage un profil, Sentinelle propose de lui créer un **profil dédié** sur la box.

---

## Suivre l'état des PC Windows

![Page Mes PC](docs/captures/mes-pc.jpg)

Une box ne sait pas si l'antivirus d'un PC est coupé. L'**agent** de Sentinelle le lit sur place et l'envoie à la console.

1. **Le serveur d'abord** : lancez `Sentinelle-XDR-Setup-1.5.1.exe` sur le PC serveur. Une console plus ancienne ne sait pas recevoir l'état des PC.
2. **Sur chaque PC**, lancez le même fichier et laissez cochée la case « Envoyer l'état de ce PC à la console ». La dernière page affiche un code, par exemple `K7PD-3MQX`.
3. **Dans la console** : **Mes PC** › comparez le code › **Accepter**. Un code différent ? Ce n'est pas votre PC : *Refuser*.
4. **Prévenez les personnes qui se servent du PC.** Elles peuvent tout vérifier : menu Démarrer › **« État envoyé à Sentinelle »** montre mot pour mot le dernier envoi.

| | |
|---|---|
| **Quand** | tous les quarts d'heure, et environ une minute après un changement de l'antivirus ou du pare-feu |
| **Ce qui part** | nom du PC, cartes réseau, version de Windows, antivirus et pare-feu, **nom** des menaces trouvées, dates des mises à jour, quelques réglages de sécurité, espace libre |
| **Ce qui ne part jamais** | nom d'utilisateur, fichiers ni leurs noms, programmes utilisés, sites visités, messages, dossiers exclus de l'antivirus (seulement leur nombre) |
| **Depuis où** | seulement la maison. Ailleurs, l'agent ne reconnaît ni la console ni la box (adresses MAC), et n'envoie rien |

**Pourquoi il ne donne pas de prise sur vos PC**
- Il **n'obéit à aucun ordre** : de la réponse de la console, il ne retient que « reçu », « en attente » ou « refusé ». Une console piratée ne pourrait rien lancer sur vos PC.
- Il tourne avec le compte Windows « Service local », qui n'est pas administrateur et ne peut pas modifier le programme de l'agent.
- Chaque envoi est **signé** par une clé créée sur le PC, que Windows refuse d'exporter. Un autre appareil du réseau ne peut ni se faire passer pour ce PC, ni renvoyer un ancien message.

**Ses limites**
- Quelqu'un qui a les droits d'administrateur sur un PC peut retirer l'agent, ou le faire mentir. La console signale un retrait, et un agent muet alors que le PC est utilisé ; elle ne peut pas démasquer un mensonge bien fait.
- Il ne donne pas la **liste** des mises à jour en attente : Windows la réserve aux administrateurs. La console se fie à la date du dernier correctif installé.
- Installé avant la 1.5, ou sans le code du certificat, il envoie ses rapports en clair : un appareil de votre réseau pourrait les lire au passage, mais pas les modifier. La console le signale ; relancez le `.exe` sur ce PC avec le code.
- Il ne se met pas à jour tout seul : la console prévient quand une version plus récente existe, et il suffit de relancer le `.exe` sur le PC. Aucun nouvel accord n'est demandé.

**Le retirer** : Applications installées › Sentinelle XDR › *Désinstaller* (tout), ou relancez le `.exe` et décochez la case (l'agent seul).

**Sans le `.exe`**, dans un PowerShell **administrateur**, depuis le dossier `xdr` du ZIP décompressé :

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Agent-Sentinelle.ps1 -Installer -Serveur http://ADRESSE-DU-PC/xdr/
```

Sur le serveur lui-même, l'adresse est `http://localhost/xdr/`. `-Desinstaller` le retire. Pour envoyer les rapports en HTTPS, faites d'abord reconnaître le certificat du serveur à ce PC, puis donnez à l'agent l'adresse `https://` que cette commande affiche :

```bash
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Confiance-Https.ps1 -Serveur http://ADRESSE-DU-PC/xdr/ -Code 1A2B-3C4D-5E6F-7081
```

---

## Suivre ce que font les enfants

> **Tutoriel illustré AdGuard Home** (installation, port 3000, identifiant, réglage dans Sentinelle, bascule de la maison) : [`docs/Tutoriel-AdGuard-Home.pdf`](docs/Tutoriel-AdGuard-Home.pdf).

![Onglet Enfants](docs/captures/enfants.jpg)

1. **Dites à Sentinelle quels appareils sont ceux des enfants** : onglet **Enfants** › « Qui utilise quel appareil ? », ou bouton « À qui ? » dans la fiche d'un appareil. Les appareils d'un même enfant sont regroupés.
2. **Installez AdGuard Home** sur le PC serveur (proposé par `INSTALLER.cmd`, ou à la main ci-dessous). Sans lui, Sentinelle mesure seulement les heures où chaque appareil est actif, pas les applications.
3. Onglet **Enfants** › « Faire passer la maison par AdGuard Home » : Sentinelle indique à la Freebox de distribuer ce PC comme serveur DNS. Deux choix :
   - **AdGuard seul** : tout passe par le filtre, mais si le PC est éteint, Internet semble en panne pour toute la maison ;
   - **avec la Freebox en secours** : Internet marche toujours, mais certains appareils passent parfois par le secours, sans filtre.
4. Pour chaque enfant, ouvrez **Protections** : filtre adulte, recherche sécurisée, applications bloquées.
5. Paramètres › **Enfants** : heures de nuit, alertes sur le téléphone, rapport du dimanche soir.

**Bon à savoir**
- Les **temps sont estimés** : chaque minute où l'appareil est actif sur le réseau compte, attribuée à l'application la plus sollicitée des 5 dernières minutes. C'est fiable pour repérer les tendances (« 3 h de TikTok mardi », « actif à 1 h du matin »), pas au chronomètre près.
- **En 4G/5G, hors du Wi-Fi, rien n'est visible.** Pour le téléphone d'un enfant, ajoutez **Google Family Link** (Android) ou **Temps d'écran** (iPhone). Ils mesurent le temps par application sur l'appareil lui-même et peuvent **verrouiller** les réglages de contournement (VPN, DNS privé, relais privé iCloud).
- Sentinelle voit les **noms de sites et d'applications**, jamais le contenu (messages, vidéos regardées, recherches).
- Vous prévenez vos enfants : c'est ce que recommande la CNIL, et c'est aussi le plus efficace. Montrer cet écran ensemble aide à fixer des règles.

### Installer AdGuard Home à la main

1. Téléchargez `AdGuardHome_windows_amd64.zip` (site officiel ou GitHub d'AdGuard), décompressez-le dans `C:\Program Files\AdGuardHome`.
2. Invite de commandes **administrateur** :

```bash
"C:\Program Files\AdGuardHome\AdGuardHome.exe" -s install
```

3. Ouvrez `http://127.0.0.1:3000`. Dans l'assistant, choisissez le **port 3000** pour l'interface d'administration (IIS occupe déjà le port 80), gardez le port 53 pour le DNS, et créez un identifiant.
4. Pare-feu Windows : autorisez le port 53 (UDP et TCP) en entrée, pour le **sous-réseau local** seulement.
5. Sentinelle › Paramètres › **Navigation (DNS)** : cochez « Utiliser AdGuard Home », adresse `http://127.0.0.1:3000`, identifiant, puis **Tester**.

AdGuard Home apporte aussi « ce qu'ils font en ce moment » sur le tableau de bord, l'onglet Activité de chaque appareil, la détection des domaines malveillants, du minage et des DGA, et le refus du DNS pour un appareil isolé. Il bloque en plus les publicités et les sites malveillants pour toute la maison.

## Performances : le débit maximum, sans brider personne

![Onglet Performances](docs/captures/performances.jpg)

La fibre est rarement le goulot : ce qui limite un appareil, c'est presque toujours **son** lien avec la box (Wi-Fi faible, mauvaise bande, vieux câble). Sentinelle le repère pour chaque appareil et dit quoi faire. Chaque correction accélère cet appareil **sans rien retirer aux autres**. Sentinelle ne pose aucune limite de débit (pas de QoS qui ralentirait un appareil au profit d'un autre).

- **Tester cet appareil** mesure la liaison entre l'appareil que vous tenez et le serveur (réception, envoi, latence). Faites-le depuis le canapé, puis près de la box : l'écart montre ce que le Wi-Fi vous coûte.
- **Tester la fibre** mesure Internet depuis le PC serveur (service de mesure Cloudflare, 4 flux en parallèle). Le chiffre est plafonné par la carte réseau du PC (souvent 1 Gb/s ou 2,5 Gb/s) : la Freebox Ultra peut aller au-delà.
- Les tests occupent la ligne une dizaine de secondes : évitez-les pendant une visioconférence.

## TV : la télécommande dans le téléphone

![Onglet TV](docs/captures/tv.jpg)

L'onglet **TV** pilote le **Player** de la Freebox depuis n'importe quel appareil de la maison : allumer, changer de chaîne (en touchant la chaîne ou en tapant son numéro), régler le volume, ouvrir Netflix, YouTube, le Replay, vos enregistrements… Les applications que vous utilisez sur le Player s'ajoutent toutes seules à la liste.

Pour **regarder** les chaînes sur un téléphone, une tablette ou un ordinateur, l'outil officiel est l'application **Free TV** (anciennement Oqee by Free), ou `tv.free.fr` sur ordinateur, avec votre compte Freebox. Sentinelle ne diffuse pas les chaînes elle-même : les flux sont protégés (droits des chaînes, anticopie).

Droits nécessaires dans Freebox OS : « Contrôle du Freebox Player » (télécommande) et « Accès au guide TV » (programmes en cours).

---

## Notifications sur le téléphone (facultatif)

Paramètres › **Notifications**. Le plus simple : l'application gratuite **ntfy** (Android/iOS). Abonnez-vous à un sujet au nom **long et imprévisible** (sur ntfy.sh, quiconque connaît le nom peut lire le sujet), puis indiquez `https://ntfy.sh/votre-sujet`. Telegram, Discord, Gotify et webhook JSON sont aussi pris en charge.

---

## Sécurité de Sentinelle elle-même

Sentinelle a les clés de votre réseau : elle est conçue comme une cible.

- **Réseau local uniquement** : toute adresse hors des plages privées est refusée. En IPv6, seul votre propre préfixe /64 est accepté. **N'ouvrez jamais de redirection de port vers Sentinelle** : depuis l'extérieur, passez par le VPN WireGuard de la Freebox.
- **Première mise en service seulement depuis le serveur** (`localhost`).
- Mot de passe haché (`password_hash`), règles de complexité, **blocage après 5 erreurs** (15 min), **double authentification TOTP** avec 8 codes de secours.
- Session courte (30 min d'inactivité, 12 h au maximum), cookie `HttpOnly` + `SameSite=Strict`. Changer le mot de passe déconnecte les autres sessions.
- **Jeton anti-CSRF** sur chaque action, contrôle de l'origine de la requête.
- **Politique de sécurité du contenu (CSP) stricte** : aucun script externe ni en ligne. Les noms d'appareils (qu'un appareil malveillant peut choisir, par exemple `<img onerror=…>`) et les articles RSS sont toujours insérés comme du texte.
- Mot de passe redemandé pour les actions sensibles (redémarrage de la box, dissociation, double authentification).
- **Agent des PC sans pouvoir** : lecture seule, compte limité, aucun ordre accepté ; rapports signés, contrôlés champ par champ, puis acceptés par vous (voir « Suivre l'état des PC Windows »).
- **Journal d'audit** de chaque action et connexion. La clé Wi-Fi n'est jamais envoyée au navigateur.
- **Données hors du site** (`C:\SentinelleDonnees`) et **pool IIS dédié** : seul le compte de Sentinelle peut lire la base et la clé d'accès à la Freebox, pas les autres applications du serveur (si elles ne peuvent pas modifier PHP : voir « Réserver le dossier de PHP aux administrateurs »). `app`, `config`, `tools`, `certs` et `docs` sont en plus masqués par le `web.config` (et le `.htaccess` sous Apache).
- Sauvegardez `C:\SentinelleDonnees` : il contient la clé d'accès à votre Freebox (`freebox.json`). Traitez-le comme un trousseau de clés.

## Mise à jour de Sentinelle

Sur le serveur, lancez le nouveau `Sentinelle-XDR-Setup-….exe` (ou l'`INSTALLER.cmd` du nouveau ZIP) : les fichiers sont remplacés ; les données (`C:\SentinelleDonnees`, ou le dossier que vous aviez choisi) et `config\config.php` sont conservés. Si vous aviez choisi un autre dossier pour le site, l'installation s'arrête et vous donne la commande à lancer avec le ZIP, au lieu d'installer une seconde Sentinelle à côté. Ensuite, relancez le `.exe` sur les PC équipés de l'agent. Un poste sans agent n'a rien à mettre à jour : il ouvre la console du serveur.

## Dépannage

Commencez par le message affiché et par le journal (menu Démarrer › Sentinelle XDR › *Journaux d'installation*, ou `journal-installation-sentinelle-….txt` à côté d'`INSTALLER.cmd`). « Relancez l'installation » veut dire : le .exe en mode Serveur, ou `INSTALLER.cmd`. Sur le serveur lui-même, IIS affiche une page d'erreur détaillée : ouvrez la page fautive là.

| Symptôme | Cause probable et solution |
|---|---|
| Le .exe ne s'ouvre pas, « Windows a protégé votre ordinateur » | Fichier non signé : *Informations complémentaires* › *Exécuter quand même*. Bloqué sans ce choix : contrôle intelligent des applications (voir « Installation »). |
| « PowerShell s'est arrêté sans résultat » pendant l'analyse | Une règle de sécurité du PC ou un antivirus bloque les scripts. Le ZIP et `INSTALLER.cmd` montrent le message exact. |
| Le raccourci d'un poste affiche « Ce site est inaccessible » | PC serveur éteint ou en veille, ou adresse changée (bail DHCP statique). Relancez le .exe sur le poste pour corriger l'adresse. |
| « L'agent n'a pas pu être installé » | Le message dit pourquoi : serveur éteint, serveur pas encore en 1.4.0, VPN actif ou Wi-Fi invité sur ce PC, scripts bridés par le contrôle intelligent des applications. Corrigez, puis relancez le .exe. |
| Un PC équipé de l'agent n'apparaît pas dans « Mes PC », ou reste muet | Sur ce PC : menu Démarrer › « État envoyé à Sentinelle ». Les derniers essais y sont écrits, avec la raison et la solution. |
| « Rien n'est parti : ce PC n'est pas sur le réseau de la maison », alors qu'il y est | La box, un répéteur ou le PC serveur a été remplacé : relancez le .exe sur ce PC, il apprend le nouveau réseau. |
| « Ce PC ne reconnaît pas le certificat de la console » | Le serveur l'a refait, ou ce PC ne l'a jamais accepté : relancez le .exe ici et saisissez le code du certificat. |
| « Ce code ne correspond pas au certificat reçu » | Relisez-le sur le serveur : Paramètres › Connexion chiffrée. S'il est bien recopié, n'insistez pas : un autre appareil se fait peut-être passer pour votre serveur. |
| « Votre connexion n'est pas privée » (`ERR_CERT_AUTHORITY_INVALID`) | Cet appareil ne reconnaît pas encore le certificat : voir « HTTPS de la console ». `ERR_CERT_COMMON_NAME_INVALID` : le serveur a changé d'adresse, relancez l'installateur dessus. |
| « HTTPS non mis en place, la console reste en HTTP » dans le journal | La raison suit ce message. Le reste est installé et marche : corrigez, puis relancez l'installation. |
| INSTALLER.cmd se ferme aussitôt, ou « l'exécution de scripts est désactivée » | ZIP non débloqué, ou stratégie imposée. Débloquez le ZIP puis ré-extrayez ; `Get-ExecutionPolicy -List` montre la stratégie imposée. |
| Erreur **500.19** sur `/xdr/` | Un `web.config` est refusé : règle en double (déjà déclarée au niveau du serveur) ou section verrouillée. Le `web.config` de Sentinelle précède chaque règle d'un `<remove>` ; le message d'IIS nomme la ligne et le fichier en cause. |
| Erreur **404.3**, ou le navigateur télécharge le `.php` | Le mappage `*.php` vers PHP manque : relancez l'installation, elle le remet. |
| Erreur **500.21** | Fonctionnalité CGI d'IIS absente : Fonctionnalités Windows › IIS › Services World Wide Web › Fonctionnalités de développement d'applications › CGI. |
| Erreur 500 « FastCGI process exited unexpectedly » | Visual C++ 2015-2022 x64 absent ou `php.ini` invalide : testez `C:\PHP\php-cgi.exe -v`, puis relancez l'installation. |
| Erreur **401.3** | Le pool ne peut pas lire le dossier du site : relancez l'installation. |
| Erreur **503** | Le pool « SentinelleXDR » est arrêté : Gestionnaire IIS › Pools d'applications › Démarrer (Observateur d'événements › Système, source WAS, pour la cause). |
| « Le dossier de données n'est pas accessible en écriture » | Le pool doit avoir « Modification » sur `C:\SentinelleDonnees`, et les visiteurs anonymes doivent tourner sous l'identité du pool : relancez l'installation. |
| Avertissement OPcache au démarrage de PHP 8.5 | Ligne `zend_extension=opcache` restée dans `php.ini` : mettez-la en commentaire (le script le propose). |
| « Réponse illisible du serveur » | PHP ne répond pas en JSON : ouvrez `http://localhost/xdr/api.php?action=health` sur le serveur. |
| « Aucune Freebox trouvée » | Le PC doit être sur le réseau de la box. Essayez l'adresse `http://192.168.1.254` dans Paramètres › Freebox. |
| « Droit manquant » | Gestion des accès › Applications › Sentinelle XDR : cochez les droits listés plus haut. |
| « Nouvelles associations désactivées » | Réactivez-les le temps d'associer Sentinelle, puis désactivez-les à nouveau. |
| Actualités indisponibles | PHP ne connaît pas les autorités de certification : `curl.cainfo` dans `php.ini` (posé par le tutoriel IIS + PHP). |
| Test « cet appareil » : « envoi incomplet » | `post_max_size` de `php.ini` sous 8 Mo : le script le règle. |
| Mot de passe perdu | Sur le serveur : `php C:\inetpub\wwwroot\xdr\tools\setup.php --password` |
| Téléphone (double authentification) perdu | Utilisez un code de secours, ou sur le serveur : `php …\tools\setup.php --reset-2fa` |
| La surveillance continue reste « inactive » | Planificateur de tâches › « Sentinelle XDR » › Historique : le dernier résultat doit valoir 0x0. Relancez l'installation. |
| Marche sur le serveur, pas depuis le téléphone | Profil réseau Public, pare-feu d'un antivirus, adresse du PC changée (bail DHCP statique), téléphone en 4G/5G ou sur le Wi-Fi invité. |

Paramètres › **Diagnostic** vérifie automatiquement PHP, les extensions, les droits, HTTPS et la tâche planifiée.

---

## Ce qui a été vérifié, et ce qui reste à valider sur votre box

**Testé** (PHP 8.3, Chromium) : les onglets Performances et TV (diagnostic, tests de débit réels, télécommande, chaînes, applications) ; le chargement de la configuration (données hors du site, fichier enregistré avec BOM) ; toutes les actions de l'API contre la Freebox simulée (mise en service, connexion, CSRF, double authentification et codes de secours, blocage des essais, coupure par profil partagé ou dédié, isolement et retour arrière, corrections en un clic, horaires, filtrage Wi-Fi, renommage, redémarrage, onglet Enfants : temps par application, protections, bascule du DNS de la box) ; l'interface sur ordinateur et téléphone, en thème sombre et clair, sans aucune erreur et sous CSP stricte ; la lecture des vrais flux RSS d'Univers Freebox et de Freenews.

**Construit d'après la documentation et des projets publiés, à confirmer sur votre Freebox Ultra** : l'API Freebox OS (authentification, réseau, Wi-Fi, ports, UPnP, IPv6, système, Player) suit la bibliothèque de référence `freebox-api` et les définitions de types publiées. Le contrôle d'accès par profil (`network_control`) n'est pas documenté officiellement : il suit deux intégrations Home Assistant qui fonctionnent sur Freebox Ultra (`PUT` avec l'objet complet). La **création** d'un profil dédié (`POST profile/`) n'a pas d'exemple public : si elle échoue, créez le profil dans Freebox OS, le message vous y invite. Après chaque modification, Sentinelle relit la box pour vérifier que le changement a bien été appliqué, et le signale sinon. Les protections par enfant utilisent l'API officielle d'AdGuard Home (clients et services bloqués), testée ici contre une simulation : à confirmer avec votre installation.

**L'installation, sur de vrais Windows neufs.** À chaque modification, GitHub construit le .exe et le ZIP, puis les essaie sur un **Windows 11** (ARM) et un **Windows Server 2025** (x64) sans PHP ([`installeur/essais/`](installeur/essais/)) :

- l'assistant, piloté à l'écran : poste de consultation, serveur, avertissement quand un serveur existe déjà, désinstallation ;
- l'installation complète d'IIS, de Visual C++ et de PHP 8.5, puis la création du mot de passe et toutes les pages en démonstration **sous PHP 8.5** ;
- la tâche planifiée, les droits NTFS, le pare-feu, les fichiers internes invisibles, AdGuard Home ;
- la **mise à jour d'une version 1.2.2** installée par le ZIP, données rangées dans un autre dossier, à côté d'autres applications du même site IIS : données retrouvées, autres applications intactes ;
- **l'agent** : accord donné ou refusé, console éteinte ou trop ancienne, PC sur un autre réseau, scripts bridés par Windows, pare-feu coupé puis remis, virus d'essai EICAR, exclusion ajoutée à l'antivirus, mise à jour sans nouvel accord, retrait annoncé à la console ;
- **le HTTPS** : certificat fabriqué, refait quand l'adresse change, renouvelé (date avancée de deux ans), retiré ; site déjà en HTTPS avec un autre certificat, ou autre site sur le port 443 : intacts ; mise en place qui échoue : tout revient comme avant ; code juste, faux ou absent sur un poste ; dix-neuf certificats piégés, tous refusés ; console ouverte dans Edge sans avertissement, par son adresse et par le nom du PC ;
- un `C:\PHP` créé à la main et un site ouvert en écriture à toutes les applications : l'avertissement, les commandes de ce guide, leur retour en arrière, et le refus fait ensuite à une autre application qui tente d'écrire.

Limites : ces Windows sont en **anglais**, et il n'y a pas de Windows 11 sur processeur Intel ou AMD chez GitHub. L'agent n'a été essayé ni sur Windows 10, ni à côté d'un antivirus d'un autre éditeur que Microsoft. La page d'aide du HTTPS a été affichée comme sur un iPhone et un Android, mais l'installation du certificat n'a été essayée sur aucun vrai téléphone. Les scripts ne s'appuient sur aucun texte traduit (comptes, droits et fonctionnalités sont désignés par leur identifiant), mais les réglages particuliers de votre IIS et de votre `php.ini` n'ont pas pu être reproduits.

Les sources sont dans [`docs/RECHERCHE.md`](docs/RECHERCHE.md).

## Arborescence

```
xdr/
├─ INSTALLER.cmd         installation et mise à jour du serveur (double-clic, version ZIP)
├─ LISEZ-MOI.txt         l'installation en 6 étapes
├─ index.html            interface (une seule page)
├─ api.php               API JSON (point d'entrée unique, sessions, CSRF, audit)
├─ web.config / .htaccess  masquage des dossiers internes, en-têtes de sécurité
├─ assets/               app.js (interface), app.css (thème), favicon.svg
├─ app/                  moteur PHP : Freebox.php (API Freebox), DemoBox.php (box simulée), Kids.php (enfants),
│                        Network.php (appareils, actions), Detect.php (détections, score), Perf.php (performances),
│                        Tv.php (Player, chaînes, applications), Pcs.php (état des PC), Collector.php (collecte), Schedules.php,
│                        Dns.php (AdGuard Home), News.php (actualités), Notify.php, Auth.php, Https.php (connexion chiffrée),
│                        Db.php (SQLite), Http.php
├─ certs/                freebox-ca.pem : autorités de certification Freebox ; sentinelle-racine.pem : certificat de la console, écrit
│                        par l'installeur
├─ config/               config.sample.php (réglages de sécurité figés) ; installeur.php écrit par l'installeur
├─ tools/                Installer-XDR.ps1, Installer-Prerequis.ps1 (IIS, Visual C++, PHP), Installer-Https.ps1 (certificat, port),
│                        Confiance-Https.ps1 (certificat, sur les autres PC), Agent-Sentinelle.ps1 (agent des PC), setup.php, collect.php
├─ installeur/           source du .exe (NSIS), construire.sh, essais automatiques sur Windows (absent du ZIP)
└─ docs/                 RECHERCHE.md, captures

C:\SentinelleDonnees\    base SQLite, sessions, clé d'accès Freebox (hors du site, réservé au pool)
C:\Program Files\Sentinelle XDR\agent\   l'agent, sur chaque PC suivi ; etat\ : son dernier envoi, lisible
```
