# Maintenance Proxmox 0.6.0 — version expérimentale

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

**Menu texte.** Avec `./maintenance.sh menu --no-color`, saisir une touche affichée ou **Q**, puis **Entrée**. **Entrée** seule quitte. Les flèches et **D** sont réservés au plein écran. Même repli avec `NO_COLOR=1`, un `TERM` absent, `dumb` ou `unknown`, si `stty` est indisponible ou si la taille annoncée est inférieure à 72 colonnes ou 22 lignes (27 avec le choix 5). Sur PVE, pour personnaliser sans écran interactif, utiliser les options individuelles ci-dessous.

### Dans un CT LXC ou une VM Debian/Ubuntu

Le menu agit **uniquement dans cet invité**. Pas de configuration de l’hôte, de recherche d’autres invités ni de redémarrage demandé. Les touches disponibles dépendent des outils détectés et des droits. En cas de doute sur une alerte, commencer par `./maintenance.sh check` ou **D** en plein écran.

| Touche | Résultat |
| --- | --- |
| **1 · Simuler APT** | Voir les mises à jour selon les index locaux, sans les actualiser. Un bilan vide ne garantit pas des index récents. |
| **2 · Vérifier les locales** | Comparer les réglages système, la session et les locales disponibles, sans rien générer. |
| **3 · Aperçu cron** | Saisir une heure locale `HH:MM` pour voir la ligne de simulation quotidienne. Entrée vide annule. Aucun planning installé. |
| **5 · Agents et bureaux** | Comparer les versions en ligne sans installer. |
| **6 · Docker et Compose** | Vérifier les paquets sur les index APT locaux. |
| **7 · Conteneurs et données** | Examiner les projets, images et volumes sans purge. |
| **8 · Nettoyage Docker** | Estimation ; en root avec `flock`, sélection et confirmation distincte. |
| **9 · Portainer** | Lister les environnements accessibles via HTTPS, sans redéploiement. |
| **M · Mettre à jour** | En root : vérifier la simulation, les sauvegardes et la fenêtre de maintenance. Un plan bloqué arrête l’opération. Après `OUI`, APT actualise les index, recalcule le plan et applique uniquement si les contrôles passent. La liste peut changer et des services peuvent redémarrer. |
| **L · Générer les locales** | En root, si des locales système manquent et que les outils sont présents. Vérifier les noms avant de taper `OUI`. Un écart SSH seul ne propose pas cette correction. |
| **4 · Aide** / **0 · Quitter** | Retrouver les commandes locales ou quitter sans modification. |

**M** et **L** exigent aussi `flock`. Le choix d’une ligne n’autorise aucune écriture. **Entrée** à la demande de confirmation annule. La commande directe `upgrade --apply` n’affiche pas le premier aperçu : lancer `upgrade --plan` séparément si nécessaire.

## Agents CLI, harness et bureaux Linux

`./maintenance.sh agents` repère les outils **du compte courant** sans les lancer. `./maintenance.sh agents --online --json` compare les versions disponibles pour les outils détectés, sans installer. Bash, `jq`, coreutils et, pour le réseau, `curl` avec certificats HTTPS. Lancer depuis le compte de l’utilisateur, pas avec `sudo` pour rechercher ses applications.

- Claude Code, Codex, Gemini CLI, OpenCode, GitHub Copilot CLI, Hermes Agent, OpenClaw, Pi et Aider : recherche dans le PATH, lecture des métadonnées reconnues (npm, environnement Python, répertoires de versions ou version de base de l’installation standard Hermes). Le relais Copilot de VS Code ne suffit pas à prouver l’installation de la CLI.
- VS Code, OpenCode Desktop, Hermes Desktop, Cursor, Windsurf et lanceurs Linux `claude-desktop` / `codex-desktop` : indications tirées de `dpkg`, des fichiers `.desktop` ou d’un exécutable. Une entrée de menu ne garantit pas une installation fonctionnelle ni officielle. Pas d’inventaire des postes distants.
- `--online` consulte des métadonnées publiques de npm, PyPI, GitHub ou Microsoft. Les requêtes révèlent les noms des outils recherchés. `newer_upstream` signale une publication plus récente, pas forcément disponible dans le canal installé. `same` compare des numéros, pas les correctifs locaux. `manual`, `unknown`, `offline`, `unavailable` et `not_detected` ne prouvent pas qu’un logiciel est à jour. Utiliser le canal indiqué et vérifier sa provenance ; aucun agent n’est redémarré.

