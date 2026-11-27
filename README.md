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
| 80, 443 | Caddy (headscale, vhosts) | public, légitime |
| 1337 | sshd host (clés uniquement) | rate-limit 6/min + fail2ban (nftables) |
| 1338 | DNAT → sshd laptop (192.168.101.30):1337 | rate-limit 6/min |
| 1339 | DNAT → sshd nixLaptop (192.168.101.32):1337 — `ssh 766c70.com -p 1339` | rate-limit 6/min |

- 8443/9091 : accessibles uniquement depuis `incusbr1`
- headscale 8080 / metrics 9090 / gRPC 50443 : 127.0.0.1 uniquement
- DERP embarqué désactivé (les clients utilisent le DERP public Tailscale en relais)
- Logs des drops : `sudo dmesg -w | grep NFT_`

## Container nixLaptop (192.168.101.32, statique)

- IP fixée à `192.168.101.32` (réservation dnsmasq + `useDHCP = false` dans sa config NixOS)
- sshd sur le port **1337** (`services.openssh.ports = [ 1337 ]`, socket `sshd.socket` activé → persistant au boot)
- exposé en `ssh 766c70.com -p 1339` via DNAT (voir `nftables.conf`)
