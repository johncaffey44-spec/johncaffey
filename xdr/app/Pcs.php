<?php
/*
 * Sentinelle XDR — PC Windows suivis par l'agent (tools/Agent-Sentinelle.ps1).
 *
 * L'agent lit l'état du PC (antivirus, pare-feu, correctifs, quelques réglages) et l'envoie ici, signé
 * par une clé propre à ce PC. Il n'obéit à aucun ordre : rien dans ce fichier ne permet d'agir sur un PC.
 *
 *  - Un PC inconnu reste « en attente » : son code s'affiche des deux côtés, vous comparez, vous acceptez.
 *  - L'authenticité vient de la signature, jamais de l'adresse IP ni du nom annoncé.
 *  - Un rapport vient peut-être d'un PC piraté : chaque champ est contrôlé et borné avant d'être gardé.
 */
declare(strict_types=1);

final class Pcs
{
    /** Version de l'agent livrée avec cette console (même valeur dans tools/Agent-Sentinelle.ps1). */
    public const AGENT_VERSION = '1.0.0';
    public const MAX_BODY = 65536;
    public const AREAS = ['av' => 'Antivirus', 'fw' => 'Pare-feu', 'wu' => 'Mises à jour', 'sys' => 'Réglages'];
    private const PREFIX = "sentinelle-agent-v1\n";
    private const MAX_PENDING = 10;
    private const MAX_PENDING_IP = 3;
    private const FORGET = 30 * 86400;   // plus d'alerte pour un PC pas vu depuis un mois
    private const GO = 1073741824;       // comme l'affichage de Windows
    private const DEMO_AWAY = '192.168.1.27'; // démonstration : portable absent de la maison
    private const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // sans I, O, 0 ni 1, qui se confondent
    private const RANK = ['critique' => 4, 'elevee' => 3, 'moyenne' => 2, 'faible' => 1];
    private const STATES = [4 => 'crit', 3 => 'serious', 2 => 'warn', 1 => 'low', 0 => 'ok'];

    /**
     * Fin des correctifs par version de Windows : [nom, Famille et Professionnel, Entreprise et Éducation].
     * Source : learn.microsoft.com/windows/release-health (relevé le 22 décembre 2026).
     */
    private const SUPPORT = [
        19045 => ['Windows 10 22H2', '2025-10-14', '2025-10-14'],
        22000 => ['Windows 11 21H2', '2023-10-10', '2024-10-08'],
        22621 => ['Windows 11 22H2', '2024-10-08', '2025-10-14'],
        22631 => ['Windows 11 23H2', '2025-11-11', '2026-11-10'],
        26100 => ['Windows 11 24H2', '2026-10-13', '2027-10-12'],
        26200 => ['Windows 11 25H2', '2027-10-12', '2028-10-10'],
        26300 => ['Windows 11 26H2', '2028-10-10', '2029-10-09'],
        28000 => ['Windows 11 26H1', '2028-03-14', '2029-03-13'],
    ];
    /** Éditions LTSC : [nom, Entreprise LTSC, IoT Entreprise LTSC]. */
    private const LTSC = [
        17763 => ['Windows 10 LTSC 2019', '2029-01-09', '2029-01-09'],
        19044 => ['Windows 10 LTSC 2021', '2027-01-12', '2032-01-13'],
        26100 => ['Windows 11 LTSC 2024', '2029-10-09', '2034-10-10'],
    ];
    private const ESU_START = '2025-11-11'; // Windows 10 : un correctif plus récent prouve l'inscription aux mises à jour étendues…
    private const ESU_END = '2027-10-12';   // …qui s'arrêtent à cette date pour les particuliers

    /* ------------------------------------------------------------------ réception */

    /** Route publique « agent » : vérifie la signature, range le rapport, répond par un simple code. */
    public static function receive(string $raw): never
    {
        if (strlen($raw) > self::MAX_BODY) json_out(413, ['ok' => false, 'error' => 'Rapport trop volumineux.']);
        if (!extension_loaded('openssl')) {
            json_out(503, ['ok' => false, 'error' => 'Extension PHP « openssl » absente : relancez l\'installateur de Sentinelle sur le serveur.']);
        }
        [$id, $d] = self::open($raw);
        [$code, $events] = self::store($id, $d);
        if ($code === 200) Notify::alerts(self::refresh($events));
        json_out($code, match ($code) {
            200 => ['ok' => true, 'data' => ['state' => 'ok']],
            202 => ['ok' => true, 'data' => ['state' => 'pending']],
            403 => ['ok' => false, 'error' => 'Ce PC a été refusé dans la console.', 'code' => 'refused'],
            409 => ['ok' => false, 'error' => 'Message déjà reçu.'],
            default => ['ok' => false, 'error' => 'Trop de PC attendent déjà un accord dans la console.'],
        });
    }

    /** Vérifie la signature d'un message ; renvoie [identifiant du PC, contenu]. */
    private static function open(string $raw): array
    {
        $m = json_decode($raw, true, 4);
        if (!is_array($m) || ($m['v'] ?? null) !== 1) throw new InvalidArgumentException('Message illisible.');
        $b64 = static fn(string $k): string => is_string($m[$k] ?? null) ? (string)base64_decode($m[$k], true) : '';
        [$n, $data, $sig] = [$b64('n'), $b64('data'), $b64('sig')];
        // clé RSA de 2048 à 4096 bits, exposant 65537 (le seul que Windows crée)
        if (strlen($n) < 256 || strlen($n) > 512 || ord($n[0]) < 128 || $data === '' || strlen($sig) !== strlen($n)) {
            throw new InvalidArgumentException('Message incomplet.');
        }
        $key = openssl_pkey_get_public(self::pem($n));
        if ($key === false || openssl_verify(self::PREFIX . $data, $sig, $key, OPENSSL_ALGO_SHA256) !== 1) {
            throw new RuntimeException('Signature incorrecte.', 403);
        }
        $d = json_decode($data, true, 8);
        if (!is_array($d)) throw new InvalidArgumentException('Rapport illisible.');
        return [hash('sha256', $n), $d];
    }

    /** Clé publique au format PEM à partir du module RSA (exposant 65537). */
    private static function pem(string $n): string
    {
        $len = static fn(int $l): string => $l < 128 ? chr($l) : ($l < 256 ? "\x81" . chr($l) : "\x82" . pack('n', $l));
        $seq = "\x02" . $len(strlen($n) + 1) . "\x00" . $n . "\x02\x03\x01\x00\x01";
        $seq = "\x30" . $len(strlen($seq)) . $seq;
        $spki = hex2bin('300d06092a864886f70d0101010500') . "\x03" . $len(strlen($seq) + 1) . "\x00" . $seq; // rsaEncryption
        return "-----BEGIN PUBLIC KEY-----\n" . chunk_split(base64_encode("\x30" . $len(strlen($spki)) . $spki), 64, "\n") . "-----END PUBLIC KEY-----\n";
    }

    /** Code court affiché sur le PC et dans la console : les 40 premiers bits de l'empreinte de la clé. */
    public static function code(string $id): string
    {
        $bits = '';
        foreach (str_split((string)hex2bin(substr($id, 0, 10))) as $c) $bits .= str_pad(decbin(ord($c)), 8, '0', STR_PAD_LEFT);
        $code = '';
        foreach (str_split($bits, 5) as $five) $code .= self::ALPHABET[bindec($five)];
        return substr($code, 0, 4) . '-' . substr($code, 4);
    }

