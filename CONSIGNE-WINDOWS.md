# Mise à jour sur la machine Windows (complète CONSIGNE.md)

Dire à Claude Code : « Mets-moi à jour mes projets en suivant CONSIGNE.md et CONSIGNE-WINDOWS.md du repo floSa. »

Racine : le dossier qui contient `Productivite\floSa` (deux niveaux au-dessus de floSa), quel que soit son nom ou l'utilisateur Windows.
Shell : Git Bash (le `.ps1` n'est plus maintenu).

## Commandes

```bash
cd <chemin de floSa>            # le dossier courant si on y est déjà
git pull --ff-only
RACINE="$(cd ../.. && pwd)"
bash setup/statut.sh "$RACINE"
bash setup/setup_arborescence.sh "$RACINE" --push
bash setup/statut.sh "$RACINE"
```

Le script crée aussi `ARBORESCENCE-LOCALE.txt` à la racine (projets présents sur cette machine, hors `_hors_git`), comme sur toute machine.

## Règle spécifique à cette machine : Test_music est figé

`_hors_git\Test_music` (remote `floSa/Music-Pacer`) est en cours de travail ici. Il ne doit ni être
déplacé, ni renommé, ni mis à jour (`pull`, `checkout`, restauration), ni commité/poussé automatiquement,
même si `Music-Pacer` apparaît un jour dans `projets.json` (migration du projet ailleurs) :
- ne pas appliquer la règle « doublon d'un projet du référentiel » ;
- ne pas le ranger, le fusionner, ni lancer la règle « faux changement » dessus ;
- s'il y a une divergence ou une migration à traiter, la signaler dans le rapport et attendre ma décision.

## Un seul dossier hors Git : `_hors_git`

`_hors-git` (avec tiret) ne doit pas exister sous Windows : le script ne crée plus d'alias (un lien
impossible devenait une copie de 37 Go). Si `_hors-git` réapparaît, comparer avec `_hors_git`, puis le
supprimer s'il ne contient rien d'unique : c'est un doublon, pas besoin de me demander.
Le dossier `sauvegarde-ancien-hors-git_*` dans `_hors_git` est l'ancienne version, à supprimer quand je le dis.

## Plugins

La commande `claude` n'est pas dans le PATH de Git Bash : le script n'installe pas les plugins dans
Claude Code (vérifier `claude plugin list` depuis PowerShell/Claude Code, ou le noter dans le rapport),
mais il copie quand même leurs skills vers Antigravity et OpenCode depuis les plugins déjà installés.
