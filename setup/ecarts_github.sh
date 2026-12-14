#!/usr/bin/env bash
# Lecture seule : compare les dépôts du compte GitHub floSa à setup/projets.json.
# Sortie : "A INTEGRER <nom> (<privé|public>, <dernier push>, copie locale : ...)" pour un dépôt GitHub absent
# du référentiel, "ABSENT DE GITHUB <nom>" pour l'inverse. Rien n'est modifié.
# Usage : bash ecarts_github.sh [RACINE]
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(cd "$SCRIPT_DIR/../../.." && pwd)}"
PY="$(command -v python3 || command -v python)"
command -v gh >/dev/null 2>&1 || { echo "NON VERIFIE : gh introuvable"; exit 0; }
[ -n "$PY" ] || { echo "NON VERIFIE : python introuvable"; exit 0; }

GH="$(gh repo list floSa --limit 500 --json name,isPrivate,pushedAt -q '.[] | [.name,(if .isPrivate then "privé" else "public" end),.pushedAt[0:10]] | @tsv' 2>/dev/null | tr -d '\r')"
[ -n "$GH" ] || { echo "NON VERIFIE : liste GitHub vide ou injoignable"; exit 0; }
REF="$("$PY" -c "import json,sys;print('\n'.join(n for v in json.load(open(sys.argv[1])).values() for n in v))" "$SCRIPT_DIR/projets.json" | tr -d '\r')"

EXCLUS="$(grep -vE '^\s*(#|$)' "$SCRIPT_DIR/exclus.txt" 2>/dev/null | tr -d '\r')"
n=0
while IFS=$'\t' read -r nom vis date; do
    echo "$REF" | grep -qxF "$nom" && continue
    echo "$EXCLUS" | grep -qxF "$nom" && continue
    loc="$(find "$ROOT" -maxdepth 4 -iname "$nom" -type d -not -path '*/node_modules/*' 2>/dev/null | head -1)"
    echo "A INTEGRER  $nom ($vis, $date, copie locale : ${loc:-aucune})"; n=$((n+1))
done <<< "$GH"
while read -r nom; do
    echo "$GH" | cut -f1 | grep -qxF "$nom" || { echo "ABSENT DE GITHUB  $nom"; n=$((n+1)); }
done <<< "$REF"
[ "$n" -eq 0 ] && echo "REFERENTIEL = GITHUB : aucun écart."
exit 0