    /** Range un message authentique. Renvoie [code HTTP, constats ponctuels à signaler]. */
    private static function store(string $id, array $d): array
    {
        $now = time();
        $ip = self::from();
        $seq = is_int($d['seq'] ?? null) ? $d['seq'] : 0;
        $ts = is_int($d['ts'] ?? null) ? $d['ts'] : 0;
        $bye = ($d['type'] ?? '') === 'bye';
        if ($seq <= 0 || $ts <= 0 || (!$bye && ($d['type'] ?? '') !== 'report')) throw new InvalidArgumentException('Rapport incomplet.');
        $r = $bye ? [] : self::normalize($d, $now) + ['plain' => Https::plain()];
        $clock = max(-2_000_000_000, min(2_000_000_000, $ts - $now));

        return Db::tx(static function () use ($id, $r, $now, $ip, $seq, $clock, $bye): array {
            $row = Db::one('SELECT * FROM agents WHERE id = ?', [$id]);
            if ($row === null) {
                if ($bye) return [200, []];
                if ((int)Db::val("SELECT COUNT(*) FROM agents WHERE status = 'pending' AND demo = 0") >= self::MAX_PENDING) return [429, []];
                if ((int)Db::val("SELECT COUNT(*) FROM agents WHERE status = 'pending' AND demo = 0 AND ip = ?", [$ip]) >= self::MAX_PENDING_IP) return [429, []];
                self::dropDemo(); // un vrai PC s'annonce : les PC simulés s'effacent
                Db::q('INSERT INTO agents(id, name, seq, ip, mac, first_ts, last_ts, clock, report) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)',
                    [$id, $r['name'], $seq, $ip, self::link($ip, $r), $now, $now, $clock, self::json($r)]);
                Db::event('pc', '', 'Nouveau PC en attente de votre accord : ' . $r['name'] . ' (code ' . self::code($id) . ')');
                return [202, []];
            }
            // Un message intercepté puis renvoyé porte un numéro déjà vu. Seule exception : l'horloge du PC avait
            // pris de l'avance, puis a été corrigée.
            if ($seq <= (int)$row['seq'] && !((int)$row['seq'] > $now + 86400 && abs($clock) <= 600)) return [409, []];
            $name = $row['label'] !== '' ? $row['label'] : $row['name'];
            if ($bye) return self::bye($id, $row, $name, $seq, $now);
            if ($row['status'] === 'refused') return [403, []];

            $mac = self::link($ip, $r);
            $since = self::map($row['since']);
            $events = [];
            if ($row['status'] !== 'pending') {
                $found = self::evaluate($r, $now, $since, $clock)['problems'];
                $since = array_filter($since, static fn($k) => isset($found[$k]) || $k[0] === '_', ARRAY_FILTER_USE_KEY);
                foreach ($found as $k => $_) $since[$k] ??= $now;
                [$events, $since] = self::news($id, $name, self::same($ip) ? '' : $mac, $r, $since);
                if ($row['status'] === 'gone') Db::event('pc', $mac, "L'agent du PC $name envoie de nouveau son état");
            }
            Db::q("UPDATE agents SET name = ?, status = CASE WHEN status = 'gone' THEN 'active' ELSE status END, seq = ?, ip = ?, mac = ?,
                   last_ts = ?, clock = ?, report = ?, since = ? WHERE id = ?",
                [$r['name'], $seq, $ip, $mac, $now, $clock, self::json($r), $since ? self::json($since) : '', $id]);
            return [$row['status'] === 'pending' ? 202 : 200, $events];
        });
    }

    /** Au revoir signé, envoyé quand l'agent est désinstallé. */
    private static function bye(string $id, array $row, string $name, int $seq, int $now): array
    {
        if ($row['status'] !== 'active') {
            if ($row['status'] !== 'gone') Db::q('DELETE FROM agents WHERE id = ?', [$id]);
            return [200, []];
        }
        Db::q("UPDATE agents SET status = 'gone', seq = ?, last_ts = ? WHERE id = ?", [$seq, $now, $id]);
        Db::event('pc', $row['mac'], "Agent désinstallé du PC $name");
        return [200, [self::finding('gone', $id, $name, 'elevee', "Agent désinstallé : $name",
            'L\'agent de Sentinelle vient d\'être retiré de ce PC : son antivirus, son pare-feu et ses mises à jour ne sont plus suivis.',
            'Si ce n\'est pas vous, cherchez qui l\'a fait : il faut un compte administrateur. Relancez l\'installateur sur ce PC pour le suivre à nouveau.',
            'T1562.001', $row['mac'], 'event')]];
    }

    private static function json(array $a): string
    {
        return (string)json_encode($a, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE);
    }

    private static function map(string $json): array
    {
        $a = $json !== '' ? json_decode($json, true) : [];
        return is_array($a) ? $a : [];
    }

    /** Adresse d'où vient le rapport ; 127.0.0.1 pour le serveur lui-même, même s'il s'appelle par son nom ou son adresse du réseau. */
    private static function from(): string
    {
        $ip = client_ip();
        $server = normalize_ip((string)($_SERVER['SERVER_ADDR'] ?? $_SERVER['LOCAL_ADDR'] ?? ''));
        return $ip !== '' && $ip === $server ? '127.0.0.1' : $ip;
    }

    /** Le rapport vient-il du serveur lui-même ? */
    private static function same(string $ip): bool
    {
        return $ip === '127.0.0.1' || $ip === '::1';
    }

    /**
     * Appareil de la Freebox correspondant à ce PC. Seule l'adresse d'où vient le rapport fait foi, et les cartes réseau
     * annoncées doivent la confirmer. Un PC piraté ne peut donc pas se faire passer pour un autre appareil, que le bouton
     * « Isoler » couperait à sa place. Adresse encore inconnue de la box : pas de lien, relink() réessaie chaque minute.
     */
    private static function link(string $ip, array $r): string
    {
        $macs = array_column($r['net'], 'mac');
        if (!self::same($ip)) {
            $here = $ip === '' ? [] : array_column(Db::all('SELECT mac FROM devices WHERE last_ip = ? ORDER BY online DESC, last_seen DESC', [$ip]), 'mac');
            return (string)(($macs ? array_values(array_intersect($here, $macs)) : $here)[0] ?? '');
        }
        if (!$macs) return '';
        $in = implode(',', array_fill(0, count($macs), '?'));
        return (string)Db::val("SELECT mac FROM devices WHERE mac IN ($in) ORDER BY online DESC, last_seen DESC LIMIT 1", $macs);
    }

    /* ------------------------------------------------------------------ contrôle des champs */