## Docker, Compose et Portainer

Dans l’invité concerné, avec Bash et `jq`. `check`, `upgrade`, `guests` et cron ne lancent pas ces opérations. Un client installé, un service actif et un conteneur sain sont trois vérifications différentes.

```bash
./maintenance.sh engine --plan         # paquets Docker et Compose, index APT locaux
./maintenance.sh docker                # conteneurs, projets, images et volumes locaux
./maintenance.sh docker --online       # comparer les images aux empreintes de Docker Hub
./maintenance.sh docker --stack all --plan --json
```

**Lecture.** `docker` utilise `curl` sur `/var/run/docker.sock`, jamais un contexte distant ni une clé Portainer. Le socket donne des droits équivalents à root : en cas de refus, ne pas élargir les permissions. Un inventaire incomplet est une erreur, pas une liste vide. Les conteneurs isolés, arrêtés et Portainer sont inclus. Avec `--stack NOM` ou `all`, la liste des conteneurs est filtrée ; les ressources non rattachées restent évaluées sur le moteur entier. `--online` envoie les références compatibles à Docker Hub via Buildx (40 références au maximum). `same` indique une empreinte connue, `different` une différence, pas nécessairement une version plus récente ; `pinned`, `unknown` et `unchecked` ne valent pas « à jour ». Aucun pull pendant le diagnostic.

**À conserver.** Les références des conteneurs arrêtés comptent. Les images avec tag, les volumes portant un label de projet Compose et les objets marqués `maintenance.keep=true` sont protégés. Pour tenir compte d’un usage intermittent, lancer périodiquement `./maintenance.sh docker --remember` en root : cette option seule mémorise les ID d’images et noms de volumes rattachés, dans `/var/lib/proxmox-maintenance-docker/usage.json`. Les bilans protègent tout rattachement observé dans les 90 derniers jours. Si le dossier privé de l’historique existe mais reste inaccessible, le bilan est refusé. Sans relevé, pas d’historique ; une utilisation entre deux relevés peut échapper au bilan. Un volume détaché peut contenir la seule copie d’une base. **Aucune purge dans `docker`**, même avec `--apply`. Le nettoyage est une commande interactive séparée.

**Intervenir volontairement.** Uniquement en root dans un CT ou une VM Debian/Ubuntu, pendant une fenêtre de maintenance, après sauvegarde et essai de restauration. `--backup-confirmed` est une attestation de l’opérateur, pas un contrôle de sauvegarde. Lancer une opération à la fois. Ne pas intervenir depuis un agent hébergé par la stack ou le moteur à redémarrer.

- Pour les paquets, `./maintenance.sh engine --apply --yes --backup-confirmed`. Le moteur peut redémarrer. Cela ne remplace pas les images des conteneurs. Les binaires installés manuellement ne sont pas gérés par APT.
- Pour Compose, fournir **la source de déploiement autorisée**, pas une copie approximative, dans `/etc/proxmox-maintenance/stacks/NOM/compose.yaml`. Fichier régulier et chemin root sans lien ni écriture groupe/autres. Utiliser uniquement des projets locaux de confiance, autonomes, avec toutes leurs dépendances protégées. Le script n’importe pas le fichier `.env` implicite. Ne pas enregistrer de projet administré par Portainer, GitOps ou Swarm, ni une base nécessitant une migration. Vérifier les tags, les volumes, la compatibilité des versions, l’espace du stockage Docker et le plan de retour. Un tag flottant peut changer de majeure.
- `./maintenance.sh docker --stack NOM --apply --yes --backup-confirmed` : contrôler les services déjà actifs, noms d’images et empreintes de configuration, récupérer les images puis appliquer avec Compose moderne (`up --wait`, sans build ni nouveau pull). Une seule instance par service ; pas de profil, build, service arrêté ou protégé. Avant le téléchargement et le redéploiement, puis après, le script compare type, source résolue, destination et mode de lecture des montages. Un volume anonyme ou ambigu bloque l’opération. Il vérifie ensuite les ID d’images. Sans healthcheck, un état « démarré » ne prouve pas que le service répond. Tester l’application.
- `--stack all` traite uniquement les projets `registered` (fichier détecté, validation complète à l’application), en série. `manual`, `protected` et `portainer` sont exclus. Un échec arrête le lot sans annuler les opérations déjà faites : contrôler les services et le champ `verified` avant de reprendre. Les contrôles ne sont pas une transaction ; aucun autre administrateur ne doit changer la configuration ou les images en parallèle.
- Pour le serveur **Portainer CE/EE** déployé par Compose local, sauvegarder `/data`, puis cibler son projet par nom avec `--allow-portainer` en plus. Le montage `/data` est requis. Pour une stack gérée par Portainer, utiliser sa propre source dans Portainer. Un conteneur isolé créé avec `docker run` reste en diagnostic : le script ne devine ni ses secrets ni ses options de démarrage.

