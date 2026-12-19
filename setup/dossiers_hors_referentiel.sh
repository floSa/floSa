#!/usr/bin/env bash
# Lecture seule : repère les dossiers git présents sur le disque (hors _hors_git) mais absents de projets.json.
# (les worktrees git, où .git est un fichier, sont ignorés.)
# Sortie : "A TRANCHER <chemin> (remote, branche, poussé|NON POUSSE|modifs)" ; les dépôts imbriqués dans un autre
# dépôt (sources de tiers) sont ignorés. Rien n'est modifié : on demande à l'utilisateur d'intégrer au
# référentiel (projets.json + catégorie) ou de déplacer le dossier dans _hors_git.
# Usage : bash dossiers_hors_referentiel.sh [RACINE]
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(cd "$SCRIPT_DIR/../../.." && pwd)}"
PY="$(command -v python3 || command -v python)"
[ -n "$PY" ] || { echo "NON VERIFIE : python introuvable"; exit 0; }
REF="$("$PY" "$SCRIPT_DIR/update_arborescence.py" --list-repos 2>/dev/null | tr -d '\r' | cut -d'|' -f2)"
n=0
while IFS= read -r g; do
    r="${g#$ROOT/}"; r="${r%/.git}"; d="$ROOT/$r"
    echo "$REF" | grep -qxF "$r" && continue
    p="$(dirname "$r")"; nested=0
    while [ "$p" != "." ] && [ "$p" != "/" ]; do [ -e "$ROOT/$p/.git" ] && { nested=1; break; }; p="$(dirname "$p")"; done
    [ "$nested" -eq 1 ] && continue
    remote="$(git -C "$d" remote get-url origin 2>/dev/null)"
    b="$(git -C "$d" branch --show-current 2>/dev/null)"
    ahead="$(git -C "$d" rev-list --count '@{u}..HEAD' 2>/dev/null || echo "?")"
    etat="poussé"
    [ "$ahead" != "0" ] && etat="NON POUSSE"
    [ -n "$(git -C "$d" status --porcelain -uno 2>/dev/null)" ] && etat="modifs"
    echo "A TRANCHER $r (${remote:-sans remote}, ${b:-?}, $etat)"
    n=$((n+1))
done < <(find "$ROOT" -maxdepth 5 -name .git -type d -not -path '*/_hors_git/*' -not -path '*/node_modules/*' -not -path '*/.venv/*' 2>/dev/null | sort)
[ "$n" -eq 0 ] && echo "DISQUE = REFERENTIEL : aucun dossier git hors référentiel."
exit 0