    /** Ne garde que les champs connus, au bon type et dans des bornes raisonnables ; null = non lu par l'agent. */
    private static function normalize(array $d, int $now): array
    {
        $bool = static fn($v): ?bool => is_bool($v) ? $v : null;
        $int = static fn($v, int $min, int $max): ?int => is_int($v) && $v >= $min && $v <= $max ? $v : null;
        $ts = static fn($v): ?int => is_int($v) && $v > 946_684_800 && $v < $now + 400 * 86400 ? $v : null;
        $txt = static fn($v, int $max): string => is_string($v) ? clean_text($v, $max) : '';
        $sub = static fn(string $k): ?array => is_array($d[$k] ?? null) ? $d[$k] : null;
        // PowerShell écrit parfois une liste d'un seul élément comme un objet simple
        $rows = static function (string $k, string $key, int $max) use ($sub): ?array {
            $v = $sub($k);
            if ($v === null) return null;
            if (isset($v[$key])) $v = [$v];
            return array_slice(array_values(array_filter($v, 'is_array')), 0, $max);
        };
        $products = static function (string $k) use ($rows, $txt, $int): ?array {
            $list = $rows($k, 'name', 8);
            return $list === null ? null : array_map(static function (array $a) use ($txt, $int): array {
                $s = $int($a['state'] ?? null, 0, 0xFFFFFFF) ?? 0; // état publié par le Centre de sécurité Windows
                $name = $txt($a['name'] ?? '', 60) ?: 'Produit sans nom';
                return ['name' => $name, 'on' => ($s & 0xF000) === 0x1000, 'old' => ($s & 0xF0) === 0x10,
                    'ms' => ($s & 0xF00) === 0x100 || preg_match('/^(Windows|Microsoft) Defender/i', $name) === 1];
            }, $list);
        };
        $profile = static fn($p): ?array => is_array($p) && is_bool($p['on'] ?? null) ? ['on' => $p['on'], 'open' => ($p['open'] ?? false) === true] : null;

        $net = [];
        foreach ($rows('net', 'mac', 12) ?? [] as $c) {
            $mac = mac_norm(is_string($c['mac'] ?? null) ? $c['mac'] : '');
            $ip = is_string($c['ip'] ?? null) && filter_var($c['ip'], FILTER_VALIDATE_IP, FILTER_FLAG_IPV4) ? $c['ip'] : '';
            if ($mac !== '') $net[] = ['mac' => $mac, 'ip' => $ip];
        }
        $threats = [];
        foreach ($rows('threats', 'name', 20) ?? [] as $t) {
            $seen = $ts($t['ts'] ?? null) ?? 0;
            $threats[] = ['id' => $int($t['id'] ?? null, 0, PHP_INT_MAX) ?? 0, 'name' => $txt($t['name'] ?? '', 90) ?: 'Menace sans nom',
                'sev' => $int($t['sev'] ?? null, 0, 5) ?? 0, 'ts' => $seen, 'changed' => max($seen, $ts($t['changed'] ?? null) ?? 0),
                'status' => $int($t['status'] ?? null, 0, 255) ?? 0, 'active' => $bool($t['active'] ?? null) ?? false];
        }
        [$os, $def, $excl, $fw, $wu, $sys] = [$sub('os') ?? [], $sub('def'), $sub('excl'), $sub('fw'), $sub('wu'), $sub('sys') ?? []];
        return [
            'agent' => is_string($d['agent'] ?? null) && preg_match('/^\d{1,3}(\.\d{1,3}){1,3}$/', $d['agent']) ? $d['agent'] : '',
            'name' => $txt($d['name'] ?? '', 40) ?: 'PC sans nom',
            'net' => $net,
            'up' => $int($d['up'] ?? null, 0, 4000 * 86400),
            'laptop' => $bool($d['laptop'] ?? null) ?? false,
            'os' => ['name' => preg_replace('/^Microsoft /', '', $txt($os['name'] ?? '', 60)) ?: 'Windows', 'version' => $txt($os['version'] ?? '', 10),
                'build' => $int($os['build'] ?? null, 0, 999_999) ?? 0, 'rev' => $int($os['rev'] ?? null, 0, 9_999_999) ?? 0,
                'edition' => $txt($os['edition'] ?? '', 40), 'server' => $bool($os['server'] ?? null) ?? false, 'installed' => $ts($os['installed'] ?? null)],
            'av' => $products('av'),
            'fwp' => $products('fwp'),
            'def' => $def === null ? null : ['mode' => $txt($def['mode'] ?? '', 30), 'service' => $bool($def['service'] ?? null), 'on' => $bool($def['on'] ?? null),
                'realtime' => $bool($def['realtime'] ?? null), 'tamper' => $bool($def['tamper'] ?? null),
                'sig' => $ts($def['sig'] ?? null), 'scan' => $ts($def['scan'] ?? null)],
            'threats' => $threats,
            'excl' => $excl === null ? null : ['count' => $int($excl['count'] ?? null, 0, 100_000) ?? 0, 'ts' => $ts($excl['ts'] ?? null) ?? 0],
            'fw' => $fw === null ? null : ['active' => $int($fw['active'] ?? null, 0, 7) ?? 0,
                'domain' => $profile($fw['domain'] ?? null), 'private' => $profile($fw['private'] ?? null), 'public' => $profile($fw['public'] ?? null)],
            'wu' => $wu === null ? null : ['patch' => $ts($wu['patch'] ?? null), 'search' => $ts($wu['search'] ?? null), 'reboot' => $bool($wu['reboot'] ?? null) ?? false,
                'paused' => $ts($wu['paused'] ?? null), 'off' => $bool($wu['off'] ?? null) ?? false, 'manual' => $bool($wu['manual'] ?? null) ?? false],
            'sys' => ['uac' => $bool($sys['uac'] ?? null), 'ask' => $bool($sys['ask'] ?? null), 'smb1' => $bool($sys['smb1'] ?? null),
                'rdp' => $bool($sys['rdp'] ?? null), 'nla' => $bool($sys['nla'] ?? null), 'secureboot' => $bool($sys['secureboot'] ?? null),
                'encrypted' => $bool($sys['encrypted'] ?? null), 'disk' => $int($sys['disk'] ?? null, 1, PHP_INT_MAX), 'free' => $int($sys['free'] ?? null, 0, PHP_INT_MAX)],
        ];
    }

    /* ------------------------------------------------------------------ analyse */

