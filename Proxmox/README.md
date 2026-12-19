# Maintenance Proxmox 0.3.0 — version expérimentale

[Script autonome](maintenance.sh) · [Retour au dépôt](../README.md)

Les exemples partent du dossier `Proxmox/`. Depuis la racine du dépôt, utiliser `bash Proxmox/maintenance.sh`.

Depuis une copie vérifiée, `bash maintenance.sh` affiche le rôle de la machine, le disque, les outils installés et les services vus par systemd. Il ne contacte ni Docker ni GitHub, ne modifie rien et n'exige pas Python. Un client Docker présent ne garantit pas un moteur actif, ni un moteur actif des conteneurs sains. Les couleurs sont réservées au terminal (`--no-color` ou `NO_COLOR=1` pour les désactiver). Avec BusyBox ash et `pipefail`, seul le diagnostic est visé : `busybox ash maintenance.sh check`.

```bash
./maintenance.sh --help --json        # Contrat pour un agent
./maintenance.sh locales --check     # Dans la session à examiner
./maintenance.sh upgrade --plan       # Dans un CT/une VM Debian ou Ubuntu

# Sur le nœud Proxmox VE, en root : aucune modification dans ces exemples
./maintenance.sh guests               # Inventaire et motifs d'exclusion
./maintenance.sh guests --include type:ct --locales --json
./maintenance.sh guests --include 101,120-130,tag:web --exclude name:db --plan
./maintenance.sh guests --auto --exclude tag:prod --plan --json
./maintenance.sh guests --auto --backup vault:12 --plan
./maintenance.sh schedule --auto --at 03:15 --day sun --exclude tag:prod
```

## Locales : système ou session SSH ?

`locales --check` compare le système et la session à l'inventaire `locale -a`. Depuis l'hôte, `guests --locales` ne lit que les réglages système des invités ciblés, sans recopier la session de l'hôte.

| Dans le JSON | Comment l'interpréter |
| --- | --- |
| `missing` | Locales demandées par le système mais absentes. Seules ces valeurs peuvent être générées. |
| `session_missing` | Toutes les locales manquantes déclarées dans la session, y compris les valeurs masquées. |
| `session_effective_missing`, `session_effective_invalid` | Problèmes après application des priorités `LC_ALL` → catégorie `LC_*` → `LANG` → `C`. |
| `session_differs` | Écart effectif avec le système. Une préférence différente mais valide n'est pas une panne. |

- Si seule la session pose problème, comparer avec la console puis examiner `SendEnv` et `AcceptEnv`. Le repli proposé (`C.UTF-8` si disponible, sinon `C`) est temporaire. Bash peut déjà avoir émis un avertissement sur stderr avant de lancer le script : lire le JSON sur stdout uniquement.
- Si le système demande une locale manquante, confirmer d'abord la langue souhaitée. Dans un CT ou une VM Debian/Ubuntu, `./maintenance.sh locales --fix` demande confirmation en root. Pour un agent autorisé : `./maintenance.sh locales --fix --yes --json`. Aucune correction à distance ni dans cron.
- Le script n'exécute ni `/etc/locale.conf` ni `/etc/default/locale`, ne les réécrit pas et refuse deux fichiers distincts. Il ne génère que les formes `xx_YY.UTF-8` ou `xxx_YY.UTF-8` reconnues par le paquet `locales`. Il n'installe aucun prérequis.
- Après chaque compilation par `localedef`, il vérifie `locale -a` puis complète `/etc/locale.gen` par remplacement atomique avant de passer à la suivante. Le lot n'est pas atomique : en cas d'échec, comparer `generated`, `missing`, l'inventaire et le fichier avant de reprendre. Ouvrir une nouvelle session pour contrôler le résultat.

## Maintenance des invités

**Choix des cibles.** `guests` ne vise que le nœud local. Les critères séparés par des virgules s'ajoutent (ID, plage inclusive, `name:`, `tag:`, `type:ct`, `type:vm`). L'exclusion l'emporte. `--auto` impose en plus le tag `maint-auto` : il ne déclenche pas l'application. Les tags `no-maint` et `critical`, la protection PVE, la haute disponibilité, les verrous, les modèles et les invités non actifs bloquent la sélection. Limiter les droits de modification des tags. Pour les VM, prévoir QEMU Guest Agent activé **et fonctionnel**. Pas de démarrage, d'accès SSH ni de mise à jour de l'hyperviseur.

**Sauvegardes.** Sur PVE, `guests --apply` exige `--backup STOCKAGE:HEURES` dès qu'on utilise `--auto` ou `--yes`, y compris avec `--include` ou dans cron. Remplacer `vault:12` par le stockage et l'âge maximal choisi (1 à 720 heures, sans valeur implicite). Commencer par `guests --auto --backup vault:12 --plan` pour tester les contrôles sans appliquer.

Avec `--backup`, le script compare une archive récente du bon type et VMID à la configuration courante via `pvesm extractconfig` :

