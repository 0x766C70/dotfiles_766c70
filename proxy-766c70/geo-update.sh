#!/bin/bash
# Met à jour le set nftables geo_allowed (FR + CH + ES) depuis ipdeny.com
# Installé dans proxy-766c70 : /usr/local/bin/geo-update.sh
# Lanché par geo-update.timer (hebdo) et après chaque rechargement de nftables.
set -eu
PAYS="fr ch es"
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

for c in $PAYS; do
	curl -sf --max-time 30 "https://www.ipdeny.com/ipblocks/data/countries/$c.zone" >> "$TMP"
done
[ -s "$TMP" ] || { echo "geo-update: aucune donnée téléchargée, set non modifié" >&2; exit 1; }

# nft: un message netlink est limité en taille -> on découpe en paquets de 500 CIDR
/usr/sbin/nft flush set inet filter geo_allowed
split -l 500 "$TMP" "$TMP.part-"
for part in "$TMP".part-*; do
	awk '{ printf "add element inet filter geo_allowed { %s }\n", $1 }' "$part" | /usr/sbin/nft -f -
	rm -f "$part"
done

echo "geo-update: $(wc -l < "$TMP") CIDR (${PAYS}) chargés dans geo_allowed"
