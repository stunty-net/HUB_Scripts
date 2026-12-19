# Maintenance Proxmox — version expérimentale

[Script autonome](maintenance.sh) · [Retour au dépôt](../README.md)

Les exemples partent du dossier `Proxmox/`. Depuis la racine du dépôt, utiliser `bash Proxmox/maintenance.sh`.

Depuis une copie vérifiée, `bash maintenance.sh` affiche le rôle de la machine, le disque, les outils installés et les services vus par systemd. Il ne contacte ni Docker ni GitHub, ne modifie rien et n'exige pas Python. Un client Docker présent ne garantit pas un moteur actif, ni un moteur actif des conteneurs sains. Les couleurs sont réservées au terminal (`--no-color` ou `NO_COLOR=1` pour les désactiver). Avec BusyBox ash et `pipefail`, seul le diagnostic est visé : `busybox ash maintenance.sh check`.

```bash
./maintenance.sh --help --json        # Contrat pour un agent
./maintenance.sh upgrade --plan       # Dans un CT/une VM Debian ou Ubuntu

# Sur le nœud Proxmox VE, en root : aucune modification dans ces exemples
./maintenance.sh guests               # Inventaire et motifs d'exclusion
./maintenance.sh guests --include 101,120-130,tag:web --exclude name:db --plan
./maintenance.sh guests --auto --exclude tag:prod --plan --json
./maintenance.sh schedule --auto --at 03:15 --day sun --exclude tag:prod
```

**Choix des cibles.** `guests` ne vise que le nœud local. Les critères séparés par des virgules s'ajoutent (ID, plage inclusive, `name:`, `tag:`, `type:ct`, `type:vm`). L'exclusion l'emporte. `--auto` impose en plus le tag `maint-auto` : il ne déclenche pas l'application. Les tags `no-maint` et `critical`, la protection PVE, la haute disponibilité, les verrous, les modèles et les invités non actifs bloquent la sélection. Limiter les droits de modification des tags. Pour les VM, prévoir QEMU Guest Agent activé **et fonctionnel**. Pas de démarrage, d'accès SSH ni de mise à jour de l'hyperviseur.

**Appliquer.** Vérifier les sauvegardes et prévoir une fenêtre de maintenance : ce script ne valide pas les sauvegardes et APT peut redémarrer des services. `--plan` simule sur les index locaux, éventuellement périmés. Pour exécuter, remplacer `--plan` par `--apply`, puis confirmer dans le terminal. En JSON ou sans terminal, `--yes` est aussi requis. Le script actualise alors les index, refait la simulation et bloque notamment les suppressions, nouvelles installations et lots touchant Docker, SSH, le noyau ou des bases de données. Le filtre n'est pas exhaustif. Un refus peut donc survenir après actualisation des index. Aucun redémarrage de machine n'est demandé. Code `0` : bilan ou succès, `1` : échec ou état incertain (contrôler l'invité avant de réessayer), `2` : arguments ou confirmation, `3` : refus. Lire aussi les alertes et résultats individuels.

**Planifier.** `schedule` affiche seulement la ligne cron, en heure locale. Sur PVE, `--auto` est obligatoire. Par défaut le travail futur est une simulation ; `--apply --yes` programme une application. Seul `--install --yes` écrit le planning dans `/etc/cron.d/proxmox-maintenance`, sans remplacer un contenu différent. Pour éviter un nom générique dans le PATH, installer la copie vérifiée avec `install -m 0755 maintenance.sh /usr/local/sbin/proxmox-maintenance.sh` en root, puis exécuter `/usr/local/sbin/proxmox-maintenance.sh`, avec cron actif et `logger`. Après le premier passage, examiner `journalctl -t proxmox-maintenance`. Pour désactiver, vérifier puis retirer uniquement ce fichier cron dédié.

**Mise à jour du script.** `self-update` vérifie `Proxmox/maintenance.sh` et sa signature détachée `Proxmox/maintenance.sh.sig` dans `stunty-net/HUB_Scripts` sur `main` via GitHub Raw. Le script seul ne suffit pas. Il faut une publication signée, HTTPS, `curl` ou GNU Wget, `gpgv` et un trousseau binaire `/etc/proxmox-maintenance.gpg` fourni séparément et limité à la clé approuvée. Ne jamais exécuter directement un téléchargement. `self-update --apply --yes` conserve une copie `.previous` ; `schedule --with-update` ajoute ce remplacement signé après le passage, même si APT est en simulation. Ne pas l'activer avant d'avoir vérifié la chaîne de publication.

**Validation.** Les tests `tests/*.test.sh` s'exécutent avec Bash (outillage de test : BusyBox, Python 3, jq, Perl, dpkg-deb et GnuPG). Ils simulent PVE, le transport GitHub et les installations APT. Avant une exploitation réelle, tester sur un CT et une VM de recette, puis vérifier un premier passage planifié.
