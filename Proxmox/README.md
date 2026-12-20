# Maintenance Proxmox 0.4.0 — version expérimentale

[Script autonome](maintenance.sh) · [Retour au dépôt](../README.md)

Les exemples partent du dossier `Proxmox/`. Depuis la racine du dépôt, utiliser `bash Proxmox/maintenance.sh`.

Depuis une copie vérifiée, lancer **`./maintenance.sh`** ou **`bash maintenance.sh`**. Un seul fichier suffit. Sur un terminal Bash, le diagnostic ouvre le menu de l’hôte Proxmox VE ou celui du CT LXC ou de la VM Debian/Ubuntu. Pas besoin de `dialog` ni de `whiptail`.

**Diagnostic seul :** `./maintenance.sh check`, ou `./maintenance.sh check --json` pour un agent. Sans argument, le script s’arrête aussi au bilan si un flux est redirigé, si la machine n’est pas reconnue ou si le shell n’est pas Bash. Le menu explicite `./maintenance.sh menu` exige un terminal sur les trois flux et refuse `--yes` et `--json`.

Le diagnostic affiche le rôle de la machine, le disque, les outils installés et les services vus par systemd. Il ne contacte ni Docker ni GitHub, ne modifie rien et n’exige pas Python. Un client Docker présent ne garantit pas un moteur actif, ni un moteur actif des conteneurs sains. Les couleurs sont réservées au terminal (`--no-color` ou `NO_COLOR=1` pour les désactiver). Avec BusyBox ash et `pipefail`, seul le diagnostic est visé : `busybox ash maintenance.sh check`.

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

## Un menu adapté à la machine

**Plein écran.** Sélectionner une ligne avec **↑ ↓** ou sa touche, puis valider avec **Entrée**. Au départ, **Quitter** est sélectionné. **D** actualise le diagnostic ; **Entrée** revient au menu. **Q** quitte immédiatement. Les choix ne sont pas des confirmations.

**Menu texte.** Avec `./maintenance.sh menu --no-color`, saisir une touche affichée ou **Q**, puis **Entrée**. **Entrée** seule quitte. Les flèches et **D** sont réservés au plein écran. Même repli avec `NO_COLOR=1`, un `TERM` absent, `dumb` ou `unknown`, si `stty` est indisponible ou si la taille annoncée est inférieure à 72 colonnes ou 22 lignes. Sur PVE, pour personnaliser sans écran interactif, utiliser les options individuelles ci-dessous.

### Dans un CT LXC ou une VM Debian/Ubuntu

Le menu agit **uniquement dans cet invité**. Pas de configuration de l’hôte, de recherche d’autres invités ni de redémarrage demandé. Les touches disponibles dépendent des outils détectés et des droits. En cas de doute sur une alerte, commencer par `./maintenance.sh check` ou **D** en plein écran.

| Touche | Résultat |
| --- | --- |
| **1 · Simuler APT** | Voir les mises à jour selon les index locaux, sans les actualiser. Un bilan vide ne garantit pas des index récents. |
| **2 · Vérifier les locales** | Comparer les réglages système, la session et les locales disponibles, sans rien générer. |
| **3 · Aperçu cron** | Saisir une heure locale `HH:MM` pour voir la ligne de simulation quotidienne. Entrée vide annule. Aucun planning installé. |
| **M · Mettre à jour** | En root : vérifier la simulation, les sauvegardes et la fenêtre de maintenance. Un plan bloqué arrête l’opération. Après `OUI`, APT actualise les index, recalcule le plan et applique uniquement si les contrôles passent. La liste peut changer et des services peuvent redémarrer. |
| **L · Générer les locales** | En root, si des locales système manquent et que les outils sont présents. Vérifier les noms avant de taper `OUI`. Un écart SSH seul ne propose pas cette correction. |
| **4 · Aide** / **0 · Quitter** | Retrouver les commandes locales ou quitter sans modification. |