## Nettoyage Docker local : estimer avant de choisir

`./maintenance.sh cleanup --plan` (ou `--json`) ne supprime rien. Le bilan joint l’inventaire et les tailles de l’API Docker locale (`system/df`, réponses classiques ou `Items` depuis l’API 1.52). Il soustrait les couches partagées connues et additionne les tailles de volumes mesurées. **Estimation, pas promesse d’espace libre** : le cache de construction, les instantanés et les autres références peuvent modifier le résultat. Une mesure inconnue n’est pas assimilée à zéro. Le calcul peut solliciter le disque.

- Images : uniquement sans tag, sans conteneur même arrêté, sans protection ni usage récent observé.
- Volumes : uniquement pilote local sans options, sans référence ni label de projet Compose, **déjà marqués `maintenance.cleanup=true`**. Réserver ce label aux caches jetables dès leur création. Tous les autres volumes restent exclus. Ne pas recréer un volume pour ajouter ce label. `maintenance.keep=true` et les usages mémorisés restent prioritaires.
- Aucun nettoyage de fichiers hôtes, conteneurs, réseaux, caches de construction, volumes distants ou ressources d’un endpoint Portainer. Le rapport `docker` permet aussi de voir les objets exclus.

Pour intervenir sur un CT ou une VM Debian/Ubuntu, utiliser **8** en root avec `flock`, ou `./maintenance.sh cleanup --interactive` sur un terminal root. Vérifier les usages intermittents et les sauvegardes. Taper les numéros voulus séparés par des virgules ou **Entrée** pour annuler. Relire les identifiants et le total de la sélection, puis recopier la phrase affichée. Pour un volume, elle atteste aussi la sauvegarde et l’essai de restauration. `OUI`, `--yes`, `--apply`, JSON et cron ne permettent pas la suppression.

Chaque cible est contrôlée à nouveau sous verrou, supprimée sans forçage, puis son absence est vérifiée. Le premier écart arrête la suite sans annuler les suppressions précédentes. Ne lancer aucune autre administration en parallèle : Docker ne permet pas de rendre la vérification et la suppression atomiques, notamment si un volume est recréé sous le même nom. Après une erreur, refaire le bilan avant toute reprise.

## Portainer : une stack à la fois

Dans un CT LXC ou une VM Debian/Ubuntu, fournir `PORTAINER_BASE_URL` (origine HTTPS seule, nom DNS ou IPv4, port facultatif) et `PORTAINER_API_KEY` **par l’environnement du processus** depuis un gestionnaire de secrets. Ne pas saisir la clé dans la commande. Utiliser un compte aux droits limités mais ayant une vue complète du projet. Vérifier la cible, la chaîne de confiance système et le nom du certificat ; aucun `.env`, proxy, suivi de redirection ou contournement TLS. Bash, curl ≥ 7.55, jq ≥ 1.6 et `/dev/fd` nécessaires. Pour une cible : plugin Docker Compose v2 avec `config --no-interpolate --no-env-resolution --format json`, utilisé hors moteur. L’application exige aussi root et `flock` sur le poste de maintenance.

```bash
./maintenance.sh portainer --json
./maintenance.sh portainer --endpoint 'Docker local'
./maintenance.sh portainer --endpoint 'Docker local' --stack app --plan
# Après sauvegarde, essai de restauration et accord pour l’interruption :
./maintenance.sh portainer --endpoint 'Docker local' --stack app --apply --backup-confirmed --yes
```

