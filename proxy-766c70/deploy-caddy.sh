#!/bin/bash
# Déploie le Caddyfile chiffré (age) dans proxy-766c70 — à lancer en ROOT sur le host 766c70.
#   sudo ~/dotfiles_766c70/proxy-766c70/deploy-caddy.sh
# Prérequis : age installé, clé privée /root/.age-key (600), secret clair /root/secrets/proxy-766c70.Caddyfile
set -eu
REPO=/home/vlp/dotfiles_766c70
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

age -d -i /root/.age-key -o "$TMP" "$REPO/caddy/proxy-766c70.Caddyfile.age"
incus file push "$TMP" proxy-766c70/etc/caddy/Caddyfile
incus exec proxy-766c70 -- bash -c '
	chown root:caddy /etc/caddy/Caddyfile && chmod 640 /etc/caddy/Caddyfile
	caddy validate --config /etc/caddy/Caddyfile >/dev/null && systemctl reload caddy
'
echo "Caddyfile déployé et rechargé dans proxy-766c70"