    /**
     * Analyse un rapport reçu à l'instant $at (horloge du serveur). $since : date où chaque problème est apparu ;
     * $clock : avance de l'horloge du PC en secondes. Un problème n'est « ready » (donc une alerte) qu'une fois passé
     * le délai laissé à Windows pour le régler tout seul ; « early » = Windows vient de démarrer, rien n'est encore sûr.
     */
    private static function evaluate(array $r, int $at, array $since, int $clock): array
    {
        $pcNow = $at + $clock; // l'heure qu'il était sur ce PC : ses dates se comparent entre elles
        $up = $r['up'] ?? PHP_INT_MAX;
        $problems = [];
        $advice = [];
        $add = static function (string $id, string $area, string $sev, string $title, string $detail, string $fix, string $mitre = '', int $after = 0)
            use (&$problems, &$since, $at, $up): void {
            $first = (int)($since[$id] ?? $at);
            $age = $at - $first;
            // Windows vient de démarrer : l'antivirus ou le pare-feu n'est peut-être pas encore lancé
            $early = $up < 600 && $age < 600;
            // délai laissé à Windows : compté PC allumé (deux heures au plus), ou une journée en tout
            $ready = !$early && $age >= $after && ($up >= min($after, 7200) || $age >= 86400);
            $problems[$id] = ['area' => $area, 'sev' => $sev, 'title' => $title, 'detail' => $detail, 'fix' => $fix, 'mitre' => $mitre,
                'since' => $first, 'ready' => $ready, 'early' => $early];
        };
        $ok = [];

        /* ---------------- antivirus ---------------- */
        $def = $r['def'];
        $others = array_values(array_filter($r['av'] ?? [], static fn($a) => !$a['ms']));
        $running = array_values(array_filter($others, static fn($a) => $a['on']));
        $native = array_values(array_filter($r['av'] ?? [], static fn($a) => $a['ms']))[0] ?? null;
        $avMenu = 'Sécurité Windows › Protection contre les virus et menaces';
        $none = static function () use ($add, $others, $avMenu): void {
            $names = implode(', ', array_column($others, 'name'));
            $add('av_none', 'av', 'critique', 'Aucun antivirus actif',
                ($names !== '' ? "$names est arrêté ou son abonnement a expiré, et Microsoft Defender n'a pas pris le relais. " : '')
                . 'Rien n\'analyse les fichiers de ce PC : un téléchargement piégé ne serait pas arrêté.',
                "$avMenu : réactivez Microsoft Defender" . ($names !== '' ? ", ou désinstallez $names pour qu'il prenne le relais." : '.'), 'T1562.001');
        };
        if ($running) {
            $a = $running[0];
            $ok['av'] = $a['name'] . ' actif';
            if ($a['old']) {
                $add('av_old', 'av', 'moyenne', 'Antivirus pas à jour', "{$a['name']} signale que ses définitions de virus sont périmées : les menaces récentes ne sont pas reconnues.",
                    "Ouvrez {$a['name']} et lancez sa mise à jour.", '', 7200);
            }
        } elseif ($def !== null && $r['av'] === null && preg_match('/passi|edr/i', $def['mode'])) {
            // Windows Server avec un autre antivirus : Defender s'efface, et Windows ne publie pas l'état de l'autre
        } elseif ($def !== null && ($def['service'] === false || $def['on'] === false)) {
            $none();
        } elseif ($def !== null && $def['realtime'] === false) {
            $add('rt_off', 'av', 'critique', 'Protection en temps réel désactivée',
                'Microsoft Defender n\'analyse plus les fichiers au moment où ils s\'ouvrent ou se téléchargent. Les notices de jeux piratés et de logiciels de triche demandent souvent de la couper, et beaucoup de virus le font eux-mêmes.',
                "$avMenu › Gérer les paramètres › activez « Protection en temps réel ». Windows la réactive souvent tout seul : si elle reste coupée ou se recoupe, lancez une « Analyse complète ».", 'T1562.001');
        } elseif ($def !== null && $def['on'] === true) {
            $ok['av'] = 'Microsoft Defender actif' . ($def['sig'] ? ', à jour du ' . self::day($def['sig']) : '');
            $days = $def['sig'] ? intdiv(max(0, $pcNow - $def['sig']), 86400) : null;
            if ($days === null || $days >= 7) {
                $add('av_old', 'av', 'moyenne', 'Antivirus pas à jour', ($days === null ? 'Les définitions de virus de Microsoft Defender n\'ont jamais été mises à jour'
                    : 'Les définitions de virus de Microsoft Defender datent du ' . self::day($def['sig']) . " ($days jours)") . ' : les menaces récentes ne sont pas reconnues.',
                    "$avMenu › Mises à jour de la protection › « Rechercher les mises à jour ».", '', 7200);
            }
            if ($def['tamper'] === false && !$r['os']['server']) {
                $add('tamper', 'av', 'faible', 'Protection contre les falsifications désactivée', 'Un programme peut couper Microsoft Defender sans que vous le voyiez.',
                    "$avMenu › Gérer les paramètres › activez « Protection contre les falsifications ».", 'T1562.001');
            }
            if ($def['scan'] && $pcNow - $def['scan'] > 45 * 86400) {
                $advice[] = 'Aucune analyse antivirus depuis le ' . self::day($def['scan']) . " : $avMenu › Analyse rapide.";
            }
        } elseif ($native !== null) {
            if ($native['on']) $ok['av'] = 'Microsoft Defender actif';
            else $none();
        } elseif ($r['av'] !== null && !$r['os']['server']) {
            $none();
        }
        $stuck = array_values(array_filter($r['threats'], static fn($t) => $t['active'] && $pcNow - $t['ts'] > 600));
        if ($stuck) {
            $add('threat_active', 'av', 'critique', 'Menace non neutralisée', 'Microsoft Defender a trouvé ' . implode(', ', array_slice(array_unique(array_column($stuck, 'name')), 0, 3))
                . ' mais ne l\'a pas éliminée.', "$avMenu › Historique de protection : appliquez l'action proposée. Puis Options d'analyse › « Antivirus Microsoft Defender (analyse hors ligne) ». En attendant, isolez ce PC.", 'TA0002');
        }

        /* ---------------- pare-feu ---------------- */
        $fwMenu = 'Sécurité Windows › Pare-feu et protection du réseau';
        $third = array_values(array_filter($r['fwp'] ?? [], static fn($a) => $a['on'] && !$a['ms']))[0] ?? null;
        if ($third !== null) {
            $ok['fw'] = $third['name'] . ' actif';
        } elseif ($r['fw'] !== null && ($r['fw']['private'] || $r['fw']['public'])) {
            $ok['fw'] = 'Activé';
            $names = ['domain' => [1, 'avec domaine'], 'private' => [2, 'privé'], 'public' => [4, 'public']];
            $off = [];
            foreach ($names as $k => [$bit, $label]) {
                $prof = $r['fw'][$k];
                if ($prof === null) continue;
                $now = ($r['fw']['active'] & $bit) !== 0;
                if (!$prof['on']) $off[$now ? 'now' : $k] = $label;
                elseif ($prof['open'] && $now) {
                    $add('fw_open', 'fw', 'elevee', 'Pare-feu ouvert à toutes les connexions entrantes',
                        "Sur le réseau $label, le pare-feu est activé mais laisse entrer tout ce qui n'est pas interdit : tout appareil du réseau peut atteindre les services de ce PC.",
                        'Démarrer › tapez « wf.msc » › Propriétés › onglet « Profil ' . ($k === 'domain' ? 'de domaine' : $label) . ' » › Connexions entrantes : « Bloquer (par défaut) ».', 'T1562.004');
                }
            }
            if (isset($off['now'])) {
                $add('fw_off', 'fw', 'elevee', 'Pare-feu Windows désactivé',
                    "Le pare-feu est coupé sur le réseau utilisé en ce moment (réseau {$off['now']}) : tout appareil du même réseau peut atteindre les partages, le bureau à distance et les autres services de ce PC.",
                    "$fwMenu › réseau {$off['now']} › activez « Pare-feu Microsoft Defender ».", 'T1562.004');
            } elseif (isset($off['public'])) {
                $add('fw_public', 'fw', $r['laptop'] ? 'elevee' : 'moyenne', 'Pare-feu désactivé sur les réseaux publics',
                    'À la maison il reste actif, mais ce PC serait sans protection sur le Wi-Fi d\'un hôtel, d\'un café ou d\'une gare.',
                    "$fwMenu › Réseau public › activez « Pare-feu Microsoft Defender ».", 'T1562.004');
            } elseif (isset($off['private']) || isset($off['domain'])) {
                $add('fw_other', 'fw', 'faible', 'Pare-feu désactivé sur un réseau inutilisé', 'Le pare-feu est coupé pour le réseau ' . implode(' et le réseau ', $off) . ', que ce PC n\'utilise pas en ce moment.',
                    "$fwMenu › réseau marqué « désactivé » › activez « Pare-feu Microsoft Defender ».", 'T1562.004');
            }
        }

        /* ---------------- mises à jour ---------------- */
        $wuMenu = 'Paramètres › Windows Update';
        $end = self::support($r['os']);
        $wu = $r['wu'];
        $late = $wu !== null && $wu['patch'] !== null ? self::missed($wu['patch'], $pcNow) : 0;
        if ($wu !== null) {
            if ($wu['patch'] !== null) $ok['wu'] = 'Dernier correctif le ' . self::day($wu['patch']);
            elseif (!$wu['off']) $ok['wu'] = 'Mises à jour automatiques';
        }
        $esu = $r['os']['build'] === 19045 && $wu !== null && ($wu['patch'] ?? 0) >= strtotime(self::ESU_START) && $at < strtotime(self::ESU_END);
        if ($esu) {
            $advice[] = 'Windows 10 reçoit encore des correctifs grâce au programme de mises à jour étendues, jusqu\'au ' . self::day(strtotime(self::ESU_END)) . '. Prévoyez le passage à Windows 11.';
        } elseif ($end !== null && $at >= $end[1] + 86400) { // le dernier correctif sort ce jour-là
            $add('os_end', 'wu', 'elevee', 'Cette version de Windows n\'est plus corrigée',
                $end[0] . ($end[1] > 0 ? ' ne reçoit plus de correctifs de sécurité depuis le ' . self::day($end[1]) : ' ne reçoit plus de correctifs de sécurité') . ' : les failles découvertes depuis restent ouvertes.',
                $r['os']['build'] < 22000 ? "$wuMenu : passez à Windows 11 si le PC est compatible, sinon " . ($at >= strtotime(self::ESU_END) ? 'ne l\'utilisez plus sur Internet.'
                    : ($r['os']['build'] === 19045 ? 'inscrivez-le aux mises à jour de sécurité étendues' : 'installez Windows 10 22H2, la seule version de Windows 10 encore corrigée (mises à jour étendues)')
                    . ', jusqu\'au ' . self::day(strtotime(self::ESU_END)) . '.')
                    : "$wuMenu › Rechercher des mises à jour, puis installez la nouvelle version de Windows proposée.", 'T1190');
        } elseif ($end !== null && $end[1] - $at < 60 * 86400) {
            $add('os_soon', 'wu', 'faible', 'Fin des correctifs dans ' . max(1, intdiv($end[1] - $at, 86400)) . ' jours', $end[0] . ' ne recevra plus de correctifs de sécurité après le ' . self::day($end[1]) . '.',
                "$wuMenu › Rechercher des mises à jour, puis installez la nouvelle version de Windows proposée.");
        }
        if ($wu !== null) {
            if ($wu['off']) {
                $add('wu_off', 'wu', 'elevee', 'Mises à jour de Windows désactivées', 'Le service Windows Update est désactivé : ce PC ne reçoit plus aucun correctif de sécurité. Certains logiciels « d\'optimisation » font ce réglage.',
                    'Démarrer › tapez « services.msc » › Windows Update › Type de démarrage : Manuel › OK. Puis ' . $wuMenu . ' › Rechercher des mises à jour.', 'T1562.001');
            } elseif ($wu['manual']) {
                $add('wu_manual', 'wu', 'moyenne', 'Windows n\'installe plus les mises à jour tout seul', 'Une stratégie a coupé les mises à jour automatiques : les correctifs attendent que quelqu\'un les lance.',
                    str_starts_with($r['os']['edition'], 'Core') ? 'Défaites ce réglage dans le logiciel d\'optimisation qui l\'a fait. En attendant : ' . $wuMenu . ' › Rechercher des mises à jour, une fois par mois.'
                        : 'Démarrer › tapez « gpedit.msc » › Configuration ordinateur › Modèles d\'administration › Composants Windows › Windows Update : remettez « Non configuré ».');
            } elseif ($wu['paused'] !== null && $wu['paused'] > $pcNow) {
                $add('wu_paused', 'wu', 'faible', 'Mises à jour suspendues', 'Windows Update est en pause jusqu\'au ' . self::day($wu['paused']) . '.', "$wuMenu › « Reprendre les mises à jour ».");
            }
            if ($late > 0 && !isset($problems['os_end']) && !$wu['off']) {
                $add('wu_late', 'wu', $late > 1 ? 'elevee' : 'moyenne', 'Correctifs de sécurité en retard',
                    'Dernier correctif installé le ' . self::day($wu['patch']) . '. Microsoft en publie un chaque mois, le deuxième mardi : ' . ($late > 1 ? "$late manquent" : 'le dernier manque') . ' sur ce PC.',
                    "$wuMenu › Rechercher des mises à jour, puis redémarrez.", 'T1190', 2 * 86400);
            }
            if ($wu['reboot']) {
                $since['reboot'] = max((int)($since['reboot'] ?? $at), $at - $up); // un redémarrage remet le compteur à zéro
                $days = intdiv($at - $since['reboot'], 86400);
                $add('reboot', 'wu', $days >= 10 ? 'moyenne' : 'faible', 'Redémarrage en attente', 'Des mises à jour sont installées mais attendent un redémarrage'
                    . ($days > 0 ? " depuis $days jour" . ($days > 1 ? 's' : '') : '') . ' : leurs correctifs ne protègent pas encore ce PC.',
                    'Démarrer › Marche/Arrêt › « Mettre à jour et redémarrer ». « Arrêter » ne suffit pas toujours, à cause du démarrage rapide de Windows.', '', 3 * 86400);
            }
        }

        /* ---------------- réglages ---------------- */
        $s = $r['sys'];
        $ok['sys'] = $s['uac'] === null && $s['rdp'] === null ? null : 'Rien à signaler';
        if ($s['uac'] === false) {
            $add('uac', 'sys', 'elevee', 'Contrôle de compte d\'utilisateur désactivé', 'N\'importe quel programme lancé par un administrateur prend le contrôle de Windows sans rien demander.',
                'Démarrer › tapez « UAC » › « Modifier les paramètres de contrôle de compte d\'utilisateur » › remontez le curseur, puis redémarrez.', 'T1548.002');
        } elseif ($s['ask'] === false) {
            $add('uac_ask', 'sys', 'moyenne', 'Windows ne demande plus confirmation', 'Un programme obtient les droits d\'administrateur sans que la fenêtre « Voulez-vous autoriser cette application… » s\'affiche.',
                'Démarrer › tapez « UAC » › « Modifier les paramètres de contrôle de compte d\'utilisateur » › remettez le curseur sur la position par défaut.', 'T1548.002');
        }
        if ($s['rdp'] && $s['nla'] === false) {
            $add('rdp_nla', 'sys', 'moyenne', 'Bureau à distance peu protégé', 'Le bureau à distance accepte une connexion avant d\'avoir vérifié le mot de passe : plusieurs attaques connues s\'en servent.',
                'Paramètres › Système › Bureau à distance › cochez « Exiger que les appareils utilisent l\'authentification au niveau du réseau ».', 'T1021.001');
        } elseif ($s['rdp']) {
            $advice[] = 'Le bureau à distance est activé : gardez-le seulement s\'il vous sert (Paramètres › Système › Bureau à distance).';
        }
        if ($s['smb1']) {
            $add('smb1', 'sys', 'moyenne', 'Ancien partage de fichiers SMBv1 activé', 'Ce protocole dépassé a servi à propager le rançongiciel WannaCry d\'un PC à l\'autre.',
                'Démarrer › tapez « fonctionnalités Windows » › décochez « Support de partage de fichiers SMB 1.0/CIFS », puis redémarrez.', 'T1210');
        }
        if ($s['disk'] !== null && $s['free'] !== null && $s['free'] < 10 * self::GO) {
            $add('disk', 'sys', 'faible', 'Disque presque plein', 'Il reste ' . number_format($s['free'] / self::GO, 1, ',', ' ') . ' Go sur le disque de Windows : les prochaines mises à jour risquent d\'échouer.',
                'Paramètres › Système › Stockage › Recommandations de nettoyage.', '', 86400);
        }
        if (abs($clock) > 300) {
            $add('clock', 'sys', 'faible', 'Horloge décalée de ' . self::span(abs($clock)), 'Une mauvaise heure fait échouer des connexions sécurisées et fausse les dates des journaux.',
                'Paramètres › Heure et langue › Date et heure › « Synchroniser maintenant ».', '', 3600);
        }
        if ($r['laptop'] && $s['encrypted'] === false) {
            $advice[] = 'Le disque n\'est pas chiffré : si ce portable est volé, ses fichiers se lisent sans mot de passe (Paramètres › Confidentialité et sécurité › Chiffrement de l\'appareil).';
        }
        if ($s['secureboot'] === false && $r['os']['build'] >= 22000 && !$r['os']['server']) {
            $advice[] = 'Le démarrage sécurisé (Secure Boot) est désactivé dans les réglages de la carte mère (UEFI).';
        }
        if (!empty($r['plain']) && Https::required()) {
            $advice[] = 'L\'agent envoie encore l\'état de ce PC sans chiffrement : relancez l\'installateur de Sentinelle sur ce PC et saisissez le code du certificat (Paramètres › Connexion chiffrée).';
        }
        if ($r['agent'] !== '' && version_compare($r['agent'], self::AGENT_VERSION, '<')) {
            $advice[] = "Agent à mettre à jour ({$r['agent']}, version actuelle : " . self::AGENT_VERSION . ') : relancez l\'installateur de Sentinelle sur ce PC.';
        }

        uasort($problems, static fn($a, $b) => [$b['ready'], self::RANK[$b['sev']]] <=> [$a['ready'], self::RANK[$a['sev']]]);
        $areas = [];
        foreach (self::AREAS as $k => $label) {
            $mine = array_values(array_filter($problems, static fn($p) => $p['area'] === $k));
            $p = $mine[0] ?? null;
            // un problème qui n'est pas encore une alerte reste discret
            $areas[] = ['id' => $k, 'label' => $label, 'state' => $p ? ($p['early'] ? 'unknown' : self::STATES[$p['ready'] ? self::RANK[$p['sev']] : 1]) : (isset($ok[$k]) ? 'ok' : 'unknown'),
                'text' => $p ? ($p['early'] ? 'Windows vient de démarrer' : $p['title']) : ($ok[$k] ?? 'Non lu sur ce PC')];
        }
        return ['problems' => $problems, 'areas' => $areas, 'advice' => $advice];
    }

