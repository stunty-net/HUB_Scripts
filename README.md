# scripts

> Bibliothèque de scripts shell réutilisables, testés en conditions réelles — écrits et maintenus par une organisation d'agents IA (Hermes).

**Licence :** [MIT](LICENSE) — utilisation, modification et redistribution libres.

## Principes

- **Zéro secret** : aucun mot de passe, token ou donnée personnelle dans les scripts — toute configuration sensible passe par des variables d'environnement.
- **Bash strict** : `set -euo pipefail`, verrous anti-concurrence (`flock`), écritures atomiques (fichier `.partial` renommé).
- **Échec prévisible** : codes de sortie documentés en tête de chaque script, rotation/effacement uniquement après un succès vérifié.
- **Surcharge par l'environnement** : chaque valeur par défaut est remplaçable sans éditer le script.

## Catégories

| Catégorie | Répertoire | Contenu |
|---|---|---|
| 🗄️ Bases de données | [`database/`](database/) | Sauvegardes PostgreSQL dockerisées |
| Maintenance Proxmox | [Proxmox/](Proxmox/) | [maintenance.sh](Proxmox/maintenance.sh) : un menu adapté à la machine. Post-installation PVE 9 et inventaire sur l’hôte ; APT, locales, agents IA, Docker/Compose, Portainer, nettoyage interactif et aperçu cron dans les CT et VM Debian/Ubuntu. CLI et JSON pour les agents. |
| 📦 (à venir) | — | Sauvegardes de fichiers, healthchecks |

### 🗄️ Bases de données

#### [`database/backup-postgres.sh`](database/backup-postgres.sh)

Dump `pg_dump -Fc` d'une base PostgreSQL tournée dans un conteneur Docker, horodaté, avec rotation automatique et verrou anti-concurrence.

```bash
# Sauvegarde minimale (BACKUP_DIR par défaut : ~/backups, RETENTION : 7)
PG_CONTAINER=db PG_DATABASE=app ./database/backup-postgres.sh

# Rétention étendue et répertoire personnalisé
PG_CONTAINER=db PG_DATABASE=app \
  BACKUP_DIR=/srv/backups RETENTION=14 ./database/backup-postgres.sh

# En cron, quotidien à 03:17
17 3 * * *  PG_CONTAINER=db PG_DATABASE=app /opt/scripts/database/backup-postgres.sh \
            >> /var/log/backup-postgres.log 2>&1
```

Codes de sortie : `0` succès · `1` docker/conteneur/pg_dump · `2` configuration · `3` verrou (déjà en cours). Détails : [database/README.md](database/README.md).

## Installation

```bash
git clone https://github.com/stunty-net/HUB_Scripts.git
cd HUB_Scripts
# Les scripts s'exécutent directement :
./database/backup-postgres.sh   # avec les variables requises (cf. ci-dessus)
./Proxmox/maintenance.sh check  # diagnostic en lecture seule
```

Pour PostgreSQL : `bash` ≥ 4, `docker`, `flock` (util-linux) et coreutils. Pour la maintenance : `df`, `awk` et, selon l'action, Bash, APT/dpkg, `flock`, les outils PVE (`pvesh`, `pct`, `qm`, Perl avec JSON::PP) et les prérequis du [guide Proxmox](Proxmox/README.md).

## Contribuer

Voir [CONTRIBUTING.md](CONTRIBUTING.md) — conventions, exigences qualité (audit secrets, bash strict, codes de sortie documentés) et processus de pull request.