- Même nom et même couple `uid`/`rtime` (identité PVE 9.3). Une date de création seule ne suffit pas. Si ces champs manquent, pas d'application automatisée depuis l'hôte.
- Mêmes volumes, destinations de montage CT et correspondance des disques VM avec les entrées `#qmdump#map` de l'archive. Les montages externes ou exclus et les formats non reconnus peuvent provoquer un refus.
- Stockages de données actifs avec au moins 1 Gio et 10 % libres chacun. Pour PBS, vérification `ok` requise. Une archive fichier non vide et lisible ne vaut pas une vérification d'intégrité.

**Le script ne crée pas de sauvegarde et ne valide pas la restauration.** Vérifier les exclusions, les données applicatives et la reprise séparément. Sans `--backup`, notamment avec `upgrade` local ou une confirmation manuelle sans `--auto` ni `--yes`, ces contrôles PVE ne sont pas effectués.

**Appliquer.** Prévoir une fenêtre de maintenance : APT peut redémarrer des services. `--plan` simule sur les index locaux, éventuellement périmés. Pour exécuter, remplacer `--plan` par `--apply`, puis confirmer dans le terminal. En JSON ou sans terminal, `--yes` est aussi requis. Le script contrôle `dpkg --audit` et les dépendances APT, actualise les index, refait la simulation et bloque notamment les suppressions, nouvelles installations et lots touchant les locales, Docker, SSH, le noyau ou des bases de données. Le filtre n'est pas exhaustif. Un refus peut donc survenir après actualisation des index. Aucun redémarrage de machine n'est demandé.

**Interpréter le résultat.** `0` : bilan ou succès (lire aussi les alertes et chaque `status`) ; `1` : échec ou état incertain ; `2` : arguments ou confirmation ; `3` : refus. En mode invité, `selected` compte les cibles initiales, pas les succès. Vérifier `reason` : `backup` ou `storage` bloque la cible, `agent_offline` signale un ping QGA en échec. Un PID seul donne `unconfirmed` : vérifier `qm guest exec-status ID PID` puis l'état dans la VM. Ne jamais relancer automatiquement une commande d'état incertain.

**Reprise après interruption.** Avant chaque écriture distante, le nœud crée `/var/lib/proxmox-maintenance/pending` (type, ID, PID ou `-`). Si l'exécution est interrompue, incertaine ou partiellement appliquée, ce témoin bloque les prochains `guests --apply` du nœud (code `3`, erreur `pending`). Les diagnostics restent possibles. Suspendre les plannings concernés, vérifier qu'aucune opération n'est encore en cours, contrôler l'invité, les journaux APT, `dpkg --audit` et l'état du service. Seul l'opérateur retire ce fichier après résolution, avant une nouvelle simulation. Le témoin est local : il ne suit pas une migration.

## Installation facultative

**Migration depuis 0.2.1.** Avant de remplacer la copie installée, examiner et suspendre l'ancien planning. Une ligne PVE `--auto --apply` sans `--backup` sera refusée (code `2`). L'ancien pipeline peut masquer un échec et lancer `self-update` malgré le refus. Prévisualiser le nouveau planning et comparer les lignes avant remplacement manuel. Le script ne migre pas un cron existant.

**Planifier.** `schedule` affiche seulement la ligne cron, en heure locale. Sur PVE, `--auto` est obligatoire. Par défaut le travail futur est une simulation ; `--apply --yes` programme une application. Seul `--install --yes` écrit le planning dans `/etc/cron.d/proxmox-maintenance`, sans remplacer un contenu différent. Pour éviter un nom générique dans le PATH, installer la copie vérifiée avec `install -m 0755 maintenance.sh /usr/local/sbin/proxmox-maintenance.sh` en root, puis exécuter `/usr/local/sbin/proxmox-maintenance.sh`, avec cron actif et `logger`. Après le premier passage, examiner `journalctl -t proxmox-maintenance`. Pour désactiver, vérifier puis retirer uniquement ce fichier cron dédié.

**Mise à jour du script.** `self-update` vérifie `Proxmox/maintenance.sh` et sa signature détachée `Proxmox/maintenance.sh.sig` dans `stunty-net/HUB_Scripts` sur `main` via GitHub Raw. Le script seul ne suffit pas. Il faut une publication signée, HTTPS, `curl` ou GNU Wget, `gpgv` et un trousseau binaire `/etc/proxmox-maintenance.gpg` fourni séparément et limité à la clé approuvée. Ne jamais exécuter directement un téléchargement. `self-update --apply --yes` conserve une copie `.previous`. Avec le nouveau cron, `schedule --with-update` n'autorise ce remplacement qu'après réussite du travail et de `logger`, même si APT est en simulation. Ne pas l'activer avant d'avoir vérifié la chaîne de publication.

**Validation.** Les tests `tests/*.test.sh` s'exécutent avec Bash (outillage de test : BusyBox, Python 3, jq, Perl, dpkg-deb et GnuPG). Ils simulent PVE, le transport GitHub et les installations APT. Avant une exploitation réelle, tester sur un CT et une VM de recette, puis vérifier un premier passage planifié.
