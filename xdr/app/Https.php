<?php
/*
 * Sentinelle XDR — connexion chiffrée (HTTPS) à la console.
 *
 * L'installateur fabrique le certificat, ouvre le port dans IIS et note ses réglages dans config/installeur.php.
 * La console n'accepte alors plus rien en clair venant d'un autre appareil, sauf trois demandes sans secret : « session »
 * (dit où est l'adresse chiffrée), « certificat » (à installer sur l'appareil) et « agent » (rapports signés des PC).
 *
 * L'appareil reçoit ce certificat par un réseau qu'il ne peut pas encore vérifier. C'est donc son code (le début de son
 * empreinte SHA-256), comparé avec celui que montre le serveur, qui prouve que c'est le bon : il n'est jamais donné en clair.
 */
declare(strict_types=1);

final class Https
{
    /** Réseau privé virtuel Tailscale : il chiffre déjà tout d'un bout à l'autre. */
    private const VPN = ['100.64.0.0/10', 'fd7a:115c:a1e0::/48'];
    private const FIX = 'Sur le serveur, relancez l\'installateur de Sentinelle : ';

    /** Réglages écrits par l'installateur : ports, noms et adresses du certificat. Null : HTTPS n'est pas en place. */
    public static function config(): ?array
    {
        $c = Cfg::get('https');
        $port = is_array($c) ? (int)($c['port'] ?? 0) : 0;
        if ($port < 1 || $port > 65535) return null;
        $names = array_filter((array)($c['noms'] ?? []), static fn($n) => is_string($n) && preg_match('/^[a-z0-9_-]{1,63}(\.local)?$/D', $n));
        $ips = array_filter((array)($c['ips'] ?? []), static fn($ip) => is_string($ip) && filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4));
        return $ips ? ['port' => $port, 'http' => (int)($c['http'] ?? 80), 'names' => array_values($names), 'ips' => array_values($ips)] : null;
    }

    /** Faut-il refuser les connexions en clair ? Oui dès que HTTPS est en place, sauf choix contraire dans config/config.php. */
    public static function required(): bool
    {
        return self::config() !== null && Cfg::get('autoriser_http') !== true;
    }

    /** Cette demande circule-t-elle en clair sur le réseau de la maison ? (le serveur lui-même et Tailscale : non) */
    public static function plain(): bool
    {
        if (is_https() || is_local_request()) return false;
        $server = normalize_ip((string)($_SERVER['SERVER_ADDR'] ?? $_SERVER['LOCAL_ADDR'] ?? ''));
        foreach (self::VPN as $net) {
            if (ip_in(client_ip(), $net) && ip_in($server, $net)) return false;
        }
        return true;
    }

    /** Adresse chiffrée de la console, sur le nom ou l'adresse que le visiteur utilise déjà si le certificat les couvre ($plain : celle en clair). */
    public static function url(bool $plain = false): string
    {
        $c = self::config();
        if ($c === null) return '';
        $hosts = [...self::reachable($c['ips']), ...array_diff($c['names'], ['localhost'])];
        $asked = strtolower((string)parse_url('http://' . (string)($_SERVER['HTTP_HOST'] ?? ''), PHP_URL_HOST));
        $host = in_array($asked, $hosts, true) ? $asked : ($hosts[0] ?? $c['ips'][0]);
        [$scheme, $port, $usual] = $plain ? ['http', $c['http'], 80] : ['https', $c['port'], 443];
        return "$scheme://$host" . ($port === $usual ? '' : ":$port") . rtrim(str_replace('\\', '/', dirname((string)($_SERVER['SCRIPT_NAME'] ?? '/'))), '/') . '/';
    }

    /** Certificat de l'autorité du serveur (public), celui que chaque appareil doit accepter. */
    public static function certificate(): ?array
    {
        static $cert = false;
        if ($cert !== false) return $cert;
        $pem = self::config() === null ? '' : (string)@file_get_contents(self::file());
        $x = $pem === '' ? false : @openssl_x509_parse($pem);
        $der = $x !== false && preg_match('/-----BEGIN CERTIFICATE-----(.+?)-----END/s', $pem, $m) ? (string)base64_decode($m[1]) : '';
        if ($der === '') return $cert = null;
        $hash = strtoupper(hash('sha256', $der));
        return $cert = ['der' => $der, 'code' => implode('-', str_split(substr($hash, 0, 16), 4)), 'sha256' => implode(':', str_split($hash, 2)),
            'name' => clean_text($x['subject']['CN'] ?? '', 80), 'until' => (int)($x['validTo_time_t'] ?? 0)];
    }

    /**
     * HTTPS répond-il vraiment ? Le serveur se connecte à lui-même et contrôle le certificat présenté, comme le ferait un autre
     * appareil. Renvoie ['ok', 'error', 'until' => fin du certificat présenté] ; résultat gardé cinq minutes, vingt secondes si c'est une panne.
     */
    public static function status(bool $now = false): array
    {
        $c = self::config();
        if ($c === null) return ['ok' => false, 'error' => 'HTTPS n\'est pas en place', 'until' => 0];
        $s = cache_get('https', $now ? 0 : 300, static function () use ($c): array {
            $ko = static fn(string $why): array => ['ok' => false, 'error' => $why, 'until' => 0, 'at' => time()];
            if (self::certificate() === null) return $ko('le certificat a disparu du dossier « certs »');
            $tls = stream_context_create(['ssl' => ['cafile' => self::file(), 'peer_name' => 'localhost', 'capture_peer_cert' => true]]);
            $errno = 0;
            $why = '';
            set_error_handler(static function (int $_, string $m) use (&$why): bool { $why .= $m . ' '; return true; });
            try {
                $s = stream_socket_client('ssl://127.0.0.1:' . $c['port'], $errno, $_msg, 4, STREAM_CLIENT_CONNECT, $tls);
            } finally {
                restore_error_handler();
            }
            if ($s === false) {
                if ($errno !== 0) return $ko('rien ne répond sur le port ' . $c['port']);
                return $ko(preg_match('/certificate|did not match/i', $why) ? 'le port ' . $c['port'] . ' présente un autre certificat, ou un certificat expiré'
                    : 'la connexion chiffrée échoue (' . str_limit($why, 200) . ')');
            }
            $x = openssl_x509_parse(stream_context_get_params($s)['options']['ssl']['peer_certificate']);
            fclose($s);
            return ['ok' => true, 'error' => '', 'until' => (int)($x['validTo_time_t'] ?? 0), 'at' => time()];
        });
        return $s['ok'] || $now || $s['at'] > time() - 20 ? $s : self::status(true);
    }

    /** Pour la page de connexion et l'installateur : où continuer en chiffré. Le code du certificat est réservé aux connexions sûres. */
    public static function offer(bool $code): ?array
    {
        if (self::config() === null) return null;
        $cert = $code && !self::plain() ? self::certificate() : null;
        return ['url' => self::url(), 'ok' => self::status()['ok']] + ($cert ? ['code' => $cert['code']] : []);
    }

    /** Pour la page Paramètres. */
    public static function view(): array
    {
        $c = self::config();
        $now = !self::plain();
        if ($c === null) return ['on' => false, 'now' => $now, 'https' => is_https()];
        $cert = self::certificate();
        $s = self::status(true);
        return ['on' => true, 'now' => $now, 'https' => is_https(), 'required' => self::required(), 'ok' => $s['ok'], 'error' => $s['error'], 'url' => self::url(), 'http' => self::url(true),
            'until' => $s['until'], 'root_until' => $cert['until'] ?? 0, 'name' => $cert['name'] ?? '',
            'code' => $now ? $cert['code'] ?? '' : '', 'sha256' => $now ? $cert['sha256'] ?? '' : '',
            'names' => [...array_diff($c['names'], ['localhost']), ...$c['ips']]];
    }

    /** Depuis quand la console refuse-t-elle les connexions en clair ? (0 : elle les accepte) */
    public static function since(): int
    {
        $ts = (int)Db::kv('https_since', '0');
        if (self::required() === ($ts > 0)) return $ts;
        $ts = self::required() ? time() : 0;
        Db::setKv('https_since', (string)$ts);
        return $ts;
    }

    /** Constats pour la page Menaces : [règle, gravité, titre, explication, correction]. */
    public static function problems(): array
    {
        $c = self::config();
        $since = self::since();
        if (!self::required()) {
            if (Db::kv('ui_https', '1') !== '0') return [];
            return [['xdr_http', 'moyenne', 'Console ouverte sans chiffrement (HTTP)',
                'Votre mot de passe Sentinelle circule en clair sur le réseau de la maison : un appareil piraté, ou un enfant débrouillard, peut le lire puis lever ses propres limites.',
                $c === null ? self::FIX . 'il met le HTTPS en place. Changez ensuite le mot de passe de la console.' : 'Retirez « autoriser_http » de config/config.php, puis changez le mot de passe de la console.']];
        }
        $day = static fn(int $ts): string => date('d/m/Y', $ts);
        $out = [];
        if ((int)(Auth::admin()['pw_changed'] ?? $since) < $since) {
            $out[] = ['https_pw', 'faible', 'Mot de passe de la console plus ancien que le HTTPS',
                'S\'il a déjà servi depuis un autre appareil, il a circulé en clair sur le réseau de la maison : quelqu\'un a pu le noter.',
                'Paramètres › Sécurité de la console › Changer le mot de passe.'];
        }
        $s = self::status();
        if (!$s['ok']) {
            $out[] = ['https_down', 'elevee', 'La console ne répond plus en HTTPS',
                'Les autres appareils de la maison ne peuvent plus l\'ouvrir : ' . $s['error'] . '. Elle reste ouverte sur le serveur lui-même (http://localhost).',
                self::FIX . 'il remet le certificat et le port en place.'];
        } elseif ($s['until'] < time() + 45 * 86400) {
            $out[] = ['https_end', 'moyenne', 'Le certificat HTTPS de la console expire le ' . $day($s['until']),
                'La tâche planifiée « Sentinelle XDR - Certificat HTTPS » aurait déjà dû passer au suivant.', self::FIX . 'il la remet en place. Rien à refaire sur les autres appareils.'];
        }
        $cert = self::certificate();
        if ($cert !== null && $cert['until'] < time() + 365 * 86400) {
            $out[] = ['https_root', 'faible', 'Le HTTPS de la console arrive au bout de ses dix ans', 'Le dernier certificat préparé expire le ' . $day($cert['until']) . '.',
                self::FIX . 'il en refait un. Chaque appareil devra l\'accepter une nouvelle fois.'];
        }
        if (!array_filter(self::reachable($c['ips']), static fn($ip) => !ip_in($ip, self::VPN[0]))) {
            $out[] = ['https_ip', 'elevee', 'Le serveur a changé d\'adresse', 'Le certificat HTTPS de la console porte encore l\'ancienne (' . $c['ips'][0] . ') : les raccourcis des autres appareils ne mènent plus nulle part.',
                self::FIX . 'il refait le certificat, que chaque appareil devra accepter de nouveau. Pour que cela ne se reproduise pas : Freebox OS › Paramètres de la Freebox › DHCP › Baux statiques.'];
        }
        return $out;
    }

    private static function file(): string
    {
        return XDR_ROOT . '/certs/sentinelle-racine.pem';
    }

    /** Parmi ces adresses, celles que ce PC porte toujours. Celles de Tailscale ne se vérifient pas d'ici : gardées telles quelles. */
    private static function reachable(array $ips): array
    {
        static $mine = null;
        if ($mine === null) {
            $mine = [];
            foreach (function_exists('net_get_interfaces') ? (@net_get_interfaces() ?: []) : [] as $card) {
                foreach ($card['unicast'] ?? [] as $u) $mine[] = (string)($u['address'] ?? '');
            }
        }
        return $mine ? array_values(array_filter($ips, static fn($ip) => in_array($ip, $mine, true) || ip_in($ip, self::VPN[0]))) : $ips;
    }
}
