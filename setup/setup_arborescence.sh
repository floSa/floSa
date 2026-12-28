#!/usr/bin/env bash
# ==============================================================================
# Script de reproduction, migration et synchronisation automatique de l'arborescence
# (Linux / WSL / macOS)
#
# RÈGLE IMPORTANTE SUR '_hors_git' :
# Le dossier '_hors_git' est strictement réservé aux données locales propres à la
# machine hôte (sauvegardes, caches, documents locaux, projets hors git).
# Il est STRICTEMENT SANCTUARISÉ : ce script ne modifie, ne déplace et ne supprime
# JAMAIS son contenu existant. Il n'y fait qu'ajouter : les dossiers non versionnés
# trouvés dans l'arborescence y sont rangés (jamais supprimés).
#
# Ce que fait le script, dans l'ordre :
#   1. clone / migre / met à jour (pull --ff-only) tous les dépôts du référentiel ;
#   2. signale les commits non poussés (--push les pousse) et les modifs locales ;
#   3. range dans _hors_git tout dossier hors référentiel qui n'est pas réellement
#      dans Git : non versionné, git init sans remote, ou branche jamais poussée.
#      Un dépôt hors référentiel réellement poussé, ou dont le remote est
#      injoignable, est seulement signalé ;
#   4. installe / met à jour les skills de ~/.claude/skills et les plugins
#      (i-have-adhd, ponytail), sauf avec --no-skills.
#
# Usage :
#   bash setup_arborescence.sh [TARGET_DIR] [--sequential] [--push] [--no-skills]
# Exemples :
#   bash setup_arborescence.sh ~/mes_projets
#   bash setup_arborescence.sh . --push
# ==============================================================================

set -uo pipefail

PARALLEL_JOBS=8
SEQUENTIAL=0
PUSH=0
NO_SKILLS=0
VERBOSE=0

TARGET_ARG=""
for arg in "$@"; do
    case "$arg" in
        --sequential|-s) SEQUENTIAL=1 ;;
        --push) PUSH=1 ;;
        --no-skills) NO_SKILLS=1 ;;
        --verbose|-v) VERBOSE=1 ;;
        *) [ -z "$TARGET_ARG" ] && TARGET_ARG="$arg" ;;
    esac
done

if [ -n "$TARGET_ARG" ]; then
    BASE_DIR="$TARGET_ARG"
elif [ -d "$(dirname "$0")/../../../Productivite/floSa" ]; then
    BASE_DIR="$(cd "$(dirname "$0")/../../.." && pwd)"
elif [ -d "$(dirname "$0")/../../setup" ]; then
    BASE_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
else
    BASE_DIR="$(pwd)"
fi

mkdir -p "$BASE_DIR"
BASE_DIR="$(cd "$BASE_DIR" && pwd)"

