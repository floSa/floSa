#!/usr/bin/env python3
"""Écrit <racine>/ARBORESCENCE-LOCALE.txt : les projets git réellement présents sur cette machine
(hors _hors_git, hors dépôts imbriqués et worktrees). Lecture du disque, rien d'autre n'est modifié.
Usage : python3 arborescence_locale.py [RACINE]"""
import os, sys, subprocess
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[3]).resolve()
SKIP = {"_hors_git", "node_modules", ".venv", "venv", "__pycache__"}
repos = []

def walk(d, depth):
    if depth > 5:
        return
    try:
        entries = sorted(os.scandir(d), key=lambda e: e.name.lower())
    except OSError:
        return
    for e in entries:
        if not e.is_dir(follow_symlinks=False) or e.name in SKIP or e.name.startswith("."):
            continue
        if os.path.isdir(os.path.join(e.path, ".git")):
            repos.append(Path(e.path).relative_to(root))   # un dépôt : on ne descend pas dedans
        else:
            walk(e.path, depth + 1)

walk(root, 1)
tree = {}
for r in repos:
    node = tree
    for part in r.parts:
        node = node.setdefault(part, {})

def branche(rel):
    try:
        return subprocess.run(["git", "-C", str(root / rel), "branch", "--show-current"],
                              capture_output=True, text=True).stdout.strip()
    except Exception:
        return ""

lines = [f"{root.name}/   (projets git présents sur cette machine, hors _hors_git)"]
def render(node, prefix, path):
    names = list(node)
    for i, n in enumerate(names):
        last = i == len(names) - 1
        rel = path / n
        suffix = f"   [{branche(rel)}]" if not node[n] else ""
        lines.append(f"{prefix}{'└── ' if last else '├── '}{n}{'/' if node[n] else ''}{suffix}")
        render(node[n], prefix + ("    " if last else "│   "), rel)
render(tree, "", Path("."))
lines.append("")
lines.append(f"{len(repos)} projets. Fichier généré par setup/arborescence_locale.py, ne pas éditer.")
(root / "ARBORESCENCE-LOCALE.txt").write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
print(f"[OK] {root / 'ARBORESCENCE-LOCALE.txt'} : {len(repos)} projets")