    /** Fin des correctifs de cette version : [nom, date] ; date 0 = version ancienne, null = version inconnue de cette console. */
    private static function support(array $os): ?array
    {
        if ($os['server'] || $os['build'] === 0) return null;
        $iot = str_starts_with($os['edition'], 'IoTEnterprise');
        if (preg_match('/^(IoT)?EnterpriseS/', $os['edition'])) {
            $l = self::LTSC[$os['build']] ?? null;
            return $l ? [$l[0], strtotime($l[$iot ? 2 : 1])] : null;
        }
        $v = self::SUPPORT[$os['build']] ?? null;
        if ($v) return [$v[0], strtotime($v[preg_match('/^(IoT)?(Enterprise|Education)|^ServerRdsh/', $os['edition']) ? 2 : 1])];
        return $os['build'] < 26100 ? [trim($os['name'] . ' ' . $os['version']), 0] : null;
    }

    /** Publications mensuelles de correctifs (2e mardi du mois) manquées, en laissant dix jours pour installer chacune. */
    private static function missed(int $patch, int $at): int
    {
        $n = 0;
        for ($i = 0; $i < 24; $i++) {
            $month = gmmktime(12, 0, 0, (int)gmdate('n', $at) - $i, 1, (int)gmdate('Y', $at));
            $out = (int)strtotime('second tuesday of ' . gmdate('F Y', $month) . ' 17:00 UTC');
            if ($out + 10 * 86400 > $at) continue;
            if ($patch >= $out) break;
            $n++;
        }
        return $n;
    }