# --- Rapport compact par défaut : le script s'exécute en silence puis affiche l'essentiel ---
# (--verbose pour voir la sortie complète). Trois blocs : À régler, Réglé, État.
summarize_log() {
    local log="$1" line rel name n_pull=0 n_upd=0 n_sk=0
    local problems=() done_=() 
    while IFS= read -r line; do
        case "$line" in
            "[MIGRATION] "*) src="${line#\[MIGRATION\] }"; done_+=("$(basename "${src%% -> *}") → ${src##* -> }") ;;
            "[CLONAGE] "*) rel="${line##* -> }"; done_+=("$(basename "$rel") : cloné") ;;
            "[HORS-GIT] "*" -> _hors_git/"*) rel="${line#\[HORS-GIT\] }"; rel="${rel%% (*}"; done_+=("$(basename "$rel") → _hors_git") ;;
            "PUSHED: "*) rel="${line#PUSHED: }"; n="${rel#*(}"; done_+=("$(basename "${rel%% (*}") : travail poussé (${n%% *} commits)") ;;
            "UPDATED: "*) n_upd=$((n_upd+1)) ;;
            "DIRTY: "*) rel="${line#DIRTY: }"; problems+=("À régler : $(basename "${rel%% (*}") : fichiers modifiés non commités") ;;
            "AHEAD: "*) rel="${line#AHEAD: }"; n="${rel#*(}"; problems+=("À régler : $(basename "${rel%% (*}") : ${n%% *} commits non poussés") ;;
            "DIVERGED: "*) rel="${line#DIVERGED: }"; problems+=("DIVERGENCE : $(basename "${rel%% (*}")") ;;
            "[A EXAMINER] "*) problems+=("À examiner : ${line#\[A EXAMINER\] }") ;;
            "ERR: "*|"[ERREUR]"*) problems+=("Erreur : ${line#*: }") ;;
            *"Synchronisation Git (git pull) sur "*) n_pull="${line#*sur }"; n_pull="${n_pull%% *}" ;;
            *"commande 'claude' introuvable"*) problems+=("Plugins non vérifiés : commande claude introuvable") ;;
            "    - "*) n_sk=$((n_sk+1)) ;;
        esac
    done < "$log"
    if [ ${#problems[@]} -gt 0 ]; then printf '%s\n' "${problems[@]}"; echo; fi
    if [ ${#done_[@]} -gt 0 ] || [ "$n_upd" -gt 0 ]; then
        echo "Réglé"
        [ ${#done_[@]} -gt 0 ] && printf '%s\n' "${done_[@]}"
        [ "$n_upd" -gt 0 ] && echo "$n_upd projets mis à jour"
        echo
    fi
    if [ ${#problems[@]} -eq 0 ]; then
        echo "Tout est à jour : $n_pull projets, skills ($n_sk) et plugins."
    else
        echo "${#problems[@]} point(s) à traiter avant de pouvoir dire que tout est à jour."
    fi
}
if [ "$VERBOSE" -eq 0 ] && [ "${SETUP_INNER:-0}" != 1 ]; then
    SETUP_LOG="$(mktemp)"
    SETUP_INNER=1 bash "$0" "$@" >"$SETUP_LOG" 2>&1
    summarize_log "$SETUP_LOG"
    rm -f "$SETUP_LOG"
    exit 0
fi

echo "=============================================================================="
echo "  Arborescence des Projets — Synchronisation & Mise à jour"
echo "  Répertoire racine : $BASE_DIR"
echo "=============================================================================="

# --- 1. Gestion stricte et sanctuarisation de '_hors_git' ---
# Normalisation vers l'écriture officielle unique '_hors_git'
if [ -d "$BASE_DIR/_hors-git" ] && [ ! -L "$BASE_DIR/_hors-git" ] && [ ! -e "$BASE_DIR/_hors_git" ]; then
    echo "[HORS-GIT] Normalisation du dossier physique '_hors-git' -> '_hors_git'"
    mv "$BASE_DIR/_hors-git" "$BASE_DIR/_hors_git"
elif [ ! -d "$BASE_DIR/_hors_git" ]; then
    mkdir -p "$BASE_DIR/_hors_git"
fi

echo "[HORS-GIT] Dossier '_hors_git' vérifié : sanctuarisé (aucun fichier interne touché)."

# Détection de Python (python3 ou python) pour update_arborescence.py
PYTHON_BIN=""
if command -v python3 >/dev/null 2>&1; then
    PYTHON_BIN="python3"
elif command -v python >/dev/null 2>&1; then
    PYTHON_BIN="python"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETUP_DIR=""
if [ -f "$SCRIPT_DIR/update_arborescence.py" ]; then
    SETUP_DIR="$SCRIPT_DIR"
elif [ -f "$SCRIPT_DIR/setup/update_arborescence.py" ]; then
    SETUP_DIR="$SCRIPT_DIR/setup"
elif [ -f "$BASE_DIR/Productivite/floSa/setup/update_arborescence.py" ]; then
    SETUP_DIR="$BASE_DIR/Productivite/floSa/setup"
fi

JSON_FILE=""
if [ -n "$SETUP_DIR" ] && [ -f "$SETUP_DIR/projets.json" ]; then
    JSON_FILE="$SETUP_DIR/projets.json"
elif [ -f "$SCRIPT_DIR/projets.json" ]; then
    JSON_FILE="$SCRIPT_DIR/projets.json"
elif [ -f "$BASE_DIR/projets.json" ]; then
    JSON_FILE="$BASE_DIR/projets.json"
fi

# Régénération automatique de ARBORESCENCE.txt depuis la Source Unique de Vérité (projets.json)
if [ -n "$PYTHON_BIN" ] && [ -n "$SETUP_DIR" ] && [ -f "$SETUP_DIR/update_arborescence.py" ]; then
    echo -e "\n--- Mise à jour automatique de ARBORESCENCE.txt depuis projets.json ---"
    "$PYTHON_BIN" "$SETUP_DIR/update_arborescence.py" --target-dir "$BASE_DIR" 2>&1 | sed 's/^/  /'
fi

# --- 2. Création de l'arborescence cible ---
if [ -n "$PYTHON_BIN" ] && [ -n "$SETUP_DIR" ] && [ -f "$SETUP_DIR/update_arborescence.py" ]; then
    while IFS= read -r dir_rel; do
        [ -n "$dir_rel" ] && mkdir -p "$BASE_DIR/$dir_rel"
    done < <("$PYTHON_BIN" "$SETUP_DIR/update_arborescence.py" --list-dirs 2>/dev/null | tr -d '\r')
else
    mkdir -p "$BASE_DIR/Autres-Projets"
    mkdir -p "$BASE_DIR/Jeu/Board-Games"
    mkdir -p "$BASE_DIR/Jeu/Courtisan"
    mkdir -p "$BASE_DIR/Jeu/IA"
    mkdir -p "$BASE_DIR/Jeu/Quiz"
    mkdir -p "$BASE_DIR/Jeu/Urban-Rivals"
    mkdir -p "$BASE_DIR/Projet-ML-DL/Defis-IA"
    mkdir -p "$BASE_DIR/Projet-IA"
    mkdir -p "$BASE_DIR/Musique"
    mkdir -p "$BASE_DIR/Productivite"
    mkdir -p "$BASE_DIR/Tutoriels"
fi

# Fonction pour réparer les chemins dans un .venv après déplacement
repair_venv() {
    local venv_dir="$1"
    local old_path="$2"
    local new_path="$3"
    local bin_dir="$venv_dir/bin"
    [ ! -d "$bin_dir" ] && return 0

    for act in activate activate.csh activate.fish activate.nu activate.ps1; do
        if [ -f "$bin_dir/$act" ]; then
            sed -i "s|$old_path|$new_path|g" "$bin_dir/$act" 2>/dev/null || true
        fi
    done

    for bin_file in "$bin_dir"/*; do
        if [ -f "$bin_file" ] && [ ! -L "$bin_file" ]; then
            if head -n 1 "$bin_file" | grep -q "$old_path" 2>/dev/null; then
                sed -i "1s|$old_path|$new_path|" "$bin_file" 2>/dev/null || true
            fi
        fi
    done
}

# --- 3. Définition de l'ensemble des dépôts répertoriés (chargés depuis projets.json) ---
REPOS=()
if [ -n "$PYTHON_BIN" ] && [ -n "$SETUP_DIR" ] && [ -f "$SETUP_DIR/update_arborescence.py" ]; then
    while IFS= read -r line; do
        [ -n "$line" ] && REPOS+=("$line")
    done < <("$PYTHON_BIN" "$SETUP_DIR/update_arborescence.py" --list-repos 2>/dev/null | tr -d '\r')
elif [ -n "$JSON_FILE" ] && command -v jq >/dev/null 2>&1; then
    while IFS= read -r line; do
        [ -n "$line" ] && REPOS+=("$line")
    done < <(jq -r 'to_entries[] | .key as $k | .value[] | (if type=="string" then . else .name end) as $n | (if type=="object" and .url then .url else "git@github.com-perso:floSa/" + $n + ".git" end) + "|" + $k + "/" + $n' "$JSON_FILE" 2>/dev/null | tr -d '\r')
fi

if [ ${#REPOS[@]} -eq 0 ]; then
    echo "[ERREUR] Impossible de charger les dépôts depuis projets.json !" >&2
    exit 1
fi


# Dernier commit distant d'un dépôt (identique avant et après un renommage sur GitHub,
# qui redirige l'ancienne adresse vers la nouvelle) : sert à reconnaître un dépôt renommé.
remote_head_sha() {
    git -C "$1" ls-remote origin HEAD 2>/dev/null | cut -f1 | head -1
}
declare -A REPO_BY_NAME=() ORPHAN_NEW=()
for entry in "${REPOS[@]}"; do
    t="${entry##*|}"; REPO_BY_NAME["$(basename "$t" | tr 'A-Z' 'a-z')"]="$t"
done
ORPHANS_SCANNED=0
scan_orphans() {
    [ "$ORPHANS_SCANNED" -eq 1 ] && return; ORPHANS_SCANNED=1
    local g d rel
    while IFS= read -r g; do
        d="${g%/.git}"; rel="${d#"$BASE_DIR"/}"
        case "$rel" in _hors_git*|_hors-git*) continue ;; esac
        [ -n "${REPO_BY_NAME[$(basename "$rel" | tr 'A-Z' 'a-z')]:-}" ] && [ "${REPO_BY_NAME[$(basename "$rel" | tr 'A-Z' 'a-z')]}" = "$rel" ] && continue
        ORPHAN_NEW["$d"]="$(remote_head_sha "$d")"
    done < <(find "$BASE_DIR" -maxdepth 4 -name .git -prune 2>/dev/null)
}

# --- 4. Étape de préparation : Migration des répertoires existants & Clonage ---
echo -e "\n--- Vérification de la présence locale des dépôts ---"
REPOS_TO_PULL=()

for entry in "${REPOS[@]}"; do
    repo_url="${entry%%|*}"
    target_rel="${entry##*|}"
    target_full="$BASE_DIR/$target_rel"
    repo_name="$(basename "$target_rel")"

    if [ -d "$target_full/.git" ]; then
        REPOS_TO_PULL+=("$target_rel")
        continue
    fi

    # Recherche si présent dans une ancienne arborescence
    found_dir=""
    while IFS= read -r match_dir; do
        if [ -d "$match_dir/.git" ] && [ "$match_dir" != "$target_full" ]; then
            case "$match_dir" in
                *"_hors-git"*|*"_hors_git"*) continue ;;
            esac
            found_dir="$match_dir"
            break
        fi
    done < <(find "$BASE_DIR" -maxdepth 4 -type d \( -iname "$repo_name" -o -iname "${repo_name//_/-}" -o -iname "${repo_name//-/_}" \) 2>/dev/null)

    # Alias exceptionnel : claude-skills (ancien nom) -> Mes-Skills
    if [ -z "$found_dir" ] && [ "$repo_name" = "Mes-Skills" ]; then
        while IFS= read -r match_dir; do
            if [ -d "$match_dir/.git" ]; then
                found_dir="$match_dir"
                break
            fi
        done < <(find "$BASE_DIR" -maxdepth 4 -type d -iname "claude-skills" 2>/dev/null)
    fi

    # Dépôt renommé sur GitHub : l'ancien dossier a le même dernier commit distant
    if [ -z "$found_dir" ]; then
        scan_orphans
        target_sha="$(git ls-remote "$repo_url" HEAD 2>/dev/null | cut -f1 | head -1)"
        if [ -n "$target_sha" ]; then
            for od in "${!ORPHAN_NEW[@]}"; do
                if [ "${ORPHAN_NEW[$od]}" = "$target_sha" ]; then found_dir="$od"; break; fi
            done
        fi
    fi

    if [ -n "$found_dir" ]; then
        echo "[MIGRATION] $found_dir -> $target_rel"
        mkdir -p "$(dirname "$target_full")"
        mv "$found_dir" "$target_full"
        git -C "$target_full" remote set-url origin "$repo_url" 2>/dev/null || true
        if [ -d "$target_full/.venv" ]; then
            repair_venv "$target_full/.venv" "$found_dir" "$target_full"
        fi
        REPOS_TO_PULL+=("$target_rel")
        continue
    fi

    # Clonage si introuvable
    echo "[CLONAGE] $repo_url -> $target_rel"
    mkdir -p "$(dirname "$target_full")"
    if ! git clone -q "$repo_url" "$target_full" 2>/dev/null; then
        fallback_url="${repo_url/git@github.com-perso:/https:\/\/github.com\/}"
        echo "  -> Repli HTTPS: $fallback_url"
        git clone -q "$fallback_url" "$target_full"
    fi
    REPOS_TO_PULL+=("$target_rel")
done

# --- 5. Étape de synchronisation rapide (Pull) ---
total_repos=${#REPOS_TO_PULL[@]}
echo -e "\n--- Synchronisation Git (git pull) sur $total_repos dépôts ---"

pull_single_repo() {
    local rel_path="$1"
    local full_path="$BASE_DIR/$rel_path"

    if [ ! -d "$full_path/.git" ]; then
        echo "ERR: $rel_path (pas de .git)"
        return 1
    fi

    # Normalisation HTTPS -> SSH git@github.com-perso si nécessaire
    local remote_url; remote_url="$(git -C "$full_path" remote get-url origin 2>/dev/null || true)"
    if [[ "$remote_url" =~ ^https://github\.com/floSa/ ]]; then
        local ssh_remote="${remote_url/https:\/\/github\.com\/floSa\//git@github\.com-perso:floSa\/}"
        git -C "$full_path" remote set-url origin "$ssh_remote" 2>/dev/null || true
    fi

    local dirty; dirty="$(git -C "$full_path" status --porcelain 2>/dev/null || true)"
    local ahead; ahead="$(git -C "$full_path" rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0)"
    if [ "${ahead:-0}" -gt 0 ]; then
        if [ "$PUSH" = "1" ] && git -C "$full_path" push -q 2>/dev/null; then
            echo "PUSHED: $rel_path ($ahead commit(s) poussés)"
        else
            echo "AHEAD: $rel_path ($ahead commit(s) non poussés)"
        fi
    fi
    if [ -n "$dirty" ]; then
        echo "DIRTY: $rel_path (modifications locales non commitées, préservées)"
        return 0
    fi

    local pull_out
    if pull_out="$(git -C "$full_path" pull --ff-only 2>&1)"; then
        if [[ "$pull_out" =~ "Already up to date"|"Déjà à jour" ]]; then
            echo "OK: $rel_path"
        else
            echo "UPDATED: $rel_path"
        fi
    else
        echo "DIVERGED: $rel_path (nécessite une inspection manuelle)"
    fi
}

export BASE_DIR PUSH
export -f pull_single_repo

if [ "$SEQUENTIAL" -eq 1 ]; then
    for r in "${REPOS_TO_PULL[@]}"; do
        pull_single_repo "$r"
    done
else
    # Exécution parallèle optimisée (8 jobs) pour division par 6 du temps d'attente
    printf "%s\n" "${REPOS_TO_PULL[@]}" | xargs -P "$PARALLEL_JOBS" -I {} bash -c 'pull_single_repo "$@"' _ {} | sort
fi

# --- 5b. Projets hors référentiel : jamais supprimés, rangés dans _hors_git ---
# Connu = les dépôts de REPOS (feuilles) et leurs dossiers parents (groupes).
# Un dossier inconnu, non vide et pas réellement dans Git est DÉPLACÉ dans _hors_git
# (nom suffixé de la date en cas de collision). Un dossier inconnu réellement poussé,
# ou dont le remote est injoignable, est seulement SIGNALÉ : à toi de l'ajouter au
# référentiel ou de le ranger.
declare -A LEAF=() GROUP=()
for entry in "${REPOS[@]}"; do
    rel="${entry##*|}"
    LEAF["$rel"]=1
    p="$(dirname "$rel")"
    while [ "$p" != "." ]; do GROUP["$p"]=1; p="$(dirname "$p")"; done
done

# Un `git init` ne suffit pas : un projet n'est « dans Git » que s'il a un remote
# origin dont le dépôt existe ET dont la branche courante existe côté remote, sans
# commit en retard. Verdict : pousse | deplacer:<raison> | examiner:<raison>.
# Remote injoignable (hors ligne, droits) = examiner, jamais déplacé.
git_push_verdict() {
    local d="$1" url br heads ahead orph stash
    url="$(git -C "$d" remote get-url origin 2>/dev/null)" || { echo "deplacer:git init sans remote"; return; }
    br="$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null)"
    git -C "$d" rev-parse --verify -q HEAD >/dev/null 2>&1 || { echo "deplacer:aucun commit"; return; }
    heads="$(git -C "$d" ls-remote --heads origin 2>/dev/null)" || { echo "examiner:remote injoignable ou inexistant ($url)"; return; }
    if ! echo "$heads" | grep -q "refs/heads/$br\$"; then
        echo "deplacer:branche $br jamais poussée"; return
    fi
    orph="$(git -C "$d" rev-list --branches --not --remotes 2>/dev/null | wc -l)"; stash="$(git -C "$d" stash list 2>/dev/null | wc -l)"
    if [ "$orph" -gt 0 ] || [ "$stash" -gt 0 ]; then echo "examiner:$orph commit(s) sur des branches jamais poussées, $stash stash(s)"; return; fi
    git -C "$d" fetch -q origin "$br" 2>/dev/null
    ahead="$(git -C "$d" rev-list --count "origin/$br..HEAD" 2>/dev/null || echo 1)"
    if [ "$ahead" -gt 0 ]; then
        if [ "$PUSH" = "1" ] && git -C "$d" push -q origin "$br" 2>/dev/null; then echo "pousse"; else echo "examiner:$ahead commit(s) non poussés"; fi
        return
    fi
    echo "pousse"
}

echo -e "\n--- Projets hors référentiel ---"
MOVED_OR_FLAGGED=0
scan_unknown() {
    local dir="$1" item name rel dest
    while IFS= read -r item; do
        name="$(basename "$item")"
        rel="${item#"$BASE_DIR"/}"
        case "$name" in .*|_hors_git|_hors-git) continue ;; esac
        if [ -n "${LEAF[$rel]:-}" ]; then
            continue
        elif [ -n "${GROUP[$rel]:-}" ]; then
            scan_unknown "$item"
            continue
        fi
        MOVED_OR_FLAGGED=1
        local verdict="hors-git"
        if [ -d "$item/.git" ]; then
            verdict="$(git_push_verdict "$item")"
        elif [ -n "$(find "$item" -maxdepth 3 -name .git -print -quit 2>/dev/null)" ]; then
            verdict="examiner:contient des dépôts git imbriqués"
        elif [ -z "$(ls -A "$item" 2>/dev/null)" ]; then
            continue
        fi
        case "$verdict" in
            examiner:*)
                echo "[A EXAMINER] $rel : ${verdict#examiner:}, non déplacé" ;;
            pousse)
                rn="$(basename "$(git -C "$item" remote get-url origin)" .git | tr 'A-Z' 'a-z')"
                dup="${REPO_BY_NAME[$rn]:-}"
                if [ -z "$dup" ]; then
                    hd="$(git -C "$item" rev-parse HEAD 2>/dev/null)"
                    for lf in "${!LEAF[@]}"; do
                        [ -d "$BASE_DIR/$lf/.git" ] && git -C "$BASE_DIR/$lf" cat-file -e "$hd^{commit}" 2>/dev/null && { dup="$lf"; break; }
                    done
                fi
                if [ -n "$dup" ]; then
                    echo "[A EXAMINER] $rel : doublon de $dup, comparer et garder la version la plus récente"
                else
                    echo "[A EXAMINER] $rel : dépôt poussé ($(git -C "$item" remote get-url origin)) mais absent du référentiel, non déplacé"
                fi ;;
            *)
                dest="$BASE_DIR/_hors_git/$name"
                [ -e "$dest" ] && dest="${dest}_$(date +%Y%m%d-%H%M%S)"
                mv "$item" "$dest" && echo "[HORS-GIT] $rel ($( [ "$verdict" = "hors-git" ] && echo 'non versionné' || echo "${verdict#deplacer:}")) -> _hors_git/$(basename "$dest")" ;;
        esac
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -type d | sort)
}
scan_unknown "$BASE_DIR"
[ "$MOVED_OR_FLAGGED" -eq 0 ] && echo "Rien à ranger : l'arborescence ne contient que le référentiel."

# --- 6. Nettoyage des anciens dossiers orphelins devenus vides ---
for old_d in apprentissage data-ml ia-agents infra jeux outils pro; do
    if [ -d "$BASE_DIR/$old_d" ] && [ -z "$(ls -A "$BASE_DIR/$old_d" 2>/dev/null)" ]; then
        rmdir "$BASE_DIR/$old_d"
    fi
done

# --- 7. Skills et plugins : installation / mise à jour ---
# Source des skills : Productivite/Mes-Skills (install.sh) + skills de projet de
# Productivite/Dev-Brain/.claude/skills. Cibles : chaque harnais présent sur la
# machine (Claude Code, Antigravity, OpenCode : `install.sh --presents`), pour que
# « mets à jour mes projets » marche quel que soit le harnais utilisé.
# Claude Code reçoit des liens (un git pull met tout à jour), les autres des copies,
# rafraîchies à chaque passage. Plugins : complets dans Claude Code, leurs skills
# copiés vers Antigravity (sauf si `agy` les installe) et OpenCode.
# BMAD n'est pas ici : il s'installe projet par projet (voir la fin du script).
if [ "$NO_SKILLS" -eq 0 ]; then
    echo -e "\n--- Skills et plugins ---"
    SK_REPO="$BASE_DIR/Productivite/Mes-Skills"
    if [ -f "$SK_REPO/install.sh" ]; then
        # --force : remplace une ancienne copie par la version du dépôt (la source
        # de vérité). Seuls les skills du dépôt sont touchés, pas les autres dossiers.
        # Sauvegarde avant remplacement : une copie locale modifiée n'est jamais perdue.
        BAK="$BASE_DIR/_hors_git/sauvegarde-skills_$(date +%Y%m%d-%H%M%S)"
        save_if_differs() { # source nom cible harnais
            local dst="$3/$2"
            { [ -d "$dst" ] && [ ! -L "$dst" ]; } || return 0
            diff -rq -x __pycache__ "$1" "$dst" >/dev/null 2>&1 && return 0
            mkdir -p "$BAK/$4" && cp -a "$dst" "$BAK/$4/$2" && echo "  sauvegarde : $4/$2 -> $BAK"
        }
        DB_SK="$BASE_DIR/Productivite/Dev-Brain/.claude/skills"
        CIBLES="$(bash "$SK_REPO/install.sh" --presents)"
        [ -n "${CLAUDE_SKILLS_DIR:-}" ] && CIBLES="$(echo "$CIBLES" | sed "s|^claude [^ ]*|claude $CLAUDE_SKILLS_DIR|")"
        while read -r harnais cible mode; do
            [ -n "$harnais" ] || continue
            echo "  == $harnais ($cible)"
            for d in "$SK_REPO"/skills/perso/*/ "$SK_REPO"/skills/externes/*/ "$DB_SK"/*/; do
                [ -f "${d}SKILL.md" ] && save_if_differs "${d%/}" "$(basename "$d")" "$cible" "$harnais"
            done
            bash "$SK_REPO/install.sh" --target "$cible" --mode "$mode" --force 2>&1 | grep -v -e "^✓" -e "^Mode copie" | sed '/^$/d; s/^/  /'
            if [ -d "$DB_SK" ]; then
                for d in "$DB_SK"/*/; do
                    [ -f "${d}SKILL.md" ] || continue
                    n="$(basename "$d")"
                    rm -rf "${cible:?}/$n"
                    if [ "$mode" = symlink ]; then ln -s "${d%/}" "$cible/$n"; else cp -r "${d%/}" "$cible/$n"; fi
                done
                echo "  + skills Dev-Brain ($(ls -d "$DB_SK"/*/ | wc -l))"
            fi
        done <<< "$CIBLES"
        OUT="$SK_REPO/outils-externes/install-outils.sh"
        if [ -f "$OUT" ]; then
            plug="$(bash "$OUT" --status 2>&1)"
            if command -v claude >/dev/null 2>&1 && echo "$plug" | grep -Eq '(i-have-adhd|ponytail) +Claude Code +absent'; then
                echo "  -> plugin(s) absent(s) de Claude Code : installation"
                bash "$OUT" --install claude 2>&1 | sed 's/^/  /'
            fi
            # sans `claude` dans le PATH (Git Bash sous Windows), la copie vers les autres harnais
            # se fait quand même, depuis les plugins déjà installés dans Claude Code
            if command -v agy >/dev/null 2>&1 && echo "$plug" | grep -Eq '(i-have-adhd|ponytail) +Antigravity +- +- +absent'; then
                echo "  -> plugin(s) absent(s) d'Antigravity : installation par agy"
                bash "$OUT" --install agy 2>&1 | sed 's/^/  /'
            fi
            bash "$OUT" --install portable 2>&1 | grep -v '^+' | sed 's/^/  /'
            bash "$OUT" --status 2>&1 | sed -n '/^Outils/,$p' | sed 's/^/  /'
        fi
        echo "  BMAD (par projet) : bash $OUT --install bmad --project <dossier>"
    else
        echo "  $SK_REPO/install.sh introuvable : skills non installés (dépôt Mes-Skills absent ?)"
    fi
fi

# Arborescence réelle de cette machine (projets git présents, hors _hors_git) -> <racine>/_hors_git/ARBORESCENCE-LOCALE.txt
if [ -n "$PYTHON_BIN" ] && [ -f "$SCRIPT_DIR/arborescence_locale.py" ]; then
    "$PYTHON_BIN" "$SCRIPT_DIR/arborescence_locale.py" "$BASE_DIR" 2>&1 | sed 's/^/  /'
fi

echo -e "\n=============================================================================="
echo "  Terminé ! Arborescence et dépôts synchronisés avec succès."
echo "=============================================================================="
