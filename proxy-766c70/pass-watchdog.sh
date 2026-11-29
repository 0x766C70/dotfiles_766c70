#!/bin/bash
# Watchdog pass.766c70.com — surveille maison:8222/alive, envoie un mail
# via msmtp lors d'un basculement (dégradé sur azul / retour à la normale).
# Installé dans proxy-766c70 : /usr/local/bin/pass-watchdog.sh
# Timer systemd : pass-watchdog.timer (toutes les minutes).
set -u
STATE=/run/pass-mode
MAISON=http://100.64.0.14:8222/alive
AZUL=http://100.64.0.13:8222/alive
MODE=$(cat "$STATE" 2>/dev/null || echo maison)

if curl -sf --max-time 4 "$MAISON" >/dev/null 2>&1; then NEW=maison
elif curl -sf --max-time 4 "$AZUL" >/dev/null 2>&1; then NEW=azul
else NEW=down; fi   # les deux down : Caddy servira des 502, mail envoyé une fois

if [ "$NEW" != "$MODE" ]; then
	echo "$NEW" > "$STATE"
	case "$NEW" in
		azul)  SUBJ="[766c70] MODE DÉGRADÉ : pass.766c70.com bascule sur azul (maison down)" ;;
		maison) SUBJ="[766c70] RESTAURÉ : pass.766c70.com revient sur maison" ;;
		down)   SUBJ="[766c70] ALERTE : maison ET azul down, pass.766c70.com indisponible" ;;
	esac
	{
		echo "From: vlp@fdn.fr"
		echo "To: vlp@fdn.fr"
		echo "Subject: $SUBJ"
		echo
		echo "$SUBJ"
		echo "Date: $(date -u)"
		echo "Proxy: proxy-766c70 (192.168.101.40) — état précédent: $MODE, nouveau: $NEW"
	} | msmtp -t
fi