    private static function day(int $ts): string
    {
        $m = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'][(int)date('n', $ts) - 1];
        return ((int)date('j', $ts) === 1 ? '1er' : date('j', $ts)) . " $m " . date('Y', $ts);
    }

    private static function span(int $s): string
    {
        return $s >= 2 * 86400 ? intdiv($s, 86400) . ' jours' : ($s >= 7200 ? intdiv($s, 3600) . ' heures' : max(1, intdiv($s, 60)) . ' minutes');
    }

    /** Faits survenus depuis le rapport précédent (menace détectée, exclusion ajoutée) : signalés une seule fois. */
    private static function news(string $id, string $name, string $mac, array $r, array $since): array
    {
        $out = [];
        $mark = (int)($since['_threat'] ?? 0);
        $fresh = array_filter($r['threats'], static fn($t) => $t['changed'] > $mark);
        usort($fresh, static fn($a, $b) => $b['changed'] <=> $a['changed']);
        foreach ($fresh as $i => $t) {
            $since['_threat'] = max((int)($since['_threat'] ?? 0), $t['changed']);
            if ($i >= 5) continue; // les plus récentes suffisent : le reste se lit dans la fiche du PC
            $allowed = $t['status'] === 5;
            $sev = $allowed || $t['sev'] >= 4 ? 'elevee' : 'moyenne';
            $out[] = self::finding('threat', $id, $name, $sev, ($allowed ? 'Menace autorisée' : 'Menace détectée') . " sur $name : {$t['name']}",
                'Microsoft Defender l\'a repérée le ' . date('d/m à H:i', $t['ts'] ?: $t['changed']) . '. Résultat : ' . self::outcome($t) . '.',
                $allowed ? 'Quelqu\'un a choisi de la laisser passer : Sécurité Windows › Protection contre les virus et menaces › Menaces autorisées › « Ne pas autoriser ».'
                    : 'Demandez ce qui a été téléchargé ou branché à ce moment-là, puis lancez une analyse complète. Si d\'autres menaces suivent, isolez ce PC.',
                'T1204', $mac, 'event', $t['id'] . '|' . date('Ymd', $t['ts'] ?: $t['changed']));
            Db::event('pc', $mac, "Menace sur $name : {$t['name']} (" . self::outcome($t) . ')');
        }
        $x = $r['excl'];
        if ($x !== null && $x['count'] > 0 && $x['ts'] > (int)($since['_excl'] ?? 0)) {
            $since['_excl'] = $x['ts'];
            $out[] = self::finding('excl', $id, $name, 'moyenne', "Exclusion ajoutée à l'antivirus : $name",
                'Depuis le ' . date('d/m à H:i', $x['ts']) . ', Microsoft Defender n\'analyse plus un dossier, un type de fichier ou un programme de ce PC. Des logiciels piégés s\'ajoutent ainsi à la liste pour rester invisibles.',
                'Sécurité Windows › Protection contre les virus et menaces › Gérer les paramètres › Exclusions : retirez celles que vous n\'avez pas ajoutées.', 'T1562.001', $mac, 'event', date('Ymd', $x['ts']));
        }
        return [$out, $since];
    }

    private static function outcome(array $t): string
    {
        if ($t['active'] && in_array($t['status'], [0, 1], true)) return 'traitement en cours';
        return match ($t['status']) {
            2 => 'nettoyée', 3 => 'mise en quarantaine', 4 => 'supprimée', 5 => 'autorisée par l\'utilisateur', 6 => 'bloquée',
            102, 103, 104, 105, 106, 107 => 'échec du nettoyage', default => $t['active'] ? 'encore active' : 'neutralisée',
        };
    }

    private static function finding(string $rule, string $id, string $name, string $sev, string $title, string $detail, string $fix, string $mitre, string $mac,
                                    string $kind = 'state', string $subject = ''): array
    {
        $actions = [['type' => 'nav', 'href' => '#/pcs/' . substr($id, 0, 16), 'label' => 'Voir ce PC']];
        if ($mac !== '' && in_array($rule, ['threat', 'threat_active', 'rt_off', 'av_none'], true)) {
            $actions[] = ['type' => 'device', 'act' => 'isolate', 'mac' => $mac, 'name' => $name, 'label' => 'Isoler'];
        }
        return ['fp' => "pc_$rule|" . substr($id, 0, 16) . ($subject !== '' ? "|$subject" : ''), 'rule' => "pc_$rule", 'kind' => $kind, 'severity' => $sev, 'mac' => $mac,
            'title' => str_limit($title, 160), 'detail' => str_limit($detail, 900), 'mitre' => $mitre, 'fix' => str_limit($fix, 500),
            'action' => (string)json_encode($actions, JSON_UNESCAPED_UNICODE)];
    }

    /* ------------------------------------------------------------------ alertes */

    /** Recalcule les alertes de tous les PC suivis ; $events : constats ponctuels à ajouter. Renvoie les nouvelles. */
    public static function refresh(array $events = []): array
    {
        $now = time();
        $found = $events;
        foreach (Db::all("SELECT * FROM agents WHERE status = 'active' AND last_ts > ?", [$now - self::FORGET]) as $row) {
            $r = self::map($row['report']);
            if (!$r) continue;
            $name = $row['label'] !== '' ? $row['label'] : $row['name'];
            $mac = self::same($row['ip']) ? '' : $row['mac']; // ne jamais proposer d'isoler le serveur qui héberge Sentinelle
            foreach (self::evaluate($r, (int)$row['last_ts'], self::map($row['since']), (int)$row['clock'])['problems'] as $k => $p) {
                if ($p['ready']) $found[] = self::finding($k, $row['id'], $name, $p['sev'], $p['title'] . ' : ' . $name, $p['detail'], $p['fix'], $p['mitre'], $mac);
            }
            if (self::silent($row, $now)) {
                $found[] = self::finding('silent', $row['id'], $name, 'moyenne', "L'agent ne répond plus : $name", 'Ce PC est utilisé, mais n\'a plus envoyé son état depuis '
                    . self::span($now - (int)$row['last_ts']) . '. L\'agent a pu être arrêté, ou un VPN actif sur ce PC l\'empêche de joindre Sentinelle.',
                    'Sur ce PC, ouvrez « État envoyé à Sentinelle » dans le menu Démarrer : le dernier résultat y est écrit. Au besoin, relancez l\'installateur.', 'T1562.001', $mac);
            }
        }
        return Detect::persist($found, true, true);
    }

    /** Toutes les minutes (tâche planifiée), même si la Freebox est injoignable. */
    public static function tick(): void
    {
        self::demo();
        Db::q("DELETE FROM agents WHERE status = 'pending' AND demo = 0 AND last_ts < ?", [time() - 7 * 86400]);
        Notify::alerts(self::refresh());
    }

    /** Après l'inventaire : retrouve l'appareil d'un PC dont le rapport était arrivé avant que la Freebox ne le connaisse. */
    public static function relink(): void
    {
        foreach (Db::all("SELECT id, ip, report FROM agents WHERE mac = '' AND status IN ('active', 'pending')") as $row) {
            $r = self::map($row['report']);
            $mac = $r ? self::link($row['ip'], $r) : '';
            if ($mac !== '') Db::q('UPDATE agents SET mac = ? WHERE id = ?', [$mac, $row['id']]);
        }
    }

    /** L'agent s'est-il tu alors que le PC est utilisé ? Un PC en veille ou éteint ne compte pas. */
    private static function silent(array $row, int $now): bool
    {
        $last = (int)$row['last_ts'];
        if ((int)$row['demo'] || $last > $now - 3600) return false;
        // minutes d'activité relevées depuis (le serveur lui-même : minutes où cette analyse a tourné)
        $from = max($last + 1800, $now - 6 * 3600);
        $busy = self::same($row['ip']) ? Db::val('SELECT COUNT(*) FROM traffic WHERE ts > ?', [$from])
            : ($row['mac'] === '' ? 0 : Db::val('SELECT COUNT(*) FROM dev_traffic WHERE mac = ? AND ts > ?', [$row['mac'], $from]));
        return (int)$busy >= 45;
    }

    /* ------------------------------------------------------------------ console */