Les listes donnent les noms visibles, **pas** des autorisations de redéploiement. Choisir les noms exacts, jamais `all`. Le plan, implicite, ne fait que des GET et une analyse locale ; il ne prédit pas quelles images changeront. Le profil vérifié vise Portainer 2.39.x et 2.42.x, environnement Docker direct actif par socket Unix standard, Swarm inactif. Utiliser uniquement une stack active gérée dans l’éditeur : `Type=2`, fichier unique `docker-compose.yml`, ni Git, Edge, modèle ni mise à jour automatique. **Vérifier cette provenance avant de confirmer** : l’API traite le fichier téléversé et le texte de l’éditeur avec le même constructeur, sans conserver leur origine distincte. Ne pas confirmer en cas de doute. Ne jamais viser Portainer lui-même, même sous une image renommée.

Le contrôle est volontairement restrictif : `Env` sous forme de liste `name`/`value` lisible, une image littérale par service, un conteneur par service, aucun projet incomplet, arrêté ou en mauvaise santé. Pas de build, profil, réplication explicite ni fichier annexe. Le filtrage préalable refuse aussi des occurrences dans les commentaires (notamment `portainer`, `include`, `extends`, `env_file`, `label_file`, `profiles` et les antislashs). Les données privées restent hors du rapport. Le mode texte énumère les environnements, les stacks ou les services ; `--json` fournit le bilan machine.

Avant écriture, éviter tout changement concurrent : le verrou local ne couvre ni l’interface ni les autres postes. Le script résout à nouveau la cible et compare moteur, conteneurs, montages, état, fichier et variables ; la dernière lecture et l’écriture ne sont pas atomiques. Un seul `PUT /api/stacks/{id}?endpointId={endpoint}` restitue `StackFileContent` et `Env`, avec `Prune:false` et `RepullImageAndRedeploy:true`. Toutes les images peuvent changer. Pas de purge, de nouvelle tentative d’écriture ni de retour arrière automatique.

`0` : liste, plan ou relecture technique vérifiée ; `2` : syntaxe ; `3` : prérequis, contexte ou précontrôle refusé ; `1` : erreur ou résultat non confirmé. Sur 2.39, une réponse de mise à jour encore en attente est un échec. Sur 2.42, attente bornée à 30 lectures de déploiement. La relecture exige une mise à jour plus récente, le même fichier, les mêmes variables et montages, les ID attendus des images sur le moteur, les services attendus en marche et une santé positive si définie. Une santé encore en démarrage, une réponse perdue ou une date inchangée peuvent donc produire un échec **après** écriture. Vérifier dans Portainer avant toute reprise. Même après succès, tester l’application depuis le client et vérifier les données ; conserver les images et sauvegardes nécessaires au retour arrière.

Contrats : [PUT 2.39](https://github.com/portainer/portainer/blob/2.39.0/api/http/handler/stacks/stack_update.go), [PUT 2.42](https://github.com/portainer/portainer/blob/2.42.0/api/http/handler/stacks/stack_update.go), [états de déploiement](https://github.com/portainer/portainer/blob/2.42.0/api/stacks/stackutils/stack_status.go), [constructeur des stacks fichier](https://github.com/portainer/portainer/blob/2.42.0/api/stacks/stackbuilders/compose_file_builder.go), [schéma Portainer](https://github.com/portainer/portainer/blob/2.42.0/api/portainer.go), [Docker Compose config](https://docs.docker.com/reference/cli/docker/compose/config/).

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

**Validation.** Les tests `tests/*.test.sh` s’exécutent avec Bash (outillage de test : BusyBox, Python 3, jq, Perl, dpkg-deb, GnuPG et `script` d’util-linux). Ils simulent PVE, les registres de versions, le transport GitHub, le moteur Docker, les redéploiements Compose et les installations APT. Ils utilisent aussi le parseur APT local (`indextargets`) sur des fichiers isolés et des pseudo-terminaux pour les menus hôte, CT et VM. Avant toute exploitation, éprouver `post-install` sur un hôte neuf de recette, puis les opérations invités sur un CT et une VM de test, avant le premier passage planifié. Pour Docker, utiliser un moteur de recette avec données jetables : essayer un changement de tag, contrôler la persistance de `/data`, puis tester un échec du contrôle de santé et la restauration.
