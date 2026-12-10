# dotfiles_766c70 — configuration du serveur 766c70

Dépôt des fichiers de configuration **source de vérité** du serveur `766c70`
(<IP-PUBLIQUE-VPS>, interface `ens3`, bridge Incus `incusbr1` = 192.168.101.1/24).
Les services systemd lisent directement ces fichiers via des drop-ins —
**plus besoin de copier vers `/etc` à chaque modification**.

## Exigences couvertes

1. **SSH vers le host (port 1337) accessible depuis le container Incus `laptop`**
   (192.168.101.30) via le bridge — test :
   `incus exec laptop -- bash -c 'echo > /dev/tcp/192.168.101.1/1337'`
2. **Orchestrateur headscale** : 443/80 publics → Caddy → `127.0.0.1:8080`
   (API/metrics/gRPC restent en localhost)
3. **Script pentest + container `pentest-agent`** (192.168.101.157) :
   sortie Internet complète, aucune entrée depuis l'extérieur
   (l'UI web 8080 n'est volontairement PAS exposée)

## Structure

```
dotfiles_766c70/
├── nftables.conf                  # pare-feu (commence par "flush ruleset" → idempotent)
├── fail2ban/
│   ├── fail2ban.conf -> /etc/fail2ban/...   # symlinks vers le paquet
│   ├── jail.conf, paths-*.conf -> /etc/fail2ban/...
│   ├── action.d -> /etc/fail2ban/action.d
│   ├── filter.d -> /etc/fail2ban/filter.d
│   ├── fail2ban.d/                  # vide (pour fail2ban.local)
│   └── jail.d/
│       └── 99-vlp.conf              # ★ jail sshd : backend systemd, port 1337, ban nftables
└── headscale/
    ├── config.yaml                  # ★ config headscale (policy ACL en mode file, DNS FDN+Cloudflare)
    └── acl.hujson                   # ★ ACL : autogroup:member <-> autogroup:member:*
```

## Déploiement initial (root, une seule fois)

### nftables — `/etc/systemd/system/nftables.service.d/override.conf`
```ini
[Service]
ProtectHome=read-only
ExecStart=
ExecStart=/usr/sbin/nft -f /home/vlp/dotfiles_766c70/nftables.conf
ExecReload=
ExecReload=/usr/sbin/nft -f /home/vlp/dotfiles_766c70/nftables.conf
```
> Les lignes `ExecStart=` / `ExecReload=` **vides** sont obligatoires (reset).
> Ne jamais copier-coller depuis `systemctl cat` (caractères `│` parasites).