**M** et **L** exigent aussi `flock`. Le choix d’une ligne n’autorise aucune écriture. **Entrée** à la demande de confirmation annule. La commande directe `upgrade --apply` n’affiche pas le premier aperçu : lancer `upgrade --plan` séparément si nécessaire.

## Après installation de l’hôte

Une fois le compte d’administration sécurisé, **avant de créer ou restaurer le premier invité**, ouvrir `./maintenance.sh` ou `./maintenance.sh menu` en root sur un nœud physique Proxmox VE 9 / Debian 13 autonome.

| Choix | Résultat |
| --- | --- |
| **1 · Homelab** | Pour un nœud qui restera seul : dépôts et index APT, mise à niveau de PVE, masquage du rappel web sans clé, désactivation de HA et Corosync au prochain démarrage, redémarrage dans une minute si nécessaire. Avec un abonnement actif, le script sélectionne Enterprise et ne masque pas le rappel web. |
| **2 · Dépôts seuls** | Configurer les sources et actualiser les index, sans mise à niveau, modification du web ou de HA, ni redémarrage. |
| **P · Personnaliser** | Partir des dépôts seuls. **↑ ↓** pour se déplacer, **Espace** pour cocher ou décocher une option, **Entrée** pour voir le plan. **Échap** revient au menu et oublie les cases. Décocher la mise à niveau retire aussi le redémarrage. |
| **3 · Inventaire** | Lister les CT et VM et les motifs d’exclusion, sans y appliquer de mise à jour. |
| **4 · Aide** | Afficher les autres commandes et leurs options. |
| **0 · Quitter** | Quitter sans rien modifier. |

Les choix **1**, **2** et **P** présentent d’abord le plan dans le terminal normal, sans écriture. Vérifier la cible, la sauvegarde et l’accès à une console de secours. Seul `OUI` en majuscules confirme le plan en une fois ; **Entrée annule**. Le script reprend les contrôles sous verrou et refuse si le plan a changé. La liste précise des paquets n’est connue qu’après actualisation des index.

### Sans menu, pour un opérateur ou un agent

```bash
./maintenance.sh post-install --homelab              # Aperçu du choix 1
./maintenance.sh post-install --homelab --yes        # Appliquer le choix 1 sans question
./maintenance.sh post-install                        # Aperçu du choix 2
./maintenance.sh post-install --apply --yes          # Appliquer le choix 2 sans question
```

Choisir **un seul** parcours. Le menu et la commande utilisent les mêmes contrôles et les mêmes opérations. `--homelab --yes` est le raccourci de `--homelab --apply --yes`. Ne pas combiner `--homelab` avec les options individuelles. `--plan --yes` et `--apply` sans `--yes` sont refusés. Pour un agent, ajouter `--json` à la commande, par exemple `./maintenance.sh post-install --homelab --plan --json` (lecture seule). Ni `check`, ni `upgrade`, ni `guests`, ni `schedule` ne lancent la post-installation.

**Ce qui est automatique.** Le script consulte l’état local de l’abonnement : `active` → Enterprise, `notfound` sans clé → No-Subscription (canal de test / hors production). Les autres états nécessitent une vérification manuelle. Il complète les sources Debian Trixie manquantes (base, mises à jour, sécurité), convertit les lignes `.list` reconnues en `.sources` sans effacer les originaux, désactive les entrées incompatibles individuellement et laisse `pve-test` désactivé. Il conserve la version du dépôt Ceph actif (Squid ou Tentacle) en adaptant son canal, sans installer Ceph ni choisir une version à sa place. Les ajouts vont dans `/etc/apt/sources.list.d/proxmox-maintenance.sources` avec les trousseaux déjà installés. Un deuxième passage conforme ne réécrit pas les dépôts ; l’application rafraîchit les index.

**À la carte, sans `--homelab`.** Ajouter les mêmes options au plan et à la commande d’application. Sans option, pas de mise à niveau de paquets, de modification de l’interface ou des services, ni de redémarrage demandé.