    /** Page « Mes PC ». */
    public static function page(): array
    {
        self::demo();
        $out = ['pcs' => [], 'pending' => [], 'refused' => [], 'agent' => self::AGENT_VERSION, 'ts' => time()];
        foreach (Db::all("SELECT a.*, d.online, d.name AS device FROM agents a LEFT JOIN devices d ON d.mac = a.mac ORDER BY a.first_ts") as $row) {
            $key = ['pending' => 'pending', 'refused' => 'refused'][$row['status']] ?? 'pcs';
            $out[$key][] = self::view($row);
        }
        $rank = ['crit' => 0, 'serious' => 1, 'warn' => 2, 'low' => 3, 'unknown' => 4, 'ok' => 5];
        usort($out['pcs'], static fn($a, $b) => [$rank[$a['state']] ?? 6, mb_strtolower($a['name'])] <=> [$rank[$b['state']] ?? 6, mb_strtolower($b['name'])]);
        return $out;
    }

    private static function view(array $row): array
    {
        $r = self::map($row['report']);
        $name = $row['label'] !== '' ? $row['label'] : $row['name'];
        $v = ['id' => $row['id'], 'code' => self::code($row['id']), 'name' => $name, 'host' => $row['name'], 'label' => $row['label'], 'status' => $row['status'],
            'ip' => $row['ip'], 'server' => self::same($row['ip']), 'mac' => $row['mac'], 'device' => (string)($row['device'] ?? ''), 'online' => (bool)($row['online'] ?? 0),
            'first' => (int)$row['first_ts'], 'last' => (int)$row['last_ts'], 'accepted' => (int)$row['accepted_ts'], 'demo' => (bool)$row['demo'],
            'state' => 'unknown', 'os' => '', 'type' => 'workstation', 'areas' => [], 'problems' => [], 'advice' => [], 'facts' => [], 'threats' => []];
        if (!$r) return $v;
        $os = $r['os'];
        $v['os'] = trim($os['name'] . ' ' . $os['version']);
        $v['type'] = $os['server'] || $v['server'] ? 'server' : ($r['laptop'] ? 'laptop' : 'workstation');
        $eval = self::evaluate($r, (int)$row['last_ts'], self::map($row['since']), (int)$row['clock']);
        $v['areas'] = $eval['areas'];
        $v['advice'] = $eval['advice'];
        foreach ($eval['problems'] as $k => $p) if (!$p['early']) $v['problems'][] = ['id' => $k] + $p;
        $states = array_column($eval['areas'], 'state');
        $v['state'] = $row['status'] === 'gone' ? 'gone' : (array_values(array_intersect(self::STATES, array_diff($states, ['ok'])))[0]
            ?? (in_array('unknown', array_slice($states, 0, 3), true) ? 'unknown' : 'ok'));
        $v['threats'] = array_map(static fn($t) => ['name' => $t['name'], 'ts' => $t['ts'] ?: $t['changed'], 'sev' => $t['sev'], 'result' => self::outcome($t), 'active' => $t['active']], $r['threats']);
        $yes = static fn(?bool $b, string $y = 'Oui', string $n = 'Non'): string => $b === null ? 'Non lu' : ($b ? $y : $n);
        $date = static fn(?int $t): string => $t ? self::day($t) : 'Inconnu';
        $end = self::support($os);
        $v['facts'] = array_values(array_filter([
            ['Version', $v['os'] . ($os['build'] ? " (build {$os['build']}.{$os['rev']})" : '')],
            $end && $end[1] > 0 ? ['Correctifs jusqu\'au', self::day($end[1])] : null,
            ['Dernier correctif', $date($r['wu']['patch'] ?? null)],
            ['Dernière recherche de mises à jour', $date($r['wu']['search'] ?? null)],
            $r['def'] && $r['def']['sig'] ? ['Définitions de Microsoft Defender', self::day($r['def']['sig'])] : null,
            $r['def'] && $r['def']['scan'] ? ['Dernière analyse antivirus', self::day($r['def']['scan'])] : null,
            ['Protection contre les falsifications', $yes($r['def']['tamper'] ?? null, 'Activée', 'Désactivée')],
            ['Démarrage sécurisé (Secure Boot)', $yes($r['sys']['secureboot'], 'Activé', 'Désactivé')],
            ['Disque chiffré', $yes($r['sys']['encrypted'])],
            ['Bureau à distance', $yes($r['sys']['rdp'], 'Activé', 'Désactivé')],
            $r['sys']['disk'] !== null && $r['sys']['free'] !== null ? ['Espace libre', number_format($r['sys']['free'] / self::GO, 0, ',', ' ') . ' Go sur ' . number_format($r['sys']['disk'] / self::GO, 0, ',', ' ') . ' Go'] : null,
            $r['up'] !== null ? ['Allumé depuis', self::span($r['up'])] : null,
            $os['installed'] ? ['Windows installé le', self::day($os['installed'])] : null,
            ['Agent', $r['agent'] !== '' ? 'version ' . $r['agent'] : 'version inconnue'],
        ]));
        if ($row['status'] === 'pending') {
            $twin = self::twin($row, $r);
            $v['replaces'] = $twin ? ($twin['label'] !== '' ? $twin['label'] : $twin['name']) : '';
        }
        return $v;
    }

    /** PC déjà suivi qui semble être le même (même nom et une carte réseau en commun) : l'agent a été réinstallé. */
    private static function twin(array $row, array $r): ?array
    {
        $macs = array_column($r['net'], 'mac');
        foreach (Db::all("SELECT * FROM agents WHERE status IN ('active', 'gone') AND id != ? AND name = ? COLLATE NOCASE", [$row['id'], $row['name']]) as $o) {
            if (array_intersect($macs, array_column(self::map($o['report'])['net'] ?? [], 'mac'))) return $o;
        }
        return null;
    }

    private static function row(string $id, string ...$status): array
    {
        $row = preg_match('/^[0-9a-f]{64}$/', $id) ? Db::one('SELECT * FROM agents WHERE id = ?', [$id]) : null;
        if ($row === null) throw new RuntimeException('Ce PC n\'est plus dans la liste.', 404);
        if ($status && !in_array($row['status'], $status, true)) throw new RuntimeException('Cette action ne s\'applique plus à ce PC : rechargez la page.', 409);
        return $row;
    }

    public static function accept(string $id): array
    {
        $row = self::row($id, 'pending', 'refused');
        $now = time();
        $r = self::map($row['report']);
        $twin = $r ? self::twin($row, $r) : null;
        $since = ['_threat' => $now + (int)$row['clock'] - 86400, '_excl' => $now + (int)$row['clock'] - 86400]; // l'historique plus ancien n'est pas une alerte
        $label = $row['label'] !== '' ? $row['label'] : (string)($twin['label'] ?? '');
        if ($twin) self::forget($twin['id']);
        Db::q("UPDATE agents SET status = 'active', accepted_ts = ?, label = ?, since = ? WHERE id = ?", [$now, $label, self::json($since), $id]);
        $name = $label !== '' ? $label : $row['name'];
        Db::event('pc', $row['mac'], "PC suivi par l'agent : $name" . ($twin ? ' (agent réinstallé)' : ''));
        Notify::alerts(self::refresh());
        return ['ok' => true, 'name' => $name];
    }

    public static function refuse(string $id): array
    {
        $row = self::row($id, 'pending');
        Db::q("UPDATE agents SET status = 'refused', report = '', since = '' WHERE id = ?", [$id]);
        Db::event('pc', $row['mac'], "PC refusé : {$row['name']} (code " . self::code($id) . ')');
        return ['ok' => true, 'name' => $row['name']];
    }

    /** Retire un PC de la liste. Si l'agent y est encore installé, il redemandera un accord. */
    public static function remove(string $id): array
    {
        $row = self::row($id);
        $name = $row['label'] !== '' ? $row['label'] : $row['name'];
        self::forget($id);
        Db::event('pc', $row['mac'], "PC retiré de la liste : $name");
        return ['ok' => true, 'name' => $name];
    }

    private static function forget(string $id): void
    {
        Db::q('DELETE FROM agents WHERE id = ?', [$id]);
        Db::q("UPDATE alerts SET status = 'resolved', resolved_ts = ? WHERE substr(rule, 1, 3) = 'pc_' AND status != 'resolved' AND instr(fp, ?) > 0",
            [time(), '|' . substr($id, 0, 16)]);
    }