### fail2ban — `/etc/systemd/system/fail2ban.service.d/override.conf`
```ini
[Service]
ExecStart=
ExecStart=/usr/bin/fail2ban-server -xf -c /home/vlp/dotfiles_766c70/fail2ban start
```
> `-c` doit être placé **avant** le `start` (le parser s'arrête au 1er argument).

### headscale — `/etc/systemd/system/headscale.service.d/override.conf`
```ini
[Service]
ProtectHome=read-only
ExecStart=
ExecStart=/usr/bin/headscale serve -c /home/vlp/dotfiles_766c70/headscale/config.yaml
```

### Permissions (le service headscale tourne en user `headscale`)
```bash
sudo chmod 711 /home/vlp
sudo chown vlp:headscale /home/vlp/dotfiles_766c70/headscale/config.yaml /home/vlp/dotfiles_766c70/headscale/acl.hujson
sudo chmod 640  /home/vlp/dotfiles_766c70/headscale/config.yaml /home/vlp/dotfiles_766c70/headscale/acl.hujson
```

### Activation
```bash
sudo systemctl daemon-reload
sudo systemctl restart nftables fail2ban headscale
```

## Utilisation quotidienne

```bash
# après une modif de nftables.conf
sudo systemctl reload nftables        # atomique (flush ruleset dans le même batch) — ne coupe PAS le SSH
# JAMAIS "restart" à distance : l'ExecStop fait "nft flush ruleset" et peut couper la session

# après une modif de fail2ban
sudo fail2ban-client reload           # ou: sudo systemctl reload fail2ban

# après une modif de headscale
sudo systemctl reload headscale       # SIGHUP relit config.yaml + acl.hujson
```

## Vérifications

```bash
sudo nft list ruleset | grep -E "1337|1338|limit rate|f2b"   # règles live + table fail2ban
sudo nft list ruleset | grep -c 1339                          # → 0 (UI pentest fermée)
sudo fail2ban-client status sshd                              # bans en cours
headscale nodes list                                          # tailnet (vlp est dans le groupe headscale)
systemctl is-active nftables fail2ban headscale
```

## Surface réseau exposée (input)

| Port | Service | Protection |
|---|---|---|
| 80, 443 | DNAT → container `proxy-766c70` (Caddy) | public, légitime |
| 1337 | sshd host (clés uniquement) | **bridge Incus uniquement** — aucun accès externe (drop) |
| 1339 | ~~FERMÉ~~ — l'ancien DNAT vers remoteLaptop a été retiré | — |

## Container proxy-766c70 (192.168.101.40, statique) — reverse proxy edge

- **Rôle** : point d'entrée unique 80/443 public. Le host DNAT 80/443 → `192.168.101.40`
  (`nftables.conf` : `prerouting` DNAT + `forward` accept ens3→incusbr1). L'ancien Caddy
  du host est **supprimé** (`apt remove caddy`, `/etc/caddy/Caddyfile` conservé).
  Rollback : retirer le DNAT de `nftables.conf` + `sudo systemctl reload nftables`,
  puis `sudo apt-get install caddy && sudo systemctl unmask caddy && sudo systemctl enable --now caddy`.
- Base **Debian bookworm** (image locale), IP statique `192.168.101.40`
- **Caddy 2.6.2** (deb Debian) — Caddyfile **chiffré avec age** : `caddy/proxy-766c70.Caddyfile.age`
  (le clair n'est PAS dans le dépôt — il contient le hash bcrypt basicauth).
  Clé privée age sur le host : `/root/.age-key` (600) ; clair : `/root/secrets/proxy-766c70.Caddyfile` (600).
  Déploiement (root sur le host) : `sudo ~/dotfiles_766c70/proxy-766c70/deploy-caddy.sh`
  (age -d → incus file push → chown root:caddy 640 → validate → reload).
  Le mot de passe basicauth `vlp` est dans le pass : `pass 766c70.com/caddy/vlp` (sur remoteLaptop) —
  **rotaté** car l'ancien hash était commité en public.
- **Vhosts** :
  - `pass.766c70.com` → vaultwarden **maison** `http://100.64.0.14:8222` avec **fallback auto
    sur azul** `http://100.64.0.13:8222` (`lb_policy first` + health checks `/alive` toutes les 5s)
  - `dav.766c70.com` → radicale **maison** `http://100.64.0.14:5232` avec **fallback auto
    sur azul** `http://100.64.0.13:5232` (même pattern que pass : `lb_policy first`,
    health checks sur `/.web/` toutes les 5s — la racine renvoie 302, /.web/ renvoie 200)
  - `hs.766c70.com` → `http://192.168.101.1:8080` (headscale du host)
  - `tty.766c70.com` → `http://192.168.101.32:7681` (ttyd remoteLaptop, basicauth même hash)
- **Watchdog mail** : `pass-watchdog.timer` (1 min) → `pass-watchdog.sh` sonde
  maison:8222/alive ; sur changement d'état (dégradé azul / restauré / tout down), envoie un
  mail **depuis monitoring@766c70.com** via msmtp (`/root/.msmtprc` 600 dans le container,
  compte Infomaniak `monitoring@766c70.com`, mdp depuis `pass 766c70.com/mails/maison/monitoring@766c70.com`
  sur remoteLaptop — NE PAS commiter). Testé : 250 EX_OK. Fichiers : `proxy-766c70/pass-watchdog.{sh,service,timer}`
- **Tailscale** : joint au tailnet (100.64.0.5) via `headscale preauthkeys create -u 1 --reusable false --expiration 1h`
  puis `incus exec proxy-766c70 -- tailscale up --login-server=https://hs.766c70.com --authkey=<clé>`
  (dépôt apt tailscale copié depuis remoteLaptop). `net.ipv4.ip_forward=1` dans `/etc/sysctl.d/99-tailscale.conf`.
- **Pare-feu interne** `proxy-766c70/nftables.conf` → `/etc/nftables.conf` du container :
  input drop par défaut, accept lo/established/icmp/**tcp 80** (ouvert à tous : HTTP-01 Let's Encrypt)/
  **tcp 443 uniquement depuis le set `geo_allowed`** (géoblocking)/udp 41641 (WireGuard)/`tailscale0`/DHCP gateway
- **Géoblocking 443** : pays autorisés **FR + CH + ES** — set nftables `geo_allowed` rempli par
  `geo-update.sh` (ipdeny.com, ~11 600 CIDR) via `geo-update.timer` (hebdo, lundi 04:00) et
  `geo-update.service` (après chaque reload nftables). Fichiers : `proxy-766c70/geo-update.{sh,service,timer}`
- Certificats Let's Encrypt (HTTP-01) émis par le Caddy du container une fois le DNAT actif.
- Test : `incus exec remoteLaptop -- curl -sI https://pass.766c70.com/` → 200
- **Piège** : depuis les containers du host, `hs.766c70.com` (IP publique = host local) est
  mort une fois le Caddy host arrêté → les nœuds tailscale passent « offline ». Fix : dans le
  `/etc/hosts` de chaque container nœud tailscale (gateway-766c70, remoteLaptop, proxy-766c70) :
  `192.168.101.40 hs.766c70.com` (le Caddy du proxy sert le vhost hs) + `systemctl restart tailscaled`

> ~~laptop~~ (STOPPED) : DNAT 1338 et règles forward .30 retirés de `nftables.conf`.

- 8443/9091 : accessibles uniquement depuis `incusbr1`
- headscale 8080 : `192.168.101.1:8080` uniquement (requis par proxy-766c70 ;
  exposé uniquement depuis `incusbr1` via nftables) / metrics 9090 / gRPC 50443 : 127.0.0.1 uniquement
- DERP embarqué désactivé (les clients utilisent le DERP public Tailscale en relais)
- Logs des drops : `sudo dmesg -w | grep NFT_`

## Container remoteLaptop (192.168.101.32, statique) — espace de travail remote

- Base **Debian bookworm** (image locale, aucun build) — pas de NixOS, donc pas de rebuild lourd
- IP statique `192.168.101.32` (réservation dnsmasq via `ipv4.address`)
- sshd sur **1337** (clés uniquement, `AllowUsers vlp`), exposé via `ssh 766c70.com -p 1339`
- Paquets : gpg, git, **vibe** (`uv tool install mistral-vibe --python 3.14`, v3.1.5), ttyd 1.7.7
- **ttyd** sur le port 7681 (service systemd `ttyd.service`)
- exposé en **https://tty.766c70.com** via Caddy (basic auth, même hash que laptop/notebooks)
  → bloc vhost dans `caddy/tty.766c70.com.conf`, à ajouter à `/etc/caddy/Caddyfile` :
  `sudo tee -a /etc/caddy/Caddyfile < caddy/tty.766c70.com.conf` (sans les commentaires)
  puis `sudo caddy validate --config /etc/caddy/Caddyfile && sudo systemctl reload caddy`
- accès alternatif par tunnel SSH : `ssh -p 1339 vlp@766c70.com -L 7681:localhost:7681`
- **Snapshot `vanilla`** = conf de base → rollback : `incus restore remoteLaptop vanilla`
- **Tailscale** connecté au headscale du host (`https://hs.766c70.com`) :
  node `remotelaptop` (user vlp), MagicDNS actif (`*.vlpnet.hs.766c70.com`)
  → rejoindre un nouveau container : `headscale preauthkeys create -u 1 --reusable false --expiration 1h`
  puis `tailscale up --login-server=https://hs.766c70.com --authkey=<clé>`
- **Hub SSH** : clé privée `id_ed25519` copiée depuis l'ancien container `laptop` →
  dans `/home/vlp/.ssh/`. Alias dans `~/.bashrc` (port 1337 partout) :
  `srv` → host 766c70 (192.168.101.1) · `azul` → 100.64.0.13 · `maison` → 100.64.0.14
- **passwordstore** (`pass`) : store cloné dans `~/.password-store` depuis
  `git@git.fdn.fr:vlp/passwordstore.git`, clé GPG privée `AB8B02134A7467D2` importée
  (exportée de l'ancien laptop). `GIT_SSH_COMMAND="ssh -4"` dans le bashrc (git.fdn.fr
  ne répond qu'en IPv6 depuis le container). Testé : `pass ls` + déchiffrement OK.
- **msmtp** : conf copiée de l'ancien laptop (`~/.msmtprc`, Infomaniak:587 STARTTLS,
  mot de passe via `pass 766c70.com/laptop/vlp@fdn.fr`), logfile adapté
  (`~/.msmtp.log`). Testé : envoi à vlp@fdn.fr → `250 queued` ✅
- **Mail mbsync + neomutt** : `~/.mbsyncrc` (isync 1.4.4, Infomaniak IMAP, PassCmd via pass,
  Maildir `~/.mail/vlp`), `~/.config/neomutt/neomuttrc` (+ `~/.muttrc` → lien),
  `~/.mailcap`, khard, signature. Paquets : isync neomutt aspell-fr urlview khard w3m neovim.
  Ajusts : `TLSVersions` supprimé (non reconnu par isync 1.4.4), `pgp_sign_as` → clé importée
  `AB8B02134A7467D2`. Sync testée : ~21 000 mails. `mbsync -a` pour sync, `neomutt` pour lire.
- **Sync contacts/événements** : vdirsyncer (CardDAV/CalDAV sur `dav.766c70.com` = radicale maison,
  mot de passe via `pass .../radicale/vlp`) → `~/.contacts/mycontacts` (201 vcf) et
  `~/.calendar/mycalendar` (907 ics). khard (recherche contacts dans neomutt via
  `query_command`, Tab en compose) + khal (`~/.config/khal/config`).
- **Timers systemd** (user vlp) : `mbsync.timer` toutes les 10 min, `vdirsync.timer` horaire
  (`systemctl list-timers` pour vérifier)
- **weechat** (service `weechat.service` → tmux, user vlp) : attacher via ttyd/ssh avec
  `tmux attach -t weechat`. IRC geeknode (SSL 6697, salons #fdn + #fdn-adminsys, credentials
  `pass admin/im/irc/geeknode/vlp`) + **matrix.fdn.fr** via weechat-matrix
  (`pass admin/im/matrix.fdn.fr/vlp`, autoconnect on). Note : module python `nio` installé
  via pip --user (wheel PyPI/deb incomplète), plugin lié dans `~/.weechat/python/autoload/`.
- **Snapshots hebdo** : `snapshot-remoteLaptop.sh` + timer `snapshot-remoteLaptop.timer`
  (dim. 03:00, `Persistent`) sur le host → snapshot `hebdo-YYYYMMDD-HHMMSS`, **rétention 5 max**,
  `vanilla` toujours protégé. Test : `sudo systemctl start snapshot-remoteLaptop.service`
- **Sécurité container** (audit fait) : sshd 1337 clés seules (AllowUsers vlp, no root, no password) ;
  pare-feu interne nftables (`/etc/nftables.conf`, service actif) : ttyd 7681 accepté **uniquement**
  depuis le host 192.168.101.1 (Caddy+basicauth), ssh 1337 ouvert (DNAT public host:1339 + tailnet),
  WireGuard UDP 41641, le reste drop+log. `~/.password-store` en 700. Internet: host n'expose que
  80/443/1337/1338/1339 (1339 rate-limité).

## Note IPv6 (2026-11-29)
Le host a une IPv6 globale (AAAA de *.766c70.com) mais l'infra n'est servie qu'en IPv4
(DNAT en `ip nat` uniquement). Règle ajoutée dans `nftables.conf` : `reject with tcp reset`
sur 80/443 en IPv6 depuis ens3 → les clients basculent aussitôt en IPv4 (Happy Eyeballs).
À retirer si les AAAA sont supprimés côté DNS.