| Option réservée à `post-install` | Effet avec `--apply --yes` |
| --- | --- |
| `--upgrade-host` | Après actualisation, simuler `apt-get dist-upgrade --no-remove`. Refuser une suppression ou un paquet retenu. Autoriser les nouvelles dépendances, y compris les noyaux. Contrôler les archives avant dpkg, puis revérifier l’état. Le plan hors ligne ne prédit pas les versions des nouveaux dépôts. Des services peuvent redémarrer. |
| `--hide-nag` | Sans clé seulement : masquer le rappel dans le navigateur de bureau sur une version reconnue de `proxmoxlib.js`. Recharger avec Ctrl+Maj+R. Ni modification de l’abonnement, ni interception mobile, ni hook APT. Une mise à jour du toolkit peut annuler la modification. |
| `--disable-ha` | Pour un nœud destiné à rester seul : désactiver le démarrage de `pve-ha-lrm`, `pve-ha-crm` et `corosync`, sans les arrêter à chaud. Rétablir et vérifier les services avant tout projet de cluster. |
| `--reboot-if-needed` | Avec `--upgrade-host` uniquement : après succès et nouveau contrôle du nœud, demander un redémarrage dans une minute si une image de noyau versionnée a changé ou si `/run/reboot-required` existe. Annuler le délai avec `shutdown -c`. Ne pas démarrer de charge pendant ce délai. |

**Quand s’arrêter.** Pas de cluster, d’invité même arrêté, de ressource HA, de stockage RBD/CephFS, de tâche active autre que la console web ou de source tierce active. Un format, une version, un doublon ou un état incertain peuvent bloquer le traitement. Ne pas contourner ces refus. Cette commande n’est ni une migration de version majeure ni une maintenance quotidienne.

**Reprise.** Prévoir une console de secours et une sauvegarde indépendante. `backup` indique le dossier privé `/var/lib/proxmox-maintenance/post-…` des fichiers concernés (`before/` et `after/`, chemins relatifs à `/etc/apt`, et éventuellement `proxmoxlib.js`). Sur échec d’écriture ou d’actualisation, le script tente de restaurer uniquement les sources qu’il a écrites sans écraser un changement concurrent. Vérifier `restored`, puis les index. Un refus ultérieur de la mise à niveau peut laisser les nouveaux dépôts en place. Les paquets et services ne sont pas annulés automatiquement. Si `post-install.pending` subsiste dans `/var/lib/proxmox-maintenance/`, les écritures `post-install` et `guests` sont bloquées. Vérifier les fichiers, `dpkg --audit`, les journaux APT, les unités et tout redémarrage prévu avant de retirer manuellement ce seul témoin. Refaire le plan.