    public static function rename(string $id, string $label): array
    {
        $row = self::row($id);
        $label = clean_text($label, 40);
        Db::q('UPDATE agents SET label = ? WHERE id = ?', [$label === $row['name'] ? '' : $label, $id]);
        self::refresh();
        return ['ok' => true, 'name' => $label !== '' ? $label : $row['name']];
    }

    /** Résumé pour le tableau de bord et le menu. */
    public static function summary(): array
    {
        self::demo();
        $s = ['total' => 0, 'ok' => 0, 'problems' => 0, 'unknown' => 0, 'pending' => 0, 'names' => []];
        foreach (Db::all("SELECT * FROM agents WHERE status IN ('active', 'pending')") as $row) {
            if ($row['status'] === 'pending') {
                $s['pending']++;
                continue;
            }
            $s['total']++;
            $v = self::view($row);
            if (in_array($v['state'], ['crit', 'serious', 'warn'], true)) {
                $s['problems']++;
                $s['names'][] = $v['name'];
            } else $s[$v['state'] === 'unknown' ? 'unknown' : 'ok']++;
        }
        return $s;
    }

    /** Pastille d'un appareil de la liste : [adresse MAC → résumé du PC]. */
    public static function byMac(): array
    {
        static $cache = null;
        if ($cache !== null) return $cache;
        $cache = [];
        foreach (Db::all("SELECT * FROM agents WHERE status = 'active' AND mac != '' ORDER BY last_ts") as $row) {
            $v = self::view($row);
            $cache[$row['mac']] = ['id' => $v['id'], 'state' => $v['state'], 'os' => $v['os'], 'last' => $v['last'], 'areas' => $v['areas'],
                'title' => $v['problems'][0]['title'] ?? ''];
        }
        return $cache;
    }

    /* ------------------------------------------------------------------ démonstration */

    /** PC simulés, seulement en mode démonstration et tant qu'aucun vrai agent n'est installé. */
    private static function demo(): void
    {
        $fake = (int)Db::val('SELECT COUNT(*) FROM agents WHERE demo = 1');
        if (!Network::isDemo() || (int)Db::val('SELECT COUNT(*) FROM agents WHERE demo = 0') > 0) {
            if ($fake > 0) self::dropDemo();
            return;
        }
        $now = time();
        if ((int)Db::kv('demo_pcs', '0') > $now - 2 * 86400) {
            // ceux qui sont allumés envoient leur état tous les quarts d'heure
            if ($fake > 0) Db::q("UPDATE agents SET last_ts = ? WHERE demo = 1 AND last_ts < ? AND ip != ?", [$now - $now % 900, $now - 960, self::DEMO_AWAY]);
            return;
        }
        // première visite, ou dates de la simulation trop anciennes pour rester crédibles
        $events = Db::tx(static function () use ($now): array {
            if ((int)Db::kv('demo_pcs', '0') > $now - 2 * 86400) return []; // une autre requête vient de le faire
            Db::setKv('demo_pcs', (string)$now);
            Db::q('DELETE FROM agents WHERE demo = 1');
            $events = [];
            foreach (self::demoReports($now) as $i => [$status, $ip, $age, $d, $since]) {
                $id = hash('sha256', "demo-$i");
                $r = self::normalize($d, $now);
                $mac = self::link($ip, $r);
                if ($status === 'active') {
                    [$new, $since] = self::news($id, $r['name'], $mac, $r, $since + ['_threat' => $now - 86400]);
                    $events = [...$events, ...$new];
                }
                Db::q('INSERT INTO agents(id, name, status, seq, ip, mac, first_ts, last_ts, accepted_ts, report, since, demo) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)',
                    [$id, $r['name'], $status, $now - $age, $ip, $mac, $status === 'active' ? $now - 40 * 86400 : $now - $age, $now - $age,
                        $status === 'active' ? $now - 40 * 86400 : 0, self::json($r), $since ? self::json($since) : '']);
            }
            return $events;
        });
        if ($events) self::refresh($events);
    }

    private static function dropDemo(): void
    {
        foreach (Db::all('SELECT id FROM agents WHERE demo = 1') as $row) self::forget($row['id']);
    }

    private static function demoReports(int $now): array
    {
        $os = static fn(string $name, string $ver, int $build, int $rev, string $ed, int $age) => ['name' => $name, 'version' => $ver, 'build' => $build, 'rev' => $rev, 'edition' => $ed,
            'server' => false, 'installed' => $now - $age * 86400];
        $def = ['mode' => 'Normal', 'service' => true, 'on' => true, 'realtime' => true, 'tamper' => true, 'sig' => $now - 30000, 'scan' => $now - 3 * 86400];
        $on = ['on' => true, 'open' => false];
        $fw = ['active' => 2, 'domain' => $on, 'private' => $on, 'public' => $on];
        $sys = ['uac' => true, 'ask' => true, 'smb1' => false, 'rdp' => false, 'nla' => true, 'secureboot' => true, 'encrypted' => true, 'disk' => 511_000_000_000, 'free' => 212_000_000_000];
        $wu = ['patch' => $now - 5 * 86400, 'search' => $now - 20000, 'reboot' => false, 'off' => false, 'manual' => false];
        $av = [['name' => 'Windows Defender', 'state' => 0x061100]];
        $base = ['agent' => self::AGENT_VERSION, 'up' => 30000, 'laptop' => false, 'av' => $av, 'fwp' => [], 'def' => $def, 'threats' => [], 'excl' => ['count' => 0], 'fw' => $fw, 'wu' => $wu, 'sys' => $sys];
        return [
            ['active', '127.0.0.1', 240, array_replace($base, ['name' => 'SERVEUR-XDR', 'net' => [['mac' => 'B4:A9:FC:05:6B:3D', 'ip' => '192.168.1.51']],
                'os' => $os('Windows 11 Professionnel', '25H2', 26200, 10253, 'Professional', 400), 'up' => 1_000_000, 'wu' => ['reboot' => true] + $wu]), ['reboot' => $now - 5 * 86400]],
            ['active', '192.168.1.30', 420, array_replace($base, ['name' => 'PC-GAMER', 'net' => [['mac' => 'D8:BB:C1:4A:77:03', 'ip' => '192.168.1.30']],
                'os' => $os('Windows 11 Famille', '24H2', 26100, 6899, 'Core', 700), 'def' => ['realtime' => false, 'tamper' => false] + $def,
                'threats' => [['id' => 2147735503, 'name' => 'HackTool:Win32/GameHack', 'sev' => 4, 'ts' => $now - 9000, 'changed' => $now - 8980, 'status' => 5, 'active' => false],
                    ['id' => 2147694406, 'name' => 'Trojan:Win32/Wacatac.B!ml', 'sev' => 5, 'ts' => $now - 9 * 86400, 'changed' => $now - 9 * 86400 + 20, 'status' => 3, 'active' => false]],
                'wu' => ['patch' => (int)strtotime('2026-10-14 03:00')] + $wu]), ['rt_off' => $now - 8900, 'os_end' => $now - 30 * 86400]],
            ['active', self::DEMO_AWAY, 2 * 86400 + 4000, array_replace($base, ['name' => 'PC-PORTABLE', 'laptop' => true, 'net' => [['mac' => 'E4:5E:37:0B:92:C6', 'ip' => self::DEMO_AWAY]],
                'os' => $os('Windows 11 Famille', '25H2', 26200, 10253, 'Core', 220), 'def' => null, 'av' => [['name' => 'Avast Antivirus', 'state' => 0x041000], ['name' => 'Windows Defender', 'state' => 0x060100]],
                'fw' => ['public' => ['on' => false, 'open' => false]] + $fw, 'sys' => ['encrypted' => false, 'free' => 64_000_000_000] + $sys]), ['fw_public' => $now - 6 * 86400]],
            ['pending', '192.168.1.62', 180, array_replace($base, ['name' => 'PC-BUREAU', 'net' => [['mac' => '2C:F0:5D:81:4E:A7', 'ip' => '192.168.1.62']],
                'os' => $os('Windows 11 Professionnel', '26H2', 26300, 10253, 'Professional', 30)]), []],
        ];
    }

    /** Remet les PC simulés dans leur état de départ. */
    public static function demoReset(): void
    {
        Db::q('DELETE FROM agents WHERE demo = 1');
        Db::q("DELETE FROM kv WHERE k = 'demo_pcs'");
    }
}
