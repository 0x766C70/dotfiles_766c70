#!/bin/bash
# ================================================================
# Snapshot hebdomadaire de remoteLaptop, rétention : 5 max.
# Le snapshot "vanilla" est toujours conservé.
# Installé sur le host : /usr/local/bin/snapshot-remoteLaptop.sh
# Piloté par le timer systemd snapshot-remoteLaptop.timer (dim. 03:00)
# ================================================================
set -euo pipefail

NAME="hebdo-$(date +%Y%m%d-%H%M%S)"
incus snapshot create remoteLaptop "$NAME"
echo "$(date -u +%FT%TZ) snapshot créé : $NAME"

# Liste les snapshots, trie du plus récent au plus ancien (noms horodatés)
mapfile -t SNAPS < <(incus query "/1.0/instances/remoteLaptop/snapshots?recursion=1" \
  | python3 -c "import json,sys; [print(s['name']) for s in json.load(sys.stdin)]" | sort -r)

TOTAL=${#SNAPS[@]}
if [ "$TOTAL" -gt 5 ]; then
  for OLD in "${SNAPS[@]:5}"; do
    if [ "$OLD" = "vanilla" ]; then
      echo "vanilla protégé, on saute"
      continue
    fi
    incus snapshot delete remoteLaptop "$OLD"
    echo "$(date -u +%FT%TZ) snapshot supprimé (rétention 5) : $OLD"
  done
fi
echo "$(date -u +%FT%TZ) total snapshots : $(incus query /1.0/instances/remoteLaptop/snapshots?recursion=1 | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')"