Fonction inspirée du [PVE Post Install communautaire](https://community-scripts.org/scripts/post-pve-install), réimplémentée localement : aucun script tiers téléchargé ou exécuté, aucune télémétrie ajoutée. Voir aussi les [dépôts et mises à jour recommandés par Proxmox](https://pve.proxmox.com/pve-docs/chapter-sysadmin.html).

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

**La commande `guests` ne crée pas de sauvegarde et ne valide pas la restauration.** Vérifier les exclusions, les données applicatives et la reprise séparément. Sans `--backup`, notamment avec `upgrade` local ou une confirmation manuelle sans `--auto` ni `--yes`, ces contrôles PVE ne sont pas effectués.

**Appliquer.** Prévoir une fenêtre de maintenance : APT peut redémarrer des services. `--plan` simule sur les index locaux, éventuellement périmés. Pour exécuter, remplacer `--plan` par `--apply`, puis confirmer dans le terminal. En JSON ou sans terminal, `--yes` est aussi requis. Le script contrôle `dpkg --audit` et les dépendances APT, actualise les index, refait la simulation et bloque notamment les suppressions, nouvelles installations et lots touchant les locales, Docker, SSH, le noyau ou des bases de données. Le filtre n'est pas exhaustif. Un refus peut donc survenir après actualisation des index. Aucun redémarrage de machine n'est demandé.

**Interpréter le résultat.** `0` : bilan ou succès (lire aussi les alertes et chaque `status`) ; `1` : échec ou état incertain ; `2` : arguments ou confirmation ; `3` : refus. En mode invité, `selected` compte les cibles initiales, pas les succès. Vérifier `reason` : `backup` ou `storage` bloque la cible, `agent_offline` signale un ping QGA en échec. Un PID seul donne `unconfirmed` : vérifier `qm guest exec-status ID PID` puis l'état dans la VM. Ne jamais relancer automatiquement une commande d'état incertain.

**Reprise après interruption.** Avant chaque écriture distante, le nœud crée `/var/lib/proxmox-maintenance/pending` (type, ID, PID ou `-`). Si l'exécution est interrompue, incertaine ou partiellement appliquée, ce témoin bloque les prochains `guests --apply` du nœud (code `3`, erreur `pending`). Les diagnostics restent possibles. Suspendre les plannings concernés, vérifier qu'aucune opération n'est encore en cours, contrôler l'invité, les journaux APT, `dpkg --audit` et l'état du service. Seul l'opérateur retire ce fichier après résolution, avant une nouvelle simulation. Le témoin est local : il ne suit pas une migration.

## Installation facultative

**Migration depuis 0.2.1.** Avant de remplacer la copie installée, examiner et suspendre l'ancien planning. Une ligne PVE `--auto --apply` sans `--backup` sera refusée (code `2`). L'ancien pipeline peut masquer un échec et lancer `self-update` malgré le refus. Prévisualiser le nouveau planning et comparer les lignes avant remplacement manuel. Le script ne migre pas un cron existant.

**Planifier.** `schedule` affiche seulement la ligne cron, en heure locale. Sur PVE, `--auto` est obligatoire. Par défaut le travail futur est une simulation ; `--apply --yes` programme une application. Seul `--install --yes` écrit le planning dans `/etc/cron.d/proxmox-maintenance`, sans remplacer un contenu différent. Pour éviter un nom générique dans le PATH, installer la copie vérifiée avec `install -m 0755 maintenance.sh /usr/local/sbin/proxmox-maintenance.sh` en root, puis exécuter `/usr/local/sbin/proxmox-maintenance.sh`, avec cron actif et `logger`. Après le premier passage, examiner `journalctl -t proxmox-maintenance`. Pour désactiver, vérifier puis retirer uniquement ce fichier cron dédié.

**Mise à jour du script.** `self-update` vérifie `Proxmox/maintenance.sh` et sa signature détachée `Proxmox/maintenance.sh.sig` dans `stunty-net/HUB_Scripts` sur `main` via GitHub Raw. Le script seul ne suffit pas. Il faut une publication signée, HTTPS, `curl` ou GNU Wget, `gpgv` et un trousseau binaire `/etc/proxmox-maintenance.gpg` fourni séparément et limité à la clé approuvée. Ne jamais exécuter directement un téléchargement. `self-update --apply --yes` conserve une copie `.previous`. Avec le nouveau cron, `schedule --with-update` n'autorise ce remplacement qu'après réussite du travail et de `logger`, même si APT est en simulation. Ne pas l'activer avant d'avoir vérifié la chaîne de publication.

**Validation.** Les tests `tests/*.test.sh` s’exécutent avec Bash (outillage de test : BusyBox, Python 3, jq, Perl, dpkg-deb, GnuPG et `script` d’util-linux). Ils simulent PVE, le transport GitHub et les installations APT. Ils utilisent aussi le parseur APT local (`indextargets`) sur des fichiers isolés et des pseudo-terminaux pour les menus hôte, CT et VM. Avant toute exploitation, éprouver `post-install` sur un hôte neuf de recette, puis les opérations invités sur un CT et une VM de test, avant le premier passage planifié.
