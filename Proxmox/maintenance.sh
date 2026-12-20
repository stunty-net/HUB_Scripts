#!/usr/bin/env bash
# maintenance.sh — Bilan Linux, post-installation PVE et maintenance des invités.
# Usage : ./maintenance.sh (menu PVE, CT ou VM) ; check [--json] ; voir --help.
# Diagnostic : Bash 4+ ou BusyBox ash (pipefail), df/awk. Ni réseau ni root requis.
# Maintenance : Bash, APT et dpkg sur Debian/Ubuntu, coreutils, flock. Sur PVE :
# pvesh, pct, qm et Perl/JSON::PP ; pvesm pour --backup ; VM avec QEMU Guest Agent.
# Hôte neuf : PVE 9 / Debian 13, dépôt choisi selon l'abonnement. Aucun SSH.
# Menu : Bash, stty et terminal ANSI, sinon choix texte sur terminal.
# Options : cron/logger avec --install ; gpgv et curl ou GNU wget pour GitHub.
# Locales : Bash, locale ; correction : localedef, données du paquet locales.
# Variables facultatives : NO_COLOR, TERM, LANG et LC_* (diagnostic seulement).
# Sorties : 0 bilan/succès ; 1 erreur d'exécution ; 2 usage ; 3 opération refusée.
# Menu interrompu : 129 HUP, 130 INT, 143 TERM.
set -euo pipefail
VERSION=0.4.0

usage() {
    if [ "$json" = true ]; then
        printf '{"version":"%s","default":"check","commands":' "$VERSION"
        printf '%s' '{"check":[],"menu":[],"upgrade":["--plan","--apply","--yes"],'
        printf '%s' '"post-install":["--plan","--apply","--yes","--homelab","--upgrade-host","--hide-nag","--disable-ha","--reboot-if-needed"],'
        printf '%s' '"locales":["--check","--fix","--yes"],"guests":["--auto","--include","--exclude","--plan","--apply","--yes","--locales","--backup"],'
        printf '%s' '"schedule":["--at","--day","--auto","--include","--exclude","--plan","--apply","--with-update","--install","--yes","--backup"],'
        printf '%s' '"self-update":["--plan","--apply","--yes"]},"global":["--help","--version","--color","--no-color","--json"],'
        printf '%s' '"selectors":"101,120-130,name:db,tag:web,type:ct,type:vm","auto_tag":"maint-auto","deny_tags":["critical","no-maint"],'
        printf '%s' '"rules":["menu: Bash terminal only, PVE host or Debian/Ubuntu CT/VM, automatic with no arguments, never JSON","--apply and --fix require --yes in JSON",'
        printf '%s' '"post-install: standalone empty PVE 9 only, preview by default, --apply requires --yes even on a TTY, --reboot-if-needed requires --upgrade-host, host flags forbidden in cron",'
        printf '%s' '"post-install --homelab: upgrade host, hide notice only without subscription, disable HA on boot, reboot if needed; --yes implies --apply; do not mix with individual options or --plan --yes",'
        printf '%s' '"guests --plan/--apply/--locales requires --include or --auto","--locales is read-only","guests --apply with --auto or --yes requires --backup STORE:HOURS (1-720) and matching uid/rtime","pending blocks guests --apply until manual verification","schedule --at HH:MM is a preview until --install --yes"],'
        printf '%s\n' '"exit_codes":{"0":"ok","1":"failed","2":"usage","3":"refused"}}'
        return
    fi
    cat <<'HELP'
Usage : ./maintenance.sh [commande] [options]

  check                  Bilan local en lecture seule, sans menu ni privilèges.
  menu                   Automatique sans argument sur terminal Bash d’un hôte
                         PVE ou d’un CT/VM Debian ou Ubuntu. Sinon : diagnostic.
                         Plein écran : ↑ ↓ ou raccourci puis Entrée. D : diagnostic.
                         Sur PVE : P pour personnaliser, Espace pour cocher.
                         En texte : choix affiché ou Q puis Entrée pour quitter.
                         Invité : simulation APT, locales, aperçu cron. En root :
                         M pour les mises à jour, L si locales système absentes.
                         Seul OUI confirme une écriture. --no-color : menu texte.
  post-install           Après installation : PVE 9 autonome et vide, en root.
                         Plan par défaut. Dépôts Debian, PVE et Ceph existant selon
                         abonnement ; test désactivé. --apply --yes : sauvegarder,
                         configurer et actualiser les index sans questionnaire.
    --homelab            Les quatre effets ci-dessous, sans toucher au rappel si
                         abonnement actif. Aperçu seul ; --homelab --yes applique
                         sans question. Ne pas combiner avec les options séparées.
    --upgrade-host       Ajouter la mise à niveau PVE sans suppression (hors cron).
    --hide-nag           Masquer le rappel web en absence de clé, sans hook APT.
    --disable-ha         Désactiver HA et Corosync au prochain démarrage.
    --reboot-if-needed   Avec --upgrade-host : redémarrer dans 1 min si nécessaire.
                         Hors Homelab, ces effets sont désactivés par défaut.

  locales [--check]      Comparer système, session (SSH) et locale -a, sans écrire.
  locales --fix          Générer les locales UTF-8 système manquantes, sans changer
                         la langue. CT/VM Debian ou Ubuntu, root, confirmation.
                         --yes obligatoire en JSON ou sans terminal.
  upgrade                Simuler APT localement dans un CT/une VM Debian ou Ubuntu.
  guests                 Inventaire du nœud PVE local seulement (root, pvesh, Perl).
  --locales              Auditer les locales système des invités ciblés, sans SSH.
  --include LISTE        ID, plage, nom, tag, type ; union des critères exacts.
  --exclude LISTE        Prioritaire. Ex. 101,120-130,name:db,tag:prod,type:vm
  --auto                 Seulement le tag maint-auto, en plus des autres filtres.
                         --plan/--apply/--locales exigent --include ou --auto.
                         Jamais de démarrage, SSH, invité HA, verrouillé, protégé,
                         modèle ou tag critical/no-maint. CT : pct ; VM : qm + QGA.
  --plan                 Simulation sans actualiser les index APT.
  --backup STOCKAGE:H    Contrôler archive, identité, volumes, espace PVE (1-720 h).
                         Pour les invités avec --apply et --auto ou --yes (cron inclus).
                         Identité uid/rtime requise (PVE 9.3). Après une interruption,
                         vérifier /var/lib/proxmox-maintenance/pending et l'invité.
                         Un contrôle d'archive ne prouve pas sa restauration.
  --apply                Actualiser, simuler puis appliquer après confirmation.
  --yes                  Confirmer --apply sans saisie (obligatoire en JSON/cron).
                         Sauvegarde préalable indispensable. Aucun reboot des invités.
                         Un paquet sensible bloque le lot, même avec --yes.
                         Bash, APT, dpkg, awk ; application : root et flock.

  schedule --at HH:MM    Aperçu cron local ; simulation par défaut. PVE : --auto.
  --day daily|mon|tue|wed|thu|fri|sat|sun   Heure locale, daily par défaut.
  --apply --yes          Programmer les mises à jour APT plutôt que le bilan.
  --with-update          Mise à jour signée après un passage réussi et journalisé.
  --install --yes        Écrire /etc/cron.d/proxmox-maintenance, sans écrasement.
  self-update            Vérifier GitHub Raw, ajouter --apply --yes pour remplacer.
                         Copie root /usr/local/sbin/proxmox-maintenance.sh, gpgv,
                         clé dédiée /etc/proxmox-maintenance.gpg obtenue séparément.
  --json                 Une réponse machine, sans couleur ni question.
  --color auto|always|never, --no-color   NO_COLOR reste prioritaire.
  -h, --help             Cette aide.    --version   Version du script.

Exemples (sur un hôte Proxmox VE) :
  ./maintenance.sh post-install --homelab --plan
  ./maintenance.sh guests --include type:ct,tag:web --exclude 110-120 --plan
  ./maintenance.sh guests --auto --exclude tag:prod --plan --json
  ./maintenance.sh guests --auto --backup vault:12 --plan
  ./maintenance.sh guests --include type:ct --locales --json
  ./maintenance.sh guests --include 101 --backup vault:12 --apply
  ./maintenance.sh schedule --auto --at 03:15 --day sun --exclude tag:prod

Sorties : 0 bilan/succès (lire les alertes) ; 1 échec ; 2 usage ; 3 refus.
HELP
}

colors() {
    green='' yellow='' red='' blue='' reset=''
    if [ "$json" = false ] && [ -z "${NO_COLOR:-}" ] &&
        { [ "$color" = always ] || { [ "$color" = auto ] && [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && [ "$TERM" != unknown ]; }; }; then
        green=$(printf '\033[32m'); yellow=$(printf '\033[33m'); red=$(printf '\033[31m')
        blue=$(printf '\033[1;36m'); reset=$(printf '\033[0m')
    fi
}

# Les identifiants JSON sont internes. Ne jamais imprimer du texte brut d'un invité.
fail() {
    if [ "$json" = true ]; then
        printf '{"error":"%s","code":%s}\n' "$2" "$1"
    else
        printf '%s[!]%s %s\n' "${red:-}" "${reset:-}" "$3" >&2
    fi
    return "$1"
}

# Le noyau PVE est partagé avec les CT. Ne jamais en déduire le rôle.
detect_role() {
    local base=$1 virt=$2 marker=''
    if [ -r "$base/run/systemd/container" ]; then
        IFS= read -r marker < "$base/run/systemd/container" || :
    fi
    if [ -e "$base/dev/lxc/console" ] || [ -d "$base/dev/.lxc" ]; then
        case $marker in ''|lxc|lxc-libvirt) marker=lxc ;; *) echo ambiguous; return ;; esac
    fi
    if [ "$virt" = lxc-libvirt ]; then virt=lxc; fi
    if [ "$marker" = lxc-libvirt ]; then marker=lxc; fi
    if [ -n "$marker" ]; then
        case $virt in
            unknown|"$marker") virt=$marker ;;
            *) echo ambiguous; return ;;
        esac
    fi
    if [ -d "$base/etc/pve" ] || [ -x "$base/usr/bin/pveversion" ] || [ -x "$base/usr/sbin/pct" ]; then
        if [ -d "$base/etc/pve" ] && [ -x "$base/usr/bin/pveversion" ] && [ "$virt" = none ]; then
            echo pve-host
        else
            echo ambiguous
        fi
        return
    fi
    case $virt in
        lxc|lxc-libvirt) echo lxc ;;
        kvm|qemu|vmware|oracle|microsoft|xen) echo vm ;;
        docker|podman|systemd-nspawn) echo container ;;
        *) echo unknown ;;
    esac
}

detect_os() {
    local file=$1/etc/os-release line id
    [ -r "$file" ] || file=$1/usr/lib/os-release
    if [ -r "$file" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            case $line in
                ID=*)
                    id=${line#ID=}
                    id=${id#\"}; id=${id%\"}
                    id=${id#\'}; id=${id%\'}
                    case $id in
                        ''|*[!a-z0-9._-]*) break ;;
                        *) printf '%s\n' "$id"; return ;;
                    esac ;;
            esac
        done < "$file"
    fi
    echo unknown
}

local_role() {
    local virt
    virt=$(systemd-detect-virt 2>/dev/null) || [ "$virt" = none ] || virt=unknown
    detect_role '' "$virt"
}

# Ne contacter ni socket Docker (activation possible) ni contexte Docker distant.
# « absent » exige une réponse explicite du gestionnaire, pas seulement un échec.
service_state() {
    local info
    info=$(systemctl --no-pager --no-ask-password show "$1.service" -p LoadState -p ActiveState 2>/dev/null) || {
        echo unknown; return
    }
    case $info in *LoadState=not-found*) echo absent; return ;; esac
    case $info in
        *ActiveState=active*) echo active ;; *ActiveState=inactive*) echo inactive ;;
        *ActiveState=failed*) echo failed ;; *ActiveState=activating*) echo activating ;;
        *ActiveState=deactivating*) echo deactivating ;; *ActiveState=reloading*) echo reloading ;;
        *) echo unknown ;;
    esac
}

# Format POSIX sur une ligne par volume. Une mesure impossible n'est pas zéro.
disk_stats() {
    df -Pk "$1" 2>/dev/null | awk 'NR==2 && $4~/^[0-9]+$/ && $5~/^[0-9]+%$/ {
        sub(/%$/, "", $5); print $4, $5; seen=1
    } END { if (!seen) exit 1 }'
}

check_local() {
    local tool found sep='' unit state label tint stats free=null used=null reboot=false alerts='' names='' ssh_state=''
    if stats=$(disk_stats /); then
        free=${stats% *}; used=${stats#* }
        if [ "$used" -ge 90 ] || [ "$free" -lt 1048576 ]; then alerts='disk'; fi
    else
        alerts='disk_unknown'
    fi
    if [ -e /run/reboot-required ]; then reboot=true; alerts="$alerts reboot"; fi
    case $role in unknown|ambiguous) alerts="$alerts role" ;; esac
    if [ "$json" = true ]; then
        printf '{"version":"%s","role":"%s","os":"%s","read_only":true,' "$VERSION" "$role" "$os"
        printf '"root_free_kib":%s,"root_used_pct":%s,"reboot_required":%s,"commands":{' "$free" "$used" "$reboot"
    else
        case $role in
            pve-host) label='hôte Proxmox VE' ;; lxc) label='conteneur LXC' ;; vm) label='machine virtuelle' ;;
            container) label='autre conteneur' ;; ambiguous) label='indices contradictoires' ;; *) label='inconnu' ;;
        esac
        printf '%sProxmox Maintenance %s%s  ·  Diagnostic local en lecture seule\n' "$blue" "$VERSION" "$reset"
        printf 'Système   %s  ·  %s\n' "$os" "$label"
        if [ "$free" = null ]; then printf 'Disque /  mesure indisponible\n'
        else printf 'Disque /  %s %% utilisés  ·  %s Mio disponibles\n' "$used" "$((free / 1024))"; fi
    fi
    for tool in apt-get apk dnf systemctl rc-service docker podman nginx psql mariadb sshd pvesh pct qm; do
        found=false
        if command -v "$tool" >/dev/null 2>&1; then found=true; fi
        if [ "$json" = true ]; then
            printf '%s"%s":%s' "$sep" "$tool" "$found"
            sep=,
        elif [ "$found" = true ]; then
            names="$names $tool"
        fi
    done
    if [ "$json" = true ]; then printf '},"services":{'; else
        printf 'Outils   %s\n\n%sServices%s  ·  selon systemd, sans tester les applications\n' "${names:- non détectés}" "$blue" "$reset"
    fi
    sep=''; names=''
    for unit in docker containerd podman ssh sshd nginx apache2 caddy postgresql mariadb mysql redis-server cron qemu-guest-agent pveproxy pvedaemon; do
        state=$(service_state "$unit")
        # Sur Debian sshd.service est souvent un alias de ssh.service.
        if [ "$unit" = ssh ]; then ssh_state=$state; fi
        if [ "$unit" = sshd ] && [ "$state" = "$ssh_state" ] && [ "$json" = false ]; then continue; fi
        if [ "$state" = failed ]; then alerts="$alerts $unit:failed"; fi
        if [ "$json" = true ]; then
            printf '%s"%s":"%s"' "$sep" "$unit" "$state"; sep=,
        else
            case $state in
                absent|unknown) continue ;; active) tint=$green; label=actif ;;
                failed) tint=$red; label='en échec' ;; inactive) tint=$yellow; label=inactif ;;
                *) tint=$yellow; label=$state ;;
            esac
            printf '  %-20s %s%s%s\n' "$unit" "$tint" "$label" "$reset"; names=shown
        fi
    done
    if [ "$json" = true ]; then printf '},"warnings":['
    elif [ -z "$names" ]; then printf '  Aucun état confirmé. Un client installé ne prouve pas un service actif.\n'; fi
    sep=''
    # Liste exclusivement composée de codes internes et de noms d'unités fixes.
    for tool in $alerts; do
        if [ "$json" = true ]; then printf '%s"%s"' "$sep" "$tool"; sep=,; continue; fi
        case $tool in
            disk) label='Disque / à surveiller. Vérifier df -h / avant toute mise à jour.' ;;
            disk_unknown) label='Espace libre non vérifié.' ;;
            reboot) label='Redémarrage demandé par le système. À prévoir manuellement.' ;;
            role) label='Rôle non confirmé : maintenance désactivée.' ;;
            *:failed) label="Contrôler systemctl status ${tool%:*}." ;;
        esac
        printf '%s[!]%s %s\n' "$yellow" "$reset" "$label"
    done
    if [ "$json" = true ]; then printf ']}\n'
    elif [ "$action" = menu ]; then
        # Réutiliser le bilan, sans relancer df ni systemctl à chaque touche.
        menu_disk='Disque / non mesuré'
        if [ "$free" != null ]; then menu_disk="Disque / : $used % utilisés · $((free / 1024)) Mio libres"; fi
        menu_alerts=$alerts
    else
        printf '\nAucune modification. '
        case $role:$os in
            pve-host:*) printf 'Post-installation et inventaire : %smenu%s (terminal, root). ' "$blue" "$reset" ;;
            lxc:debian|lxc:ubuntu|vm:debian|vm:ubuntu) printf 'Simuler APT : %supgrade --plan%s. ' "$blue" "$reset" ;;
        esac
        printf 'Options : %s--help%s\n' "$blue" "$reset"
    fi
}

# --- Locales : ne jamais exécuter un fichier de configuration ----------------
# Liste fermée des catégories glibc. LANGUAGE est une liste de traductions,
# pas une locale à générer. LC_ALL reste un choix de session, pas de système.
locale_keys() {
    echo 'LANG LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION'
}

locale_config() {
    local file=$1/etc/locale.conf old=$1/etc/default/locale
    if [ -e "$file" ]; then
        [ ! -L "$file" ] || return 1
        if [ -e "$old" ] || [ -L "$old" ]; then [ "$file" -ef "$old" ] || return 1; fi
    elif [ -L "$file" ] || [ -L "$old" ]; then return 1
    elif [ -e "$old" ]; then file=$old
    else return 0; fi
    [ -f "$file" ] && [ -r "$file" ] || return 1
    awk -v keys=" $(locale_keys) " '
        /^[[:space:]]*(#|$)/ {next}
        {
            sub(/^[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); sub(/[[:space:]]+$/, "")
            if (/^LANGUAGE=/) next
            i=index($0,"="); k=substr($0,1,i-1); v=substr($0,i+1)
            if (!i || k !~ /^[A-Z_]+$/ || !index(keys," " k " ") || seen[k]++) exit 1
            if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v=substr(v,2,length(v)-2)
            if (!length(v)) next
            if (length(v)>64 || v !~ /^[A-Za-z][A-Za-z0-9_@.-]*$/) exit 1
            print k "=" v
        }' "$file"
}

locale_inventory() { env -i PATH=/usr/bin:/bin LC_ALL=C locale -a; }

# Normaliser uniquement la désignation du jeu de caractères, pas le territoire
# ni le modificateur. Les valeurs sont déjà réduites à un alphabet sûr.
locale_names() {
    awk '{sub(/\.[Uu][Tt][Ff]-?8@/,".UTF-8@"); sub(/\.[Uu][Tt][Ff]-?8$/,".UTF-8"); print}'
}

missing_locales() {
    printf '%s\n' "$1" | locale_names | awk -F= -v available="$inventory" '
        BEGIN {n=split(available,a,"\n"); for (i=1;i<=n;i++) have[a[i]]=1}
        NF==2 && !have[$2] && !seen[$2]++ {printf "%s%s",sep,$2; sep=","}'
}

# Variables locales partagées avec locales_action ou locale_worker, jamais
# importées depuis une configuration ou un invité.
locale_scan() {
    system_values=''; missing=''; inventory=''; status=unavailable
    inventory=$(locale_inventory 2>/dev/null | locale_names) || return 1
    printf '%s\n' "$inventory" | grep -Fx C >/dev/null || return 1
    if ! system_values=$(locale_config "$1" 2>/dev/null); then
        system_values=''; status=invalid_config
    elif [ -z "$system_values" ]; then status=unconfigured
    else
        missing=$(missing_locales "$system_values") || return 1
        if [ -n "$missing" ]; then status=missing; else status=ok; fi
    fi
}

locale_worker() {
    local status system_values missing inventory
    case $1:$(detect_os '') in lxc:debian|lxc:ubuntu|vm:debian|vm:ubuntu) ;; *) echo 'unsupported -'; return ;; esac
    [ "$(local_role)" = "$1" ] || { echo 'unsupported -'; return; }
    locale_scan '' || { echo 'unavailable -'; return; }
    printf '%s %s\n' "$status" "${missing:--}"
}

# Conserver la session d'origine avant de la comparer aux valeurs du système.
# Les substitutions indirectes ne portent que sur la liste fixe ci-dessus (Bash).
locale_session() {
    local key v values=''
    for key in LC_ALL $(locale_keys); do
        if [ "$key" = LC_ALL ]; then v=$session_all; else v=${!key-}; fi
        case $v in '') continue ;; [!A-Za-z]*|*[!A-Za-z0-9._@-]*) v=- ;; esac
        if [ "${#v}" -gt 64 ]; then v=-; fi
        # Conserver la priorité d'une valeur invalide sans jamais la réafficher.
        values="${values}${values:+
}$key=$v"
        if [ "$v" = - ]; then session_invalid=true; continue; fi
        session_values="${session_values}${session_values:+
}$key=$v"
    done
    if [ -n "${SSH_CONNECTION:-}${SSH_CLIENT:-}${SSH_TTY:-}" ]; then ssh=true; fi
    effective=$(printf '%s\n' "$values" | locale_names | awk -F= -v keys="$(locale_keys)" '
        NF==2 {u[$1]=$2}
        END {n=split(keys,k," "); for (i=2;i<=n;i++) {
            v=u["LC_ALL"]?u["LC_ALL"]:u[k[i]]?u[k[i]]:u["LANG"]
            print k[i] "=" (v?v:"C")
        }}')
    case $effective in *'=-'*) effective_invalid=true ;; esac
    if ! printf '%s\n' "$system_values" : "$effective" | locale_names |
        awk -F= -v keys="$(locale_keys)" '
            /^:$/ {s=1; next}
            NF==2 {v=($2=="POSIX"?"C":$2); if (s) user[$1]=v; else sys[$1]=v}
            END {n=split(keys,k," "); for (i=2;i<=n;i++) {
                a=sys[k[i]]?sys[k[i]]:sys["LANG"]?sys["LANG"]:"C"
                if (user[k[i]]!=a) exit 1
            }}'; then session_differs=true; fi
    effective=$(printf '%s\n' "$effective" | awk -F= '$2!="-"')
}

# Une seule cible confirmée à la fois, sans vider l'archive glibc ni compiler
# les autres entrées en attente. L'environnement ne choisit pas les sources.
compile_locale() {
    env -i PATH=/usr/bin:/bin LC_ALL=C localedef -i "${1%.*}" -f UTF-8 "$1" </dev/null >/dev/null 2>&1
}

# Valider et enregistrer chaque réussite avant de compiler le choix suivant :
# après un échec partiel, locale -a ne signalera plus le premier comme absent.
persist_locale() (
    local file=$1/etc/locale.gen name=$2 tmp before=$system_values
    umask 077
    tmp=$(mktemp -d "${file%/*}/.pm-locales.XXXXXXXX") || return 1
    trap 'rm -rf -- "$tmp"' EXIT
    trusted_path "$file" && cp -p -- "$file" "$tmp/original" || return 1
    if ! awk -v n="$name" '{sub(/\.[Uu][Tt][Ff]-?8$/,".UTF-8",$1)} $1==n && $2=="UTF-8" {seen=1} END{exit !seen}' "$tmp/original"; then
        cp -p -- "$tmp/original" "$tmp/new" && printf '\n%s UTF-8\n' "$name" >> "$tmp/new" || return 1
    fi
    compile_locale "$name" || return 1
    # Un code nul ne prouve pas qu'une locale est devenue disponible.
    locale_scan "$1" && [ "$system_values" = "$before" ] || return 1
    printf '%s\n' "$inventory" | grep -Fx -- "$name" >/dev/null || return 1
    trusted_path "$file" && cmp -s "$file" "$tmp/original" || return 1
    if [ -e "$tmp/new" ]; then mv -Tf -- "$tmp/new" "$file" || return 1; fi
)

fix_locales() {
    local base=$1 gen=$1/etc/locale.gen supported=$1/usr/share/i18n/SUPPORTED name targets answer audit before
    case $role:$os in lxc:debian|lxc:ubuntu|vm:debian|vm:ubuntu) ;; *) status=unsupported; return 3 ;; esac
    case $status in
        ok) if [ -n "$effective_missing" ] || [ "$effective_invalid" = true ]; then status=session_only; return 3; fi; return 0 ;;
        missing) ;; *) return 3 ;;
    esac
    is_root || { status=privileges; return 3; }
    targets=$(printf '%s' "$missing" | tr , ' ') || return 1
    before=$system_values
    if [ -e "$base/etc/locale.conf" ]; then name=$base/etc/locale.conf; else name=$base/etc/default/locale; fi
    if ! trusted_path "$name" || ! trusted_path "$gen" || ! trusted_path "$supported" ||
        ! [ -f "$gen" ] || ! [ -f "$supported" ] || ! command -v localedef >/dev/null; then
        status=prerequisites; return 3
    fi
    for name in $targets; do
        case $name in [a-z][a-z]_[A-Z][A-Z].UTF-8|[a-z][a-z][a-z]_[A-Z][A-Z].UTF-8) ;; *) status=unsupported_locale; return 3 ;; esac
        grep -Fx -- "$name UTF-8" "$supported" >/dev/null || { status=unsupported_locale; return 3; }
    done
    if [ "$yes" != true ]; then
        printf 'Générer %s et compléter /etc/locale.gen sans changer la langue ? Taper OUI : ' "$missing" >&2
        if ! IFS= read -r answer || [ "$answer" != OUI ]; then status=cancelled; return 2; fi
    fi
    lock_run guest || { status=lock; return 3; }
    disk_ok || { status=disk; return 3; }
    if ! audit=$(dpkg --audit 2>&1) || [ -n "$audit" ]; then status=audit; return 3; fi
    if ! locale_scan "$base" || [ "$system_values" != "$before" ] || [ "$status" != missing ] ||
        [ "$(printf '%s' "$missing" | tr , ' ')" != "$targets" ]; then status=changed; return 3; fi
    read_only=false
    for name in $targets; do
        if ! persist_locale "$base" "$name"; then
            locale_scan "$base" || :
            status=generation_failed; return 1
        fi
        generated="${generated}${generated:+,}$name"
    done
    if ! locale_scan "$base" || [ "$system_values" != "$before" ] || [ "$status" != ok ]; then status=generation_failed; return 1; fi
    status=fixed
}

# Les deux sérialiseurs reçoivent uniquement des noms validés, jamais une ligne
# brute de configuration. Ne pas rapporter les adresses de la session SSH.
locale_array() {
    if [ -z "$1" ]; then printf '[]'; else printf '%s\n' "$1" | awk -F, '{gsub(/,/,"\",\"");printf "[\"%s\"]",$0}'; fi
}

locale_object() {
    printf '%s\n' "$1" | awk -F= 'BEGIN{printf "{"} NF==2 {printf "%s\"%s\":\"%s\"",sep,$1,$2;sep=","} END{printf "}"}'
}

locale_label() {
    case $1 in
        ok) echo 'locales système disponibles' ;; missing) echo 'locales système absentes' ;;
        unconfigured) echo 'aucun choix système explicite' ;; invalid_config) echo 'fichiers contradictoires ou configuration non reconnue' ;;
        unavailable) echo 'inventaire locale -a indisponible' ;; session_only) echo 'corriger la session, pas la configuration du système' ;;
        unsupported_locale) echo 'locale non prise en charge : vérifier /usr/share/i18n/SUPPORTED' ;;
        prerequisites) echo 'vérifier le paquet locales, les fichiers et leurs droits' ;;
        changed) echo 'configuration ou inventaire modifié, refaire le contrôle' ;; cancelled) echo 'annulé' ;;
        fixed) echo 'génération vérifiée, langue inchangée' ;;
        generation_failed) echo 'échec, génération possiblement partielle : vérifier locale -a et /etc/locale.gen' ;;
        *) result_label "$1" ;;
    esac
}

locales_action() {
    local status system_values missing inventory rc=0 read_only=true generated='' fallback=C
    local session_values='' session_invalid=false session_missing='' session_differs=false ssh=false
    local effective='' effective_invalid=false effective_missing=''
    if locale_scan "$1"; then
        if printf '%s\n' "$inventory" | grep -Fx C.UTF-8 >/dev/null; then fallback=C.UTF-8; fi
    else status=unavailable; rc=1; fi
    locale_session
    if [ "$rc" = 0 ]; then
        effective_missing=$(missing_locales "$effective")
        if [ "$mode" = fix ]; then
            fix_locales "$1" || rc=$?
            if [ "$read_only" = false ]; then effective_missing=$(missing_locales "$effective"); fi
        fi
        session_missing=$(missing_locales "$session_values")
    fi
    if [ "$json" = true ]; then
        printf '{"version":"%s","role":"%s","os":"%s","status":"%s","read_only":%s,' "$VERSION" "$role" "$os" "$status" "$read_only"
        printf '"system":%s,"session":%s,"ssh":%s,"session_differs":%s,"session_invalid":%s,' \
            "$(locale_object "$system_values")" "$(locale_object "$session_values")" "$ssh" "$session_differs" "$session_invalid"
        printf '"session_effective_missing":%s,"session_effective_invalid":%s,' "$(locale_array "$effective_missing")" "$effective_invalid"
        printf '"missing":%s,"session_missing":%s,"generated":%s,"fallback":"%s","code":%s}\n' \
            "$(locale_array "$missing")" "$(locale_array "$session_missing")" "$(locale_array "$generated")" "$fallback" "$rc"
    else
        printf '%sLocales%s · %s\nSystème : %s\nSession : %s\n' "$blue" "$reset" "$(locale_label "$status")" "${system_values:-—}" "${session_values:-—}"
        if [ -n "$missing" ]; then printf '%sManquantes%s : %s\n' "$yellow" "$reset" "$missing"; fi
        if [ "$status" = missing ]; then printf 'Dans cet invité, après vérification : locales --fix (root).\n'; fi
        if [ -n "$generated" ]; then printf 'Générées : %s\n' "$generated"; fi
        if [ "$ssh" = true ] && [ "$session_differs" = true ]; then printf 'Écart SSH : comparer avec la console et contrôler SendEnv / AcceptEnv.\n'; fi
        if [ "$effective_invalid" = true ] || [ -n "$effective_missing" ]; then
            printf 'Session : %s. Repli temporaire possible : export LC_ALL=%s\n' "${effective_missing:-valeur invalide}" "$fallback"
        elif [ "$session_invalid" = true ] || [ -n "$session_missing" ]; then
            printf 'Valeur de session masquée : %s. Aucune correction système.\n' "${session_missing:-valeur invalide}"
        fi
    fi
    return "$rc"
}

# --- Moteur invité -----------------------------------------------------------
# Ces fonctions sont aussi transmises seules aux invités. Réexaminer l'identité
# *dans* la cible : une VM peut héberger un second PVE, un ID peut être réutilisé.
is_root() { [ "$(id -u)" = 0 ]; }
reboot_flag() { if [ -e /run/reboot-required ]; then echo true; else echo false; fi; }
lock_run() {
    # /run est administré par root. Ne jamais casser un verrou APT/dpkg existant.
    exec 9>>"/run/proxmox-maintenance-$1.lock" || return 1
    flock -n 9
}

disk_ok() {
    local mount stats
    for mount in / /var /usr /boot; do
        [ -d "$mount" ] || continue
        stats=$(disk_stats "$mount") || return 1
        [ "${stats% *}" -ge 1048576 ] || return 1
        df -Pi "$mount" | awk 'NR==2 && $4~/^[0-9]+$/ && $4>=1000 {ok=1} END {exit !ok}' || return 1
    done
}

# LC_ALL=C pour le résumé apt-get. Ne pas deviner sur une sortie tronquée,
# un changement de format ou une installation/suppression inattendue.
parse_plan() {
    awk '
    /^[0-9]+ upgraded, [0-9]+ newly installed, [0-9]+ to remove and [0-9]+ not upgraded\.$/ {
        summaries++; updates=$1; held=$10; if ($3!=0 || $6!=0) bad=1
    }
    /^(Remv|Purg|E:)/ {bad=1}
    /^Inst / {
        if ($2 !~ /^[a-z0-9][a-z0-9+.:-]*$/ || $3 !~ /^\[.+\]$/ || $4 !~ /^\(/) bad=1
        if (++count<=6) sample=sample (sample?",":"") $2
        if ($2 ~ /^(locales|libc-bin|docker|moby-|containerd|runc|podman|cri-o|lxc|linux-|pve-|proxmox|qemu|zfs|ceph|postgresql|mariadb|mysql|redis|valkey|mongodb|nginx|apache2|caddy|traefik|haproxy|openssh|systemd|libsystemd|nftables|iptables|ufw|wireguard|tailscale|cron|postfix|fail2ban|grafana|prometheus|libc6|libssl|grub|initramfs)/) sensitive=$2
    }
    END {
        if (bad || summaries!=1 || count+0!=updates) exit 1
        print (sensitive?"sensitive":count?"planned":"current"), updates, held, (sensitive?sensitive:count?sample:"-")
    }'
}

# Vérifier aussi les archives juste avant dpkg. Si les index changent entre
# simulation et application, refuser un paquet/version absent du plan validé.
apply_plan() {
    local PM_ALLOWED operation=upgrade
    PM_ALLOWED=$(printf '%s\n' "$1" | awk '/^Inst / {sub(/:.*/,"",$2); print $2 "=" substr(($3~/^\(/?$3:$4),2)}') || return 1
    [ -n "$PM_ALLOWED" ] || return 1
    export PM_ALLOWED DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
    shift
    if [ "${1:-}" = dist-upgrade ]; then operation=dist-upgrade; shift; fi
    # shellcheck disable=SC2016 # Le hook est interprété par APT, pas par ce shell.
    apt-get "$@" -y -o Dpkg::Options::=--force-confold -o 'DPkg::Pre-Install-Pkgs::=set -eu
        while IFS= read -r deb; do
            name=$(dpkg-deb -f "$deb" Package)
            ver=$(dpkg-deb -f "$deb" Version)
            printf "%s\n" "$PM_ALLOWED" | grep -Fxq -- "$name=$ver" || exit 1
        done' "$operation" </dev/null >/dev/null 2>&1
}

# Protocole court : état, nombre, retenus, exemple, indicateur de redémarrage.
# Toujours rendre un état explicite : « commande distante terminée » ne veut
# pas dire « paquets à jour ». Aucun journal APT (URL privées) n'est réexpédié.
worker() {
    local expected=$1 mode=$2 audit simulation report
    export LC_ALL=C
    umask 077
    case $expected:$mode in lxc:plan|lxc:apply|vm:plan|vm:apply) ;; *) echo 'unsupported 0 0 - false'; return ;; esac
    case $(detect_os '') in debian|ubuntu) ;; *) echo 'unsupported 0 0 - false'; return ;; esac
    if [ "$(local_role)" != "$expected" ] || ! command -v apt-get >/dev/null 2>&1; then
        echo 'unsupported 0 0 - false'; return
    fi
    if [ "$mode" = apply ]; then
        is_root || { echo 'privileges 0 0 - false'; return; }
        lock_run guest || { echo 'lock 0 0 - false'; return; }
        disk_ok || { echo 'disk 0 0 - false'; return; }
    fi
    if ! audit=$(dpkg --audit 2>&1) || [ -n "$audit" ]; then echo 'audit 0 0 - false'; return; fi
    set -- -o APT::Color=0 -o APT::Get::Upgrade-Allow-New=false -o APT::Get::AutomaticRemove=false \
        -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= --no-remove
    apt-get "$@" -s check </dev/null >/dev/null 2>&1 || { echo 'dependencies 0 0 - false'; return; }
    if [ "$mode" = apply ]; then
        apt-get -o APT::Update::Error-Mode=any -o Acquire::Retries=1 -o Acquire::http::Timeout=30 update </dev/null >/dev/null 2>&1 || {
            echo 'refresh_failed 0 0 - false'; return
        }
        disk_ok || { echo 'disk 0 0 - false'; return; }
    fi
    if ! simulation=$(apt-get "$@" -s upgrade </dev/null 2>/dev/null) ||
        ! report=$(printf '%s\n' "$simulation" | parse_plan); then
        echo 'unsafe_plan 0 0 - false'; return
    fi
    if [ "$mode" = apply ] && [ "${report%% *}" = planned ]; then
        if apply_plan "$simulation" "$@" && audit=$(dpkg --audit 2>&1) && [ -z "$audit" ] &&
            apt-get "$@" -s check </dev/null >/dev/null 2>&1; then
            report="applied ${report#* }"
        else
            report="apply_failed ${report#* }"
        fi
    fi
    printf '%s %s\n' "$report" "$(reboot_flag)"
}

# --- Interface commune : chaque état a un libellé et une gravité explicites. ---
result_label() {
    case $1 in
        planned) echo 'simulation sur index locaux, potentiellement anciens' ;;
        current) echo 'aucune mise à jour applicable selon ces index' ;;
        applied) echo 'mise à jour effectuée' ;;
        sensitive) echo 'lot bloqué : paquet sensible, prévoir une fenêtre manuelle' ;;
        privileges) echo 'droits root nécessaires' ;; lock) echo 'verrou indisponible ou autre exécution en cours' ;;
        disk) echo 'vérifier espace et inodes : 1 Gio et 1 000 inodes libres requis par volume' ;;
        audit) echo 'vérifier dpkg --audit avant de continuer' ;;
        dependencies) echo 'dépendances APT à contrôler : apt-get -s check' ;;
        refresh_failed) echo 'échec de la mise à jour des index APT' ;;
        unsafe_plan) echo 'simulation refusée : contrôler apt-get -s upgrade' ;;
        apply_failed) echo 'état potentiellement partiel : contrôler dpkg --audit et le journal APT' ;;
        unsupported) echo 'CT ou VM Debian/Ubuntu et rôle confirmé requis' ;;
        *) echo 'résultat indéterminé : vérifier dans la cible avant toute relance' ;;
    esac
}

# Champs validés avant affichage, y compris si le canal invité fournit des octets
# arbitraires. Pas de séquence ANSI, de guillemets JSON ou de ligne supplémentaire.
valid_report() {
    [ "${#1}" -le 2048 ] || return 1
    case $mode:${1%% *} in apply:planned|plan:applied|plan:apply_failed) return 1 ;; esac
    case $1 in *[!A-Za-z0-9_.,+:\ -]*) return 1 ;; esac
    printf '%s\n' "$1" | awk '
        /^ | $/ {exit 1}
        ($1=="current" && $2!=0) || ($1~/^(planned|sensitive|applied)$/ && $2==0) {exit 1}
        NF==5 && $1~/^(planned|current|applied|sensitive|privileges|lock|disk|audit|dependencies|refresh_failed|unsafe_plan|apply_failed|unsupported)$/ &&
        $2~/^(0|[1-9][0-9]*)$/ && $3~/^(0|[1-9][0-9]*)$/ && $4~/^[a-z0-9+.,:-]+$/ && $5~/^(true|false)$/ {ok=1}
        END {exit !(NR==1 && ok)}'
}

show_report() {
    local status updates held sample reboot tint=$yellow
    IFS=' ' read -r status updates held sample reboot <<EOF
$1
EOF
    case $status in
        planned|current|applied) tint=$green ;;
        apply_failed|unconfirmed|refresh_failed) tint=$red; outcome=1 ;;
        *) if [ "$outcome" = 0 ]; then outcome=3; fi ;;
    esac
    if [ "$json" = true ]; then
        printf '"status":"%s","updates":%s,"held":%s,"sample":"%s","reboot_required":%s' \
            "$status" "$updates" "$held" "$sample" "$reboot"
    else
        printf '%s%s%s' "$tint" "$(result_label "$status")" "$reset"
        if [ "$updates" != 0 ] || [ "$held" != 0 ]; then printf ' · %s mise(s) à jour, %s retenu(s)' "$updates" "$held"; fi
        if [ "$sample" != - ]; then printf ' · %s' "$sample"; fi
        if [ "$reboot" = true ]; then printf ' · redémarrage à prévoir'; fi
        printf '\n'
    fi
}

confirm_apply() {
    local answer
    if [ "$yes" = true ]; then return 0; fi
    if [ "$json" = true ] || ! [ -t 0 ] || ! [ -t 1 ]; then return 1; fi
    printf '%s[!]%s %s\nSauvegardes vérifiées ? APT peut relancer des services. Taper OUI pour continuer : ' \
        "$yellow" "$reset" "$1" >&2
    IFS= read -r answer && [ "$answer" = OUI ]
}

local_upgrade() {
    local outcome=0 report read_only=true
    if [ "$mode" = apply ]; then
        confirm_apply 'Appliquer les mises à jour dans cet invité ?' || {
            if [ "${action:-}" = menu ]; then echo 'Annulé. Aucune modification.'; return 2; fi
            fail 2 confirmation 'Annulé. Hors terminal : --apply --yes.'; return 2
        }
        read_only=false
    fi
    if ! report=$(worker "$role" "$mode") || ! valid_report "$report"; then report='unconfirmed 0 0 - false'; fi
    if [ "$json" = true ]; then printf '{"read_only":%s,' "$read_only"; fi
    show_report "$report"
    if [ "$json" = true ]; then printf '}\n'; fi
    return "$outcome"
}

# --- PVE : inventaire local, sans accès SSH ni installation dans les invités. ---
# Les sélecteurs sont des données, pas des glob/regex. Refuser toute la liste
# si un terme est vide ou ambigu, en particulier dans une exclusion.
valid_list() {
    case $1 in ''|*[!A-Za-z0-9._,:-]*|,*|*,|*,,*) return 1 ;; esac
    printf '%s\n' "$1" | awk -F, '
        function id(s) {return s~/^[1-9][0-9]+$/ && length(s)>=3 && length(s)<=9}
        length>1024 {exit 1}
        {for (i=1;i<=NF;i++) {
            if (id($i) || $i~/^type:(ct|vm)$/ || $i~/^(name|tag):[a-zA-Z0-9_][a-zA-Z0-9_.-]*$/) continue
            if (split($i,r,"-")!=2 || !id(r[1]) || !id(r[2]) || r[1]+0>r[2]+0) exit 1
        }}'
}

matches() {
    local list=$1 term
    while [ -n "$list" ]; do
        term=${list%%,*}
        case $term in
            type:*) [ "${term#*:}" != "$kind" ] || return 0 ;;
            name:*) [ "${term#*:}" != "$name" ] || return 0 ;;
            tag:*) case ";$tags;" in *";${term#*:};"*) return 0 ;; esac ;;
            *-*) if [ "$id" -ge "${term%-*}" ] && [ "$id" -le "${term#*-}" ]; then return 0; fi ;;
            *) [ "$term" != "$id" ] || return 0 ;;
        esac
        case $list in *,*) list=${list#*,} ;; *) break ;; esac
    done
    return 1
}

pve_get() { timeout 30 pvesh --noproxy get "$@" --output-format json </dev/null 2>/dev/null; }

# JSON::PP fait partie de Perl sur PVE. Aucune analyse de tableaux alignés sur
# des espaces. Un nœud isolé n'a pas d'entrée cluster ; sinon quorum obligatoire.
node_name() {
    local clustered=0
    if [ -e /etc/pve/corosync.conf ]; then clustered=1; fi
    # shellcheck disable=SC2016 # Perl, pas une interpolation shell.
    pve_get /cluster/status | perl -MJSON::PP -e '
        my $a=decode_json(do {local $/; <STDIN>});
        my @nodes=grep { $_->{type} eq "node" } @$a;
        my @local=grep { $_->{local} && $_->{online} } @nodes;
        my @c=grep { $_->{type} eq "cluster" } @$a;
        die unless @local==1 && $local[0]{name}=~/\A[A-Za-z0-9][A-Za-z0-9.-]*\z/;
        die unless @c ? (@c==1 && $c[0]{quorate}) : (@nodes==1 && !$ARGV[0]);
        print $local[0]{name};' "$clustered" 2>/dev/null
}

# Réduire les données de PVE à cinq champs sûrs AVANT de les lire dans Bash.
# Les autres nœuds ne sont jamais candidats, même si leurs tags correspondent.
resources_local() {
    # shellcheck disable=SC2016
    pve_get /cluster/resources --type vm | perl -MJSON::PP -e '
        my $list=decode_json(do {local $/; <STDIN>}); my %seen;
        for my $g (sort {$a->{vmid}<=>$b->{vmid}} @$list) {
            die unless $g->{node} && $g->{type}=~/\A(lxc|qemu)\z/;
            next if $g->{node} ne $ARGV[0];
            my ($id,$name,$tags)=($g->{vmid},$g->{name}//"-",$g->{tags}//"");
            die unless $id=~/\A[1-9][0-9]{2,8}\z/ && !$seen{$id}++;
            die unless $name=~/\A[A-Za-z0-9_.-]+\z/ && $tags=~/\A[a-zA-Z0-9_.;, +-]*\z/;
            $tags=join(";",sort grep {length} split /[;, ]+/,$tags) || "-";
            my $r=$g->{template}?"template":$g->{lock}?"locked":$g->{hastate}?"ha":
                $g->{status} ne "running"?"stopped":"selected";
            print join(" ",$id,($g->{type} eq "lxc"?"ct":"vm"),$name,$tags,$r),"\n";
        }' "$1" 2>/dev/null
}

# Ne jamais afficher la configuration complète (cloud-init, etc.). Comparer la
# révision fournie par PVE, le nom et les tags à la dernière seconde. Le digest
# reste interne. Vérifier également l'état courant, pas seulement le cache RRD.
inspect_guest() {
    local path conf
    case $kind in ct) path=lxc ;; vm) path=qemu ;; *) return 1 ;; esac
    path="/nodes/$node/$path/$id"
    # shellcheck disable=SC2016
    conf=$(pve_get "$path/config" --current 1 | perl -MJSON::PP -e '
        my $c=decode_json(do {local $/; <STDIN>});
        my $name=$c->{$ARGV[2] eq "ct"?"hostname":"name"}//"-";
        my $tags=join(";",sort grep {length} split /[;, ]+/,$c->{tags}//"") || "-";
        die unless $c->{digest}=~/\A[0-9a-f]{40,64}\z/;
        print $c->{protection}?"protected":$c->{lock}?"locked":$c->{template}?"template":
            ($name ne $ARGV[0] || $tags ne $ARGV[1])?"changed":$c->{digest};
        ' -- "$name" "$tags" "$kind" 2>/dev/null) || return 1
    case $conf in protected|locked|template|changed) echo "$conf -"; return ;; esac
    # shellcheck disable=SC2016
    pve_get "$path/status/current" | perl -MJSON::PP -e '
        my $s=decode_json(do {local $/; <STDIN>});
        die unless $s->{vmid}==$ARGV[0] && defined $s->{ha}{managed};
        my $vm=$ARGV[1] eq "vm";
        my $r=$s->{ha}{managed}?"ha":$s->{lock}?"locked":$s->{template}?"template":
            ($s->{status} ne "running" || ($vm && $s->{qmpstatus} ne "running"))?"stopped":
            ($vm && !$s->{agent})?"no_agent":"selected";
        print "$r $ARGV[2]";' "$id" "$kind" "$conf" 2>/dev/null
}

# Les interdictions sont prioritaires. --auto restreint les inclusions, il ne
# les élargit jamais. La sélection seule n'exécute rien dans les invités.
selection() {
    local verified
    if matches tag:no-maint,tag:critical; then echo 'protected -'
    elif matches "$exclude"; then echo 'excluded -'
    elif [ "$auto" = true ] && ! matches tag:maint-auto; then echo 'not_auto -'
    elif [ -n "$include" ] && ! matches "$include"; then echo 'not_included -'
    elif verified=$(inspect_guest); then echo "$verified"
    else echo 'unverified -'; fi
}

# Un outil peut émettre un JSON complet puis échouer. Tester le code de sortie
# séparément : comparer directement "$(commande)" perdrait cette information.
still_selected() {
    local current
    current=$(node_name) && [ "$current" = "$node" ] &&
        current=$(inspect_guest) && [ "$current" = "selected $digest" ]
}

# Pas de fraîcheur imposée arbitrairement. Le paramètre peut aussi être repris
# littéralement dans cron : aucune espace, métasyntaxe, option ou fin de ligne.
valid_backup() {
    case $1 in ''|*[!A-Za-z0-9._:-]*) return 1 ;; esac
    printf '%s\n' "$1" | grep -Exq '[a-zA-Z][a-zA-Z0-9._-]{0,62}:[1-9][0-9]{0,2}' && [ "${1#*:}" -le 720 ]
}

# Ne jamais considérer un VMID seul comme une identité. Une archive de fichiers
# doit être non vide ; sur PBS exiger en plus une vérification réussie.
latest_archive() {
    # shellcheck disable=SC2016
    pve_get "/nodes/$node/storage/${backup%:*}/content" --content backup --vmid "$id" |
        perl -MJSON::PP -MPOSIX=strftime -e '
            my ($store,$hours,$id,$kind)=@ARGV;
            my $a=decode_json(do {local $/; <STDIN>}); my $now=time;
            my ($best,$vol)=(0,""); my $type=$kind eq "ct"?"lxc":"qemu";
            my $ext=$kind eq "ct"?"tar":"vma";
            for my $b (@$a) {
                my ($t,$v)=@$b{qw(ctime volid)};
                next unless $b->{vmid} eq $id && $t=~/\A[1-9]\d{0,10}\z/ && $t>$best && $t<=$now && $now-$t<=$hours*3600;
                my $stamp=strftime("%FT%TZ",gmtime $t);
                if ($v eq "$store:backup/$kind/$id/$stamp") {
                    next unless ($b->{verification}{state}//"") eq "ok";
                } else {
                    my $local=strftime("%Y_%m_%d-%H_%M_%S",localtime $t);
                    next unless $v=~/\A\Q$store\E:backup\/vzdump-$type-$id-$local\.$ext(?:\.(?:zst|gz|lzo))?\z/;
                    next unless ($b->{size}//"")=~/\A[1-9]\d*\z/;
                }
                ($best,$vol)=($t,$v);
            }
            die unless $vol; print $vol;' "${backup%:*}" "${backup#*:}" "$id" "$kind" 2>/dev/null
}

# Réduire les deux configurations en mémoire avant de les comparer. Refuser les
# montages externes et les disques exclus ou non gérés. Ne jamais journaliser la
# configuration d’une VM (elle peut contenir des paramètres cloud-init).
volume_profile() {
    # shellcheck disable=SC2016
    perl -MJSON::PP -e '
        my ($src,$kind,$name,$digest)=@ARGV; my $ct=$kind eq "ct";
        my $c={}; my %map;
        if ($src eq "live") {
            $c=decode_json(do {local $/; <STDIN>}); die unless $c->{digest} eq $digest;
        } else {
            while (<STDIN>) {
                last if /^\[/;
                if (/^#qmdump#map:/) {
                    die unless /^#qmdump#map:([a-z0-9]+):([^:]+):([^:]+):[a-z0-9]+:$/;
                    my ($key,$device,$pool)=($1,$2,$3);
                    die if $ct || exists $map{$key};
                    die unless $device eq ($key eq "tpmstate0"?"drive-tpmstate0-backup":"drive-$key");
                    $map{$key}=$pool; next;
                }
                die if /^lxc\./;
                next unless /^([a-z][a-z0-9_]*):\s*(.*?)\s*$/;
                die if exists $c->{$1}; $c->{$1}=$2;
            }
        }
        die if $name eq "-" || $c->{$ct?"hostname":"name"} ne $name;
        # ctime survit au clonage. Exiger une identité ET le même enregistrement.
        my %meta;
        for (split /,/, $c->{meta}//"") {
            next unless /\A(uid|rtime)=(.*)\z/;
            die if exists $meta{$1}; $meta{$1}=$2;
        }
        die unless ($meta{uid}//"")=~/\A[a-z2-7]{20}\z/ && ($meta{rtime}//"")=~/\A[0-9]{1,15}\z/;
        my (%pools,@volumes);
        for my $k (sort keys %$c) {
            die if $k=~/^(?:dev\d+|virtiofs\d+|args|hostpci\d+|usb\d+|lxc)$/;
            next unless $ct ? $k=~/^(?:rootfs|mp\d+)$/ : $k=~/^(?:(?:scsi|sata|virtio|ide)\d+|efidisk0|tpmstate0)$/;
            my $v=$c->{$k}; next if !$ct && $v=~/(?:^|,)media=cdrom(?:,|$)/;
            die if $k eq "efidisk0" && ($c->{bios}//"") ne "ovmf";
            die if $v=~/(?:^|,)backup=(?!1(?:,|$)|yes(?:,|$)|on(?:,|$)|true(?:,|$))/;
            die if $k=~/^mp/ && $v!~/(?:^|,)backup=(?:1|yes|on|true)(?:,|$)/;
            die unless $v=~/\A(?:file=|volume=)?([A-Za-z][A-Za-z0-9_.-]*):([A-Za-z0-9_.+\/-]+)(?:,|$)/;
            my ($pool,$volume)=($1,$2);
            # Un même volume CT peut avoir changé de destination depuis la sauvegarde.
            if ($k=~/^mp/) {
                my @paths=grep { /^mp=/ } split /,/, $v;
                die unless @paths==1 && $paths[0]=~m{\Amp=/[A-Za-z0-9_./+-]+\z};
                $volume.=";$paths[0]";
            }
            # La configuration seule peut citer un disque absent de la sauvegarde.
            if (!$ct && $src eq "archive") { die unless (delete $map{$k}//"") eq $pool; }
            $pools{$pool}=1; push @volumes,"$k=$pool:$volume";
        }
        die unless @volumes && !%map && (!$ct || $c->{rootfs});
        print join(",",sort keys %pools)," ",$meta{uid},":",$meta{rtime}," ",join(",",@volumes);
    ' "$1" "$kind" "$name" "$digest" 2>/dev/null
}

backup_guard() {
    local archive live saved path
    reason=backup
    case $kind in ct) path=lxc ;; vm) path=qemu ;; *) return 1 ;; esac
    archive=$(latest_archive) || return 1
    live=$(pve_get "/nodes/$node/$path/$id/config" --current 1 | volume_profile live) || return 1
    saved=$(timeout 60 pvesm extractconfig "$archive" </dev/null 2>/dev/null | volume_profile archive) || return 1
    [ -n "$live" ] && [ "$live" = "$saved" ] || return 1
    # La capacité interne de l’invité ne mesure pas celle du stockage sous-jacent.
    reason=storage
    # shellcheck disable=SC2016
    pve_get "/nodes/$node/storage" | perl -MJSON::PP -e '
        my $a=decode_json(do {local $/; <STDIN>});
        for my $pool (split /,/, $ARGV[0]) {
            my @s=grep {$_->{storage} eq $pool} @$a;
            die unless @s==1 && $s[0]{active} eq "1" && $s[0]{enabled} eq "1";
            my ($free,$total)=@{$s[0]}{qw(avail total)};
            die unless $free=~/\A[1-9]\d*\z/ && $total=~/\A[1-9]\d*\z/ &&
                $free<=$total && $free>=1073741824 && $free*10>=$total;
        }' "${live%% *}" 2>/dev/null || return 1
    reason=selected
}

guest_payload() {
    # Liste fermée de fonctions locales : ni source distant ni concaténation
    # de noms/tags dans du code. Rôle et mode sont des arguments positionnels.
    printf '%s\n' 'set -euo pipefail'
    declare -f detect_os detect_role local_role || return 1
    if [ "${mode:-}" = locales ]; then
        declare -f locale_keys locale_config locale_inventory locale_names missing_locales locale_scan locale_worker || return 1
        printf '%s\n' "locale_worker \"\$1\""
        return
    fi
    declare -f disk_stats disk_ok is_root reboot_flag lock_run parse_plan apply_plan worker || return 1
    printf '%s\n' "worker \"\$1\" \"\$2\""
}

run_guest() {
    local expected body
    case $kind in ct) expected=lxc ;; vm) expected=vm ;; *) return 1 ;; esac
    body=$(guest_payload) || return 1
    set -- /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C \
        /bin/bash --noprofile --norc -c "$body" pm "$expected" "$mode"
    if [ "$kind" = ct ]; then
        # Ne pas tuer dpkg sur expiration d'un délai d'attente de l'hôte.
        pct exec "$id" --keep-env 0 -- "$@" </dev/null 2>/dev/null
    else
        # qm peut réussir tout en ne renvoyant qu'un PID. Ne jamais en déduire
        # la fin de l'opération, ni lancer une deuxième fois la même commande.
        # shellcheck disable=SC2016
        timeout 1830 qm guest exec "$id" --synchronous 1 --timeout 1800 -- "$@" </dev/null 2>/dev/null |
            perl -MJSON::PP -e '
                my $r=decode_json(do {local $/; <STDIN>});
                if (!$r->{exited} && ($r->{pid}//"")=~/\A[1-9][0-9]{0,9}\z/) { print "pid $r->{pid}"; exit }
                die unless ($r->{exited}//0) eq "1" && defined($r->{exitcode}) && $r->{exitcode} eq "0" &&
                    !$r->{"out-truncated"} && !$r->{"err-truncated"} && !$r->{signal};
                print $r->{"out-data"};' 2>/dev/null
    fi
}

# Un invité ne peut pas faire passer une réponse APT pour un contrôle de locales.
valid_locale_report() {
    [ "${#1}" -le 1024 ] || return 1
    case $1 in
        'ok -'|'unconfigured -'|'invalid_config -'|'unavailable -'|'unsupported -') return 0 ;;
        *[!A-Za-z0-9._@,\ -]*) return 1 ;;
        'missing '*) printf '%s\n' "${1#* }" | grep -Exq '[A-Za-z][A-Za-z0-9._@-]*(,[A-Za-z][A-Za-z0-9._@-]*)*' ;;
        *) return 1 ;;
    esac
}

show_guest_report() {
    local state=${1%% *} names=${1#* }
    if [ "$mode" != locales ]; then show_report "$1"; return; fi
    case $state in unavailable|unconfirmed) outcome=1 ;; unsupported) if [ "$outcome" = 0 ]; then outcome=3; fi ;; esac
    if [ "$names" = - ]; then names=''; fi
    if [ "$json" = true ]; then printf '"status":"%s","missing":%s' "$state" "$(locale_array "$names")"
    else printf '%s%s\n' "$(locale_label "$state")" "${names:+ : $names}"; fi
}

reason_label() {
    case $1 in
        selected) echo 'retenu' ;; excluded) echo 'exclusion explicite' ;; not_auto) echo 'sans tag maint-auto' ;;
        not_included) echo 'hors sélection' ;; stopped) echo 'non actif' ;; template) echo 'modèle' ;;
        protected) echo 'protection PVE ou tag no-maint/critical' ;; ha) echo 'haute disponibilité' ;;
        locked) echo 'verrou PVE (sauvegarde, migration…)' ;; no_agent) echo 'QEMU Guest Agent non activé' ;;
        changed) echo 'état, configuration ou quorum modifié' ;; unverified) echo 'contrôles PVE incomplets' ;;
        backup) echo 'archive absente, périmée ou couverture non établie' ;;
        storage) echo 'stockage PVE inactif, inconnu ou espace libre insuffisant' ;;
        agent_offline) echo 'QEMU Guest Agent ne répond pas au ping' ;;
        state_unavailable) echo 'écriture du témoin impossible, contrôler /var/lib/proxmox-maintenance' ;;
        halted) echo 'lot interrompu après erreur' ;;
    esac
}

# Le verrou protège un passage. Ce témoin root local au nœud protège aussi le
# suivant si le transport, le processus ou le nœud disparaît pendant l'écriture.
PENDING_DIR=/var/lib/proxmox-maintenance

mark_pending() (
    local tmp dest=$PENDING_DIR/pending
    umask 077
    trusted_path "${PENDING_DIR%/*}" || return 1
    if [ ! -d "$PENDING_DIR" ]; then mkdir -m 0700 -- "$PENDING_DIR" || return 1; fi
    trusted_path "$PENDING_DIR" || return 1
    tmp=$(mktemp "$PENDING_DIR/.pending.XXXXXXXX") || return 1
    trap 'rm -f -- "$tmp"' EXIT
    printf '%s %s %s\n' "$kind" "$id" "${pid:--}" > "$tmp" || return 1
    if [ -z "$pid" ]; then ln -T -- "$tmp" "$dest" || return 1
    else trusted_path "$dest" && mv -Tf -- "$tmp" "$dest" || return 1; fi
)

guests() {
    local node data rows='' id kind name tags reason digest decision report sep='' read_only=true
    local outcome=0 selected=0 ids='' total=0 tint pid
    if [ "$role" != pve-host ] || ! is_root || [ -z "${BASH_VERSION:-}" ]; then
        fail 3 host_required 'Hôte PVE confirmé, Bash et root requis. Aucun invité contacté.'; return 3
    fi
    if [ "$mode" = apply ]; then
        lock_run host || { fail 3 lock 'Autre maintenance en cours ou verrou impossible.'; return 3; }
        if [ -e "$PENDING_DIR/post-install.pending" ] || [ -L "$PENDING_DIR/post-install.pending" ]; then
            fail 3 pending "Post-installation interrompue : vérifier $PENDING_DIR/post-install.pending."; return 3
        fi
        if [ -e "$PENDING_DIR/pending" ] || [ -L "$PENDING_DIR/pending" ]; then
            fail 3 pending "Écriture précédente à vérifier : $PENDING_DIR/pending (type ID PID). Voir le guide avant reprise."; return 3
        fi
        read_only=false
    fi
    node=$(node_name) || { fail 3 quorum 'Vérifier pvesh, nœud local, accès et quorum.'; return 3; }
    data=$(resources_local "$node") || { fail 1 inventory 'Inventaire PVE inexploitable.'; return 1; }
    while read -r id kind name tags reason; do
        [ -n "$id" ] || continue
        total=$((total+1)); digest=-
        if [ "$reason" = selected ]; then
            decision=$(selection); reason=${decision%% *}; digest=${decision#* }
        fi
        if [ "$reason" = selected ]; then selected=$((selected+1)); ids="$ids $kind:$id"; fi
        rows="$rows$id $kind $name $tags $reason $digest
"
    done <<EOF
$data
EOF
    if [ "$mode" = apply ] && [ "$selected" -gt 0 ]; then
        confirm_apply "Nœud $node · appliquer dans :$ids ?" || { fail 2 confirmation 'Annulé. Hors terminal : --apply --yes.'; return 2; }
    fi
    if [ "$json" = true ]; then
        printf '{"node":"%s","mode":"%s","read_only":%s,"selected":%s,"total":%s,"guests":[' "$node" "${mode:-list}" "$read_only" "$selected" "$total"
    else
        printf '%s%s%s · %s/%s invité(s) retenu(s) sur ce nœud\n' "$blue" "$node" "$reset" "$selected" "$total"
    fi
    while read -r id kind name tags reason digest; do
        [ -n "$id" ] || continue
        report=''; tint=$yellow; pid=''
        if [ "$reason" = selected ]; then
            if [ -z "$mode" ]; then tint=$green
            elif [ "$outcome" = 1 ] && [ "$mode" = apply ]; then reason=halted
            elif ! still_selected; then reason=changed
            elif [ -n "$backup" ] && ! backup_guard; then : # motif fourni par le contrôle
            elif [ "$kind" = vm ] && ! timeout 15 qm guest cmd "$id" ping </dev/null >/dev/null 2>&1; then reason=agent_offline
            elif { [ -n "$backup" ] || [ "$kind" = vm ]; } && ! still_selected; then reason=changed
            elif [ "$mode" = apply ] && ! mark_pending 2>/dev/null; then reason=state_unavailable
            else
                report=$(run_guest) || report=''
                if [ "$kind" = vm ] && [ "${report%% *}" = pid ]; then
                    case ${report#* } in ''|*[!0-9]*|0*) ;; *) pid=${report#* } ;; esac
                fi
                if [ "$mode" = locales ]; then valid_locale_report "$report" || report='unconfirmed -'
                else valid_report "$report" || report='unconfirmed 0 0 - false'; fi
                if [ "$mode" = apply ]; then
                    case ${report%% *} in
                        unconfirmed|apply_failed)
                            # Même si l'ajout du PID échoue, garder le témoin initial.
                            if [ -n "$pid" ]; then mark_pending 2>/dev/null || :; fi ;;
                        *) rm -- "$PENDING_DIR/pending" 2>/dev/null || report='unconfirmed 0 0 - false' ;;
                    esac
                fi
            fi
        fi
        case $reason in changed|unverified|backup|storage|agent_offline|state_unavailable) if [ "$outcome" = 0 ]; then outcome=3; fi ;; esac
        if [ "$json" = true ]; then
            printf '%s{"id":%s,"type":"%s","name":"%s","tags":"%s","reason":"%s"' "$sep" "$id" "$kind" "$name" "$tags" "$reason"
            if [ -n "$report" ]; then printf ','; show_guest_report "$report"; fi
            if [ -n "$pid" ]; then printf ',"pid":%s' "$pid"; fi
            printf '}'; sep=,
        else
            printf '  %s %-6s %-18s ' "$kind" "$id" "$name"
            if [ -n "$report" ]; then show_guest_report "$report"; else printf '%s%s%s · %s\n' "$tint" "$(reason_label "$reason")" "$reset" "$tags"; fi
            if [ -n "$pid" ]; then printf '    Ne pas relancer. Vérifier : qm guest exec-status %s %s\n' "$id" "$pid"; fi
        fi
    done <<EOF
$rows
EOF
    if [ "$selected" = 0 ] && [ -n "$mode" ]; then outcome=3; fi
    if [ "$json" = true ]; then printf '],"code":%s}\n' "$outcome"
    elif [ -z "$mode" ]; then printf 'Inventaire seul. Pour simuler : guests --include <ID> --plan\n'
    elif [ "$selected" = 0 ]; then printf 'Aucune cible éligible. Vérifier les filtres et les tags.\n'; fi
    return "$outcome"
}

# --- Première installation d'un nœud autonome. Jamais envoyé aux invités. ---
# Ces chemins sont constants en CLI ; les tests sourcent les fonctions en bac.
POST_ROOT=''

# Le noyau partagé ou la seule présence de pveversion ne suffisent pas.
post_version() {
    local ver package
    ver=$(pveversion 2>/dev/null) || return 1
    case $ver in pve-manager/*/?*) ;; *) return 1 ;; esac
    ver=${ver#pve-manager/}; ver=${ver%%/*}
    printf '%s\n' "$ver" | awk 'NR!=1 || !/^9\.[0-9]+\.[0-9]+$/ {exit 1}' || return 1
    package=$(dpkg-query -W -f='${db:Status-Abbrev}${Version}' proxmox-ve 2>/dev/null) || return 1
    case $package in 'ii 9.'*) ;; *) return 1 ;; esac
    awk -F= '/^VERSION_ID=/{if ($2=="13" || $2=="\"13\"") v++; else exit 1}
        /^VERSION_CODENAME=/{if ($2=="trixie" || $2=="\"trixie\"") c++; else exit 1}
        END {if (v!=1 || c!=1) exit 1}' "$POST_ROOT/etc/os-release" || return 1
    printf '%s\n' "$ver"
}

post_empty() {
    pve_get "$@" | perl -MJSON::PP -e 'my $a=decode_json(do {local $/; <STDIN>});
        die unless ref($a) eq "ARRAY" && !@$a' 2>/dev/null
}

# Refuser même un cluster à un seul membre, même un invité arrêté. Ne jamais
# enregistrer la réponse brute de l'API d'abonnement (clé et ID serveur).
post_context() {
    local host channel
    [ ! -e "$POST_ROOT/etc/pve/corosync.conf" ] && [ ! -L "$POST_ROOT/etc/pve/corosync.conf" ] &&
        [ ! -e "$POST_ROOT/etc/pve/ceph.conf" ] && [ ! -e "$POST_ROOT/etc/ceph/ceph.conf" ] &&
        [ "$(service_state pve-cluster)" = active ] && [ "$(service_state corosync)" = inactive ] || return 1
    # shellcheck disable=SC2016 # Perl, pas une interpolation shell.
    host=$(pve_get /cluster/status | perl -MJSON::PP -e '
        my $a=decode_json(do {local $/; <STDIN>}); my $n=$a->[0];
        die unless @$a==1 && $n->{type} eq "node" && $n->{local} && $n->{online}
          && defined($n->{nodeid}) && $n->{nodeid} eq "0" && $n->{name}=~/\A[A-Za-z0-9][A-Za-z0-9.-]*\z/;
        print $n->{name}' 2>/dev/null) || return 1
    post_empty /cluster/resources --type vm && post_empty /cluster/ha/resources || return 1
    # La console web est elle-même une tâche vncshell, pas une opération PVE.
    pve_get "/nodes/$host/tasks" --source active --limit 50 | perl -MJSON::PP -e '
        my $a=decode_json(do {local $/; <STDIN>});
        die unless ref($a) eq "ARRAY" && @$a<50 && !grep { $_->{type} ne "vncshell" } @$a' 2>/dev/null || return 1
    pve_get /storage | perl -MJSON::PP -e 'my $a=decode_json(do {local $/; <STDIN>});
        die unless @$a; for (@$a) {die unless $_->{type} && $_->{type}!~/^(rbd|cephfs)$/}' 2>/dev/null || return 1
    channel=$(pve_get "/nodes/$host/subscription" | perl -MJSON::PP -e '
        my $s=decode_json(do {local $/; <STDIN>});
        if ($s->{status} eq "active"){print "enterprise"}
        elsif ($s->{status} eq "notfound" && !$s->{key}){print "no-subscription"}
        else {die}' 2>/dev/null) || return 1
    printf '%s %s\n' "$host" "$channel"
}

# Uniquement les sources officielles d'une installation neuve. Conserver les
# strophes Debian existantes et désactiver par entrée, jamais par fichier.
# Sans répertoire de sauvegarde, tout le calcul se fait en mémoire.
post_sources() {
    local apt=$POST_ROOT/etc/apt dir=$1 file key target
    trusted_path "$apt/sources.list.d" && [ -d "$apt/sources.list.d" ] || return 1
    for key in debian proxmox; do
        # Sur Trixie, debian-archive-keyring.gpg peut pointer vers le .pgp.
        file=$POST_ROOT/usr/share/keyrings/$key-archive-keyring.gpg
        target=$(readlink -e -- "$file") || return 1
        [ -s "$target" ] && [ -f "$target" ] && trusted_path "$target" || return 1
    done
    set --
    for file in "$apt/sources.list" "$apt/sources.list.d/"*.list "$apt/sources.list.d/"*.sources; do
        [ ! -L "$file" ] || return 1
        [ -e "$file" ] || continue
        [ -f "$file" ] && trusted_path "$file" || return 1
        set -- "$@" "${file#"$apt"/}"
    done
    perl - "$apt" "$channel" "$dir" "$@" <<'REPOS'
use strict;
use warnings;
my ($apt,$want,$out,@files)=@ARGV;
my $managed='sources.list.d/proxmox-maintenance.sources';
my (%before,%after,%seen,@changes,@add);
my ($ceph,$has_test)=('none',0);
sub stanza {
    my ($uri,$suite,$parts,$key,$disabled)=@_;
    return "Types: deb\nURIs: $uri\nSuites: $suite\nComponents: $parts\n".
        "Signed-By: /usr/share/keyrings/$key-archive-keyring.gpg\n".($disabled ? "Enabled: no\n" : '');
}
sub entry {
    my ($text,$legacy)=@_;
    my $block=$text;
    $block =~ s/^[ \t]*#.*$//mg;
    $block =~ s/^\s+|\s+$//g;
    return $text if $block eq '';
    my %f;
    if ($legacy) {
        $block =~ s/\s*#.*//;
        die unless $block =~ m{^(deb)\s+(?:\[signed-by=([^\s\]]+)\]\s+)?(\S+)\s+(\S+)\s+(.+)$};
        @f{qw(types signed-by uris suites components)}=($1,$2,$3,$4,$5);
    } else {
        for (split /\n/,$block) {
            next if /^\s*$/;
            die unless /^([a-zA-Z-]+):\s*(.+)$/ && !exists $f{lc $1};
            $f{lc $1}=$2;
        }
        my $enabled=lc($f{enabled}//'yes');
        if ($enabled =~ /^(no|false|0)$/) {
            $has_test=1 if ($f{components}//'') eq 'pve-test';
            return $text;
        }
        die unless $enabled =~ /^(yes|true|1)$/;
        die if grep { !/^(types|uris|suites|components|signed-by|enabled)$/ } keys %f;
    }
    my ($types,$uri,$suite,$parts,$sign)=@f{qw(types uris suites components signed-by)};
    die unless defined $parts && defined $uri && defined $suite && $types =~ /^deb(?:\s+deb-src)?$/;
    $uri =~ s{/$}{};
    if ($uri =~ m{^https?://(?:(?:deb|ftp(?:\.[a-z]{2})?)\.debian\.org/debian|(security|deb)\.debian\.org/debian-security)$}) {
        my $security=defined $1;
        die if $sign && $sign ne '/usr/share/keyrings/debian-archive-keyring.gpg';
        die unless $parts =~ /(?:^|\s)main(?:\s|$)/ && !grep { !/^(main|contrib|non-free|non-free-firmware)$/ } split /\s+/,$parts;
        for my $s (split /\s+/,$suite) {
            die unless ($security ? $s eq 'trixie-security' : $s =~ /^trixie(?:-updates)?$/) && !$seen{$s}++;
        }
        return $text unless $legacy;
        push @add,stanza($uri,$suite,$parts,'debian',0);
        push @changes,"migrate-$suite";
        return "# $text";
    }
    die unless $uri =~ m{^(https?)://(enterprise|download)\.proxmox\.com/debian/(pve|ceph-(squid|tentacle))$};
    my ($scheme,$site,$product,$release)=($1,$2,$3,$4);
    my $prefix=$release ? '' : 'pve-';
    die unless $suite eq 'trixie' && $types eq 'deb';
    die if $sign && $sign ne '/usr/share/keyrings/proxmox-archive-keyring.gpg';
    die unless $site eq 'enterprise' ? ($scheme eq 'https' && $parts eq $prefix.'enterprise') :
        ($parts eq $prefix.'no-subscription' || $parts eq $prefix.'test' || ($product eq 'pve' && $parts eq 'pvetest'));
    if ($release) {
        die unless $ceph eq 'none' || $ceph eq $release;
        $ceph=$release;
    }
    die if $seen{"$product:$parts"}++;
    if ($parts eq $prefix.$want && !$legacy && $sign) { return $text }
    if ($parts eq $prefix.$want) {
        push @changes,"migrate-$product";
        push @add,stanza($uri,$suite,$parts,'proxmox',0);
    } else {
        push @changes,"disable-".($release ? "$product-" : '').$parts;
    }
    return "# $text" if $legacy;
    $has_test=1 if $parts eq 'pve-test';
    $text =~ s/^Enabled:.*$/Enabled: no/im or $text =~ s/\n?\z/\nEnabled: no\n/;
    return $text;
}
for my $name (@files) {
    die unless $name =~ m{\A(?:sources\.list|sources\.list\.d/[A-Za-z0-9_.-]+\.(?:list|sources))\z};
    open my $h,'<',"$apt/$name" or die;
    my $size=-s $h;
    die unless defined $size && $size<=1048576;
    my $source=do { local $/; <$h> } // '';
    close $h or die;
    die if length($source)!=$size || $source =~ /[\0\r]/;
    $before{$name}=$source;
    $after{$name}= $name =~ /\.list$/ ? join('',map { entry($_,1) } split /(?<=\n)/,$source) :
        join('',map { entry($_,0) } split /((?:\n[ \t]*\n)+)/,$source);
}
for my $suite (qw(trixie trixie-updates trixie-security)) {
    next if $seen{$suite};
    my $uri=$suite eq 'trixie-security' ? 'http://security.debian.org/debian-security' : 'http://deb.debian.org/debian';
    push @changes,"add-$suite";
    push @add,stanza($uri,$suite,'main non-free-firmware','debian',0);
}
for my $product ('pve',($ceph eq 'none' ? () : "ceph-$ceph")) {
    my $parts=($product eq 'pve' ? 'pve-' : '').$want;
    next if $seen{"$product:$parts"};
    my $site=$want eq 'enterprise' ? 'https://enterprise' : 'http://download';
    push @changes,"add-$product-$want";
    push @add,stanza("$site.proxmox.com/debian/$product",'trixie',$parts,'proxmox',0);
}
if (!$has_test) {
    push @changes,'add-disabled-pve-test';
    push @add,stanza('http://download.proxmox.com/debian/pve','trixie','pve-test','proxmox',1);
}
if (@add) {
    $after{$managed} //= "# Proxmox/maintenance.sh\n";
    $after{$managed}.="\n\n".join("\n",@add);
}
# Écrire seulement dans le bac privé, après validation de TOUT l'inventaire.
if ($out ne '') {
    for my $file (sort keys %after) {
        next if exists($before{$file}) && $before{$file} eq $after{$file};
        for my $side (qw(before after)) {
            next if $side eq 'before' && !exists $before{$file};
            open my $h,'>',"$out/$side/$file" or die;
            print $h ($side eq 'before' ? $before{$file} : $after{$file}) or die;
            close $h or die;
        }
    }
}
print $ceph,' ',(@changes ? join(',',@changes) : '-'),"\n";
REPOS
}

# L'état avant/après reste sous root uniquement. Chaque remplacement est
# atomique ; en cas d'échec, ne pas annuler une modification faite entre-temps.
post_replace() (
    local src=$1 dest=$2 previous=$3 tmp identity
    tmp=$(mktemp "${dest%/*}/.pm-apt.XXXXXXXX") || return 1
    trap 'rm -f -- "$tmp"' EXIT
    cp -- "$src" "$tmp" && cmp -s "$src" "$tmp" || return 1
    if [ "${4:-}" = track ]; then identity=$(stat -c '%d:%i' -- "$tmp") || return 1; fi
    if [ -f "$previous" ]; then
        trusted_path "$dest" && cmp -s "$previous" "$dest" && chmod --reference="$dest" "$tmp" &&
            mv -Tf -- "$tmp" "$dest" || return 1
    else
        chmod 0644 "$tmp" && ln -T -- "$tmp" "$dest" || return 1
    fi
    # Publier l'identité de notre inode dès l'écriture, même si le contrôle échoue.
    if [ "${4:-}" = track ]; then printf '%s\n' "$identity" || return 1; fi
    cmp -s "$dest" "$src"
)

post_swap() {
    local action=$1 next old dest rel identity failed=0
    [ -n "$save" ] || return 0
    for next in "$save/after/sources.list" "$save/after/sources.list.d/"*; do
        [ -f "$next" ] || continue
        rel=${next#"$save/after/"}; old=$save/before/$rel; dest=$POST_ROOT/etc/apt/$rel
        if [ "$action" = install ]; then
            identity=$(post_replace "$next" "$dest" "$old" track) || failed=1
            if [ -n "$identity" ]; then published[$rel]=$identity; fi
            [ "$failed" = 0 ] || return 1
        elif [ -z "${published[$rel]:-}" ]; then
            # Chemin non écrit : constater une divergence sans jamais la corriger.
            if [ -f "$old" ]; then
                trusted_path "$dest" && cmp -s "$old" "$dest" || failed=1
            elif [ -e "$dest" ] || [ -L "$dest" ]; then
                failed=1
            fi
        elif ! trusted_path "$dest" || ! identity=$(stat -c '%d:%i' -- "$dest") || [ "$identity" != "${published[$rel]}" ]; then
            failed=1
        elif [ -f "$old" ]; then
            cmp -s "$old" "$dest" || post_replace "$old" "$dest" "$next" || failed=1
        elif [ -e "$dest" ] || [ -L "$dest" ]; then
            trusted_path "$dest" && cmp -s "$next" "$dest" && rm -- "$dest" || failed=1
        fi
    done
    return "$failed"
}

# PVE exige un dist-upgrade, pas le simple upgrade des invités. Accepter les
# dépendances nouvelles (noyaux), mais ni retrait, ni lot incomplet ou retenu.
post_parse_upgrade() {
    awk '
    /^[0-9]+ upgraded, [0-9]+ newly installed, [0-9]+ to remove and [0-9]+ not upgraded\.$/ {
        summaries++; updates=$1; added=$3; if ($6!=0 || $10!=0) bad=1
    }
    /^(Remv|Purg|E:)/ {bad=1}
    /^Inst / {
        if ($2 !~ /^[a-z0-9][a-z0-9+.:-]*$/ || seen[$2]++) bad=1
        if ($3~/^\[/ && $3~/\]$/) {old++; v=$4} else {fresh++; v=$3}
        if (v !~ /^\([0-9a-zA-Z.+:~_-]+$/) bad=1
        # APT peut préciser :architecture. Exclure helpers, métapaquets et symboles.
        pkg=$2; sub(/:[a-z0-9][a-z0-9-]*$/, "", pkg)
        if (pkg ~ /^(proxmox|pve)-kernel-[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-pve(-signed)?$/ ||
            pkg ~ /^linux-image-[0-9]+\.[0-9]+\.[0-9]+(-[0-9]+|\+deb[0-9]+u?[0-9]*)-(cloud-|rt-)?(amd64|arm64|686(-pae)?|generic)(-unsigned)?$/) kernel=1
    }
    END {
        if (bad || summaries!=1 || old+0!=updates || fresh+0!=added) exit 1
        print old+fresh, kernel?"true":"false"
    }'
}

post_unchanged() {
    local now repos
    now=$(post_context) && [ "$now" = "$context" ] &&
        repos=$(post_sources '' 2>/dev/null) && [ "$repos" = "$ceph -" ]
}

post_upgrade() {
    local simulation info audit checked
    set -- -o APT::Color=0 -o APT::Get::AutomaticRemove=false -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= --no-remove
    if ! disk_ok || ! apt-get "$@" -s check </dev/null >/dev/null 2>&1 ||
        ! simulation=$(apt-get "$@" -s dist-upgrade </dev/null 2>/dev/null) ||
        ! info=$(printf '%s\n' "$simulation" | post_parse_upgrade) || ! post_unchanged; then
        up=refused; problem=unsafe_plan; rc=3
        reason='Dépôts configurés. Contrôler le nœud, le disque et apt-get -s dist-upgrade.'; return 1
    fi
    packages=${info% *}
    if [ "$packages" = 0 ]; then up=current; return 0; fi
    if ! apply_plan "$simulation" dist-upgrade "$@" || ! audit=$(dpkg --audit 2>&1) || [ -n "$audit" ] ||
        ! apt-get "$@" -s check </dev/null >/dev/null 2>&1 || ! post_version >/dev/null ||
        ! simulation=$(apt-get "$@" -s dist-upgrade </dev/null 2>/dev/null) ||
        ! checked=$(printf '%s\n' "$simulation" | post_parse_upgrade) || [ "$checked" != '0 false' ]; then
        up=failed; problem=apply_failed; rc=1
        reason="Mise à niveau à vérifier : dpkg --audit, journal APT et $pending."; return 1
    fi
    up=applied; kernel=${info#* }
}

# Option cosmétique, limitée à l'alerte web « notfound » d'une version connue.
# Conserver l'appel API, ses erreurs et tous les autres états d'abonnement.
post_web() {
    local dest=$POST_ROOT/usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js owner
    [ -s "$dest" ] && [ -f "$dest" ] && trusted_path "$dest" || return 1
    owner=$(dpkg-query -S "$dest" 2>/dev/null) && [ "$owner" = "proxmox-widget-toolkit: $dest" ] || return 1
    perl - "$dest" "$1" <<'WEB'
use strict;
use warnings;
my ($path,$dir)=@ARGV;
open my $h,'<',$path or die;
my $js=do { local $/; <$h> };
die unless length($js)==-s $h;
close $h or die;
my $note=q{if (res?.data?.status === 'notfound') { orig_cmd(); return; } /* pm:web-notice */};
my $before=$js;
my $done=($js =~ s/\Q$note\E\s*//);
die if $js =~ m{pm:web-notice|NoMoreNagging};
my $match=qr{(checked_command:\s*function\s*\(orig_cmd\)\s*\{.{0,300}?'/nodes/localhost/subscription'.{0,500}?let res = response\.result;\s*)(if\s*\(\s*res === null\s*\|\|\s*res === undefined\s*\|\|\s*!res\s*\|\|\s*res\.data\.status\.toLowerCase\(\) !== 'active'\s*\)\s*\{\s*Ext\.Msg\.show\(\{\s*title:\s*gettext\('No valid subscription'\))}s;
die unless ($js =~ s/$match/$1$note\n                    $2/g)==1;
if ($done) { die unless $before eq $js; print 'hidden'; exit }
if ($dir ne '') {
    for my $side (qw(before after)) {
        open my $out,'>',"$dir/$side/proxmoxlib.js" or die;
        print $out ($side eq 'before' ? $before : $js) or die;
        close $out or die;
    }
}
print 'hide';
WEB
}

post_hide() {
    local state dest=$POST_ROOT/usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js
    # Un paquet peut avoir remplacé le toolkit : relire après dist-upgrade.
    state=$(post_web "$save") || return 1
    if [ "$state" = hide ]; then
        [ -n "$save" ] || return 1
        post_replace "$save/after/proxmoxlib.js" "$dest" "$save/before/proxmoxlib.js" || return 1
    fi
    state=$(post_web '') && [ "$state" = hidden ]
}

post_disable_ha() {
    local unit state result
    # Pas de --now : ne jamais arrêter les démons HA à chaud.
    systemctl --no-ask-password disable pve-ha-lrm pve-ha-crm corosync </dev/null >/dev/null 2>&1 || return 1
    for unit in pve-ha-lrm pve-ha-crm corosync; do
        result=0; state=$(systemctl is-enabled "$unit" 2>/dev/null) || result=$?
        [ "$result:$state" = 1:disabled ] || return 1
    done
}

post_options() {
    if [ "$upgrade_host" = true ]; then post_upgrade || return 1; fi
    if [ "$hide_nag" = true ]; then
        if ! post_unchanged || ! post_hide 2>/dev/null; then
            web=failed; problem=web_notice; reason="Vérifier le toolkit et $pending."; rc=1; return 1
        fi
        web=hidden
    fi
    if [ "$disable_ha" = true ]; then
        if ! post_unchanged || ! post_disable_ha; then
            ha=failed; problem=ha; reason="Vérifier les unités HA, Corosync et $pending."; rc=1; return 1
        fi
        ha=disabled_on_boot
    fi
    if [ "$reboot_needed" = true ]; then
        restart=not_needed
        if [ "$kernel" = true ] || [ "$(reboot_flag)" = true ]; then
            if ! post_unchanged || [ -e "$POST_ROOT/run/systemd/shutdown/scheduled" ] ||
                ! shutdown -r +1 </dev/null >/dev/null 2>&1; then
                restart=failed; problem=reboot; reason="Vérifier le nœud et le planning de redémarrage."; rc=1; return 1
            fi
            restart=scheduled
        fi
    fi
}

post_summary() {
    local read_only=true status=planned file=null sep='' change
    if [ "$post_mode" = apply ]; then read_only=false; status=applied; fi
    if [ -n "$problem" ]; then status=failed; fi
    if [ -n "$save" ]; then file=\"$save\"; fi
    if [ "$json" = true ]; then
        printf '{"action":"post-install","node":"%s","pve":"%s","channel":"%s","ceph":"%s",' "$node" "$ver" "$channel" "$ceph"
        if [ "$homelab" = true ]; then printf '"profile":"homelab",'; fi
        printf '"read_only":%s,"status":"%s","backup":%s,"restored":%s,"changes":[' "$read_only" "$status" "$file" "$restored"
        for change in ${changes//,/ }; do
            [ "$change" = - ] && continue
            printf '%s"%s"' "$sep" "$change"; sep=,
        done
        printf '],"web_notice":"%s","ha":"%s","upgrade":"%s","reboot":"%s",' "$web" "$ha" "$up" "$restart"
        printf '"packages":%s,"reboot_required":%s,' "$packages" "$needs_reboot"
        if [ -n "$problem" ]; then printf '"error":"%s",' "$problem"; fi
        printf '"code":%s}\n' "$rc"
        return
    fi
    printf '%sPost-installation · %s · PVE %s%s\n' "$blue" "$node" "$ver" "$reset"
    if [ "$homelab" = true ]; then
        printf 'Profil   %sHomelab%s · nœud destiné à rester autonome\n' "$blue" "$reset"
        if [ "$channel" = enterprise ]; then echo '  = Abonnement actif : interface web inchangée'; fi
    fi
    printf 'Dépôts   Debian 13 · PVE %s · Ceph %s · test désactivé\n' "$channel" "${ceph/none/non configuré}"
    for change in ${changes//,/ }; do
        case $change in
            -) echo '  = Configuration déjà conforme' ;;
            add-disabled-pve-test) echo '  + Préparer pve-test sans activation' ;;
            add-*) printf '  + Ajouter %s\n' "${change#add-}" ;;
            migrate-*) printf '  → Convertir %s en .sources avec Signed-By\n' "${change#migrate-}" ;;
            disable-*) printf '  − Désactiver %s\n' "${change#disable-}" ;;
        esac
    done
    if [ "$post_mode" = plan ]; then
        printf '  → Sauvegarder les fichiers modifiés et actualiser les index APT\n'
    fi
    case $up in
        planned) echo '  → Simuler après actualisation, puis mettre à niveau PVE sans suppression' ;;
        applied) printf '  ✓ Mise à niveau PVE contrôlée : %s paquet(s)\n' "$packages" ;;
        current) echo '  = PVE à jour selon ces index' ;;
    esac
    case $web in hide) echo '  → Masquer le rappel web en absence de clé' ;; hidden) echo '  ✓ Rappel web masqué · recharger avec Ctrl+Maj+R' ;; esac
    case $ha in disable_on_boot|disabled_on_boot) echo '  → HA et Corosync désactivés au prochain démarrage' ;; esac
    case $restart in
        if_needed) echo '  → Redémarrage dans 1 min si nouveau noyau ou indicateur système' ;;
        not_needed) echo '  = Aucun redémarrage nécessaire selon les contrôles' ;;
        scheduled) printf '%sRedémarrage dans 1 minute. Annuler : shutdown -c%s\n' "$yellow" "$reset" ;;
        *) if [ "$needs_reboot" = true ]; then echo '  ! Redémarrage à prévoir'; fi ;;
    esac
    if [ -n "$save" ]; then printf 'Copie avant/après : %s\n' "$save"; fi
    if [ -n "$problem" ]; then
        printf '%s[!]%s %s · %s\n' "$red" "$reset" "$problem" "$reason" >&2
        if [ "$restored" = true ]; then echo 'Sources restaurées. Revérifier les index APT.' >&2; fi
    elif [ "$post_mode" = plan ]; then
        printf '%sAperçu : aucune écriture.%s\n' "$yellow" "$reset"
        if [ "$action" != menu ]; then
            if [ "$homelab" = true ]; then echo 'Pour appliquer sans question : post-install --homelab --yes'
            else echo 'Pour appliquer sans question, ajouter --apply --yes.'; fi
        fi
    else
        printf '%sDépôts contrôlés et index APT actualisés.%s\n' "$green" "$reset"
    fi
}

# Même contrôle pour la CLI, l'aperçu du menu et sa relecture sous verrou.
# Les résultats restent dans les variables locales de post_install.
post_prepare() {
    local audit paths
    if [ "$post_mode" = apply ]; then
        lock_run host || { fail 3 lock 'Verrou de maintenance indisponible.'; return 3; }
    fi
    ver=$(post_version) || { fail 3 version 'PVE 9 sur Debian 13 trixie requis. Pas de migration majeure.'; return 3; }
    if [ "$post_mode" = apply ] || [ "$action" = menu ]; then
        if [ -e "$PENDING_DIR/pending" ] || [ -L "$PENDING_DIR/pending" ] || [ -e "$pending" ] || [ -L "$pending" ]; then
            fail 3 pending "Intervention interrompue : vérifier $PENDING_DIR avant toute reprise."; return 3
        fi
    fi
    context=$(post_context) || { fail 3 host_busy 'Vérifier abonnement, nœud autonome, absence de tâches, CT/VM, HA et stockage Ceph.'; return 3; }
    node=${context% *}; channel=${context#* }
    if ! disk_ok || ! audit=$(dpkg --audit 2>&1) || [ -n "$audit" ]; then
        fail 3 preflight 'Vérifier espace, inodes et dpkg --audit.'; return 3
    fi
    if [ -n "${APT_CONFIG:-}" ] || ! paths=$(apt-config shell sl Dir::Etc::sourcelist/f parts Dir::Etc::sourceparts/d 2>/dev/null) ||
        [ "$paths" != "sl='/etc/apt/sources.list'
parts='/etc/apt/sources.list.d/'" ]; then
        fail 3 apt_paths 'Configuration APT non standard.'; return 3
    fi
    source_plan=$(post_sources '' 2>/dev/null) || { fail 3 repositories 'Vérifier les sources APT : dépôt tiers, format, doublon, suite ou trousseau inattendu.'; return 3; }
    ceph=${source_plan% *}; changes=${source_plan#* }
    needs_reboot=$(reboot_flag)
    web=unchanged
    if [ "$homelab" = true ]; then
        upgrade_host=true; disable_ha=true; reboot_needed=true; hide_nag=false
        if [ "$channel" = no-subscription ]; then hide_nag=true; fi
    fi
    if [ "$hide_nag" = true ]; then
        if [ "$channel" != no-subscription ] || ! web=$(post_web '' 2>/dev/null); then
            if [ "$homelab" = true ]; then
                fail 3 web_notice 'Interface web non reconnue. Examiner le plan des dépôts seuls ou choisir les options séparées.'; return 3
            fi
            fail 3 web_notice 'Rappel web : abonnement ou toolkit incompatible. Retirer --hide-nag.'; return 3
        fi
    fi
    plan_key="$ver|$context|$source_plan|$web|$needs_reboot"
}

post_preview() {
    local up=skipped ha=unchanged restart=skipped
    if [ "$upgrade_host" = true ]; then up=planned; fi
    if [ "$disable_ha" = true ]; then ha=disable_on_boot; fi
    if [ "$reboot_needed" = true ]; then restart=if_needed; fi
    post_summary
}

post_install() (
    local post_mode=$1
    local ver context node channel source_plan ceph changes checked save='' pending=$PENDING_DIR/post-install.pending
    local problem='' reason='' rc=0 restored=false up=skipped web=unchanged ha=unchanged restart=skipped
    local packages=null kernel=false needs_reboot plan_key approved
    # Le menu entre toujours par le plan. Seule la CLI confirmée peut entrer
    # directement en application, même si d'autres modes apparaissent ensuite.
    case $action:$post_mode:$yes in
        menu:plan:false|post-install:plan:false|post-install:apply:true) ;;
        *) fail 2 confirmation 'Utiliser le menu ou confirmer avec post-install --apply --yes.'; return 2 ;;
    esac
    umask 077
    if [ -z "${BASH_VERSION:-}" ] || [ "$role:$os" != pve-host:debian ] || ! is_root; then
        fail 3 host_required 'Réservé au premier démarrage sur hôte PVE autonome, en root avec Bash.'; return 3
    fi
    local -A published
    post_prepare || return 3
    if [ "$post_mode" = plan ]; then
        post_preview || return 1
        [ "$action" = menu ] || return 0
        approved=$plan_key
        if ! confirm_apply "Appliquer ce plan sur $node ?"; then
            echo 'Annulé. Aucune modification.'; return 0
        fi
        # Ne pas verrouiller le nœud pendant la lecture du plan. Refuser un
        # changement de cible, de canal ou d'effets après la confirmation.
        post_mode=apply
        post_prepare || return 3
        if [ "$approved" != "$plan_key" ]; then
            fail 3 changed 'Le plan a changé depuis la confirmation. Relancer le menu.'; return 3
        fi
    fi
    if [ "$json" = false ] && [ -t 1 ]; then
        printf '%sApplication sur %s en cours. Garder la console ouverte.%s\n' "$blue" "$node" "$reset"
    fi
    if ! trusted_path "${PENDING_DIR%/*}" || ! mkdir -p -- "$PENDING_DIR" || ! trusted_path "$PENDING_DIR"; then
        fail 3 state 'Dossier de sauvegarde non sûr.'; return 3
    fi
    if [ "$changes" != - ] || [ "$web" = hide ] || [ "$web:$upgrade_host" = hidden:true ]; then
        if ! save=$(mktemp -d "$PENDING_DIR/post-XXXXXXXX") ||
            ! mkdir -p "$save/before/sources.list.d" "$save/after/sources.list.d" ||
            ! checked=$(post_sources "$save" 2>/dev/null) || [ "$source_plan" != "$checked" ]; then
            fail 3 backup_failed 'Sauvegarde impossible ou sources modifiées. Refaire le plan.'; return 3
        fi
    fi
    if ! checked=$(post_context) || [ "$checked" != "$context" ]; then
        fail 3 changed 'État du nœud modifié avant écriture.'; return 3
    fi
    (set -C; printf '%s\n' "${save:--}" > "$pending") 2>/dev/null || { fail 3 state 'Création du témoin impossible.'; return 3; }
    # Ne pas imposer le masque privé des sauvegardes aux scripts de paquets.
    umask 022
    if ! post_swap install 2>/dev/null || ! checked=$(post_sources '' 2>/dev/null) || [ "$checked" != "$ceph -" ]; then
        problem=write_failed; reason='Écriture incomplète ou sources modifiées.'
    elif ! apt-get -o APT::Update::Error-Mode=any -o Acquire::Retries=1 -o Acquire::http::Timeout=30 update </dev/null >/dev/null 2>&1; then
        problem=refresh_failed; reason='Échec de la mise à jour des index. Vérifier réseau, clés et dépôts.'
    fi
    if [ -n "$problem" ]; then
        rc=1
        if post_swap restore 2>/dev/null; then restored=true; else reason="Retour incomplet : vérifier $pending et les copies."; fi
    fi
    if [ "$rc" = 0 ] && ! post_options && [ "$rc" = 0 ]; then
        rc=1; problem=unconfirmed; reason="État à contrôler avant reprise : $pending."
    fi
    needs_reboot=$(reboot_flag); if [ "$kernel" = true ]; then needs_reboot=true; fi
    if [ "$rc" != 1 ] || [ "$restored" = true ]; then
        rm -- "$pending" || { rc=1; problem=state; reason="Contrôler $pending."; }
    fi
    post_summary
    return "$rc"
)

# --- Installation persistante facultative -----------------------------------
# Aucun chemin fourni par la CLI n'est interprété par cron ou utilisé pour un
# remplacement root. Exiger une copie installée et une chaîne de droits sûre.
TARGET=/usr/local/sbin/proxmox-maintenance.sh
KEYRING=/etc/proxmox-maintenance.gpg
CRON_FILE=/etc/cron.d/proxmox-maintenance

trusted_path() {
    local path=$1 auth
    while [ -n "$path" ]; do
        [ ! -L "$path" ] || return 1
        auth=$(stat -c '%u:%a' -- "$path") || return 1
        case $auth in 0:[0-7][0145][0145]) ;; *) return 1 ;; esac
        path=${path%/*}
    done
}

installed() {
    is_root && [ -n "${BASH_VERSION:-}" ] && [ -f "$TARGET" ] && [ -x "$TARGET" ] &&
        [ "$(readlink -f -- "$0")" = "$TARGET" ] && trusted_path "$TARGET" &&
        grep -Fxq -- "VERSION=$VERSION" "$TARGET"
}

# Création sans écrasement par lien atomique dans le même dossier. Un fichier
# identique est accepté ; toute édition manuelle, même minime, est préservée.
write_cron() (
    local dest=$1 line=$2 tmp
    umask 077
    tmp=$(mktemp "${dest%/*}/.pm-cron.XXXXXXXX") || return 1
    trap 'rm -f -- "$tmp"' EXIT
    printf '%s\n' '# Proxmox/maintenance.sh' 'SHELL=/bin/sh' 'PATH=/usr/sbin:/usr/bin:/sbin:/bin' "$line" > "$tmp" || return 1
    chmod 0644 "$tmp" || return 1
    if [ ! -e "$dest" ]; then ln -T -- "$tmp" "$dest" 2>/dev/null || return 1; fi
    [ ! -L "$dest" ] && [ -f "$dest" ] && cmp -s "$tmp" "$dest"
)

schedule() {
    local hour minute dow job line installed_now=false log='2>&1 | /usr/bin/logger -S 65536 -t proxmox-maintenance'
    case $at in [01][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]) ;; *) fail 2 time 'Heure locale : --at HH:MM.'; return 2 ;; esac
    hour=${at%:*}; minute=${at#*:}
    case ${day:-daily} in
        daily) dow='*' ;; sun) dow=0 ;; mon) dow=1 ;; tue) dow=2 ;; wed) dow=3 ;; thu) dow=4 ;; fri) dow=5 ;; sat) dow=6 ;;
        *) fail 2 day 'Jour : daily, mon, tue, wed, thu, fri, sat, sun.'; return 2 ;;
    esac
    case $role:$os in
        pve-host:debian)
            if [ "$auto" != true ]; then fail 2 auto_required 'Sur PVE, le planning exige --auto (tag maint-auto).'; return 2; fi
            job="$TARGET guests --auto"
            if [ -n "$include" ]; then job="$job --include $include"; fi
            if [ -n "$exclude" ]; then job="$job --exclude $exclude"; fi
            if [ -n "$backup" ]; then job="$job --backup $backup"; fi ;;
        lxc:debian|lxc:ubuntu|vm:debian|vm:ubuntu)
            if [ "$auto" = true ] || [ -n "$include$exclude$backup" ]; then fail 2 filters 'Pas de filtre PVE dans un invité.'; return 2; fi
            job="$TARGET upgrade" ;;
        *) fail 3 unsupported 'Planification réservée à PVE ou aux invités Debian/Ubuntu confirmés.'; return 3 ;;
    esac
    if [ "$mode" = apply ]; then job="$job --apply --yes"; else job="$job --plan"; fi
    # Chaque pipeline doit réussir, commande ET logger, avant de passer au suivant.
    # Les paramètres interpolés sont sur liste blanche (ni apostrophe ni %).
    job="$job --json $log"
    if [ "$with_update" = true ]; then job="$job && $TARGET self-update --apply --yes --json $log"; fi
    line="${minute#0} ${hour#0} * * $dow root /bin/bash -o pipefail -c '$job'"
    if [ "${#line}" -gt 900 ]; then fail 2 length 'Filtres trop longs pour cron.'; return 2; fi
    if [ "$install" = true ]; then
        if ! installed || ! trusted_path /etc/cron.d || ! lock_run schedule || ! [ -x /usr/bin/logger ] ||
            ! systemctl is-active --quiet cron || { [ -e "$CRON_FILE" ] && ! trusted_path "$CRON_FILE"; }; then
            fail 3 prerequisites 'Vérifier installation root, verrou, logger, cron actif et droits.'; return 3
        fi
        if [ "$with_update" = true ] && { ! trusted_path "$KEYRING" || ! [ -s "$KEYRING" ] || ! command -v gpgv >/dev/null; }; then
            fail 3 keyring 'Configurer le trousseau dédié et gpgv avant activation.'; return 3
        fi
        if ! write_cron "$CRON_FILE" "$line"; then fail 3 conflict 'Écriture refusée. Vérifier le fichier cron existant.'; return 3; fi
        installed_now=true
    fi
    if [ "$json" = true ]; then printf '{"installed":%s,"file":"%s","cron":"%s"}\n' "$installed_now" "$CRON_FILE" "$line"
    else
        if [ "$installed_now" = true ]; then printf 'Planning écrit et relu. Vérifier le premier passage avec journalctl -t proxmox-maintenance.\n'
        else printf '%sAperçu uniquement%s · heure locale · ajouter --install --yes pour activer.\n' "$blue" "$reset"; fi
        printf '%s\n%s\n' "$CRON_FILE" "$line"
    fi
}

# GitHub Raw public : ne jamais exécuter un flux, suivre une redirection ni
# récupérer la clé d'approbation au même endroit que la version candidate.
fetch_release() {
    local status
    if command -v curl >/dev/null; then
        status=$(curl -q -fsS --proto '=https' --max-time 45 --max-filesize 524288 -w '%{http_code}' -o "$2" "$1" 2>/dev/null) || return 1
        [ "$status" = 200 ] || return 1
    else
        timeout 50 wget --no-config --no-hsts -q --max-redirect=0 --tries=1 -O "$2" "$1" || return 1
    fi
    [ -s "$2" ] && [ "$(stat -c %s "$2")" -le 524288 ]
}

# Toujours dans le dossier du binaire : un renommage remplace le fichier en
# une opération. Le trousseau gpgv doit contenir UNIQUEMENT la clé approuvée.
update_release() (
    local dest=$1 ring=$2 tmp candidate next actual status=current
    local url=https://raw.githubusercontent.com/stunty-net/HUB_Scripts/main/Proxmox/maintenance.sh
    umask 077
    tmp=$(mktemp -d "${dest%/*}/.pm-update.XXXXXXXX") || { fail 1 temp 'Création du dossier temporaire impossible.'; return 1; }
    trap 'rm -rf -- "$tmp"' EXIT
    candidate=$tmp/candidate
    if ! fetch_release "$url" "$candidate" || ! fetch_release "$url.sig" "$tmp/signature"; then
        fail 1 download 'Téléchargement impossible : vérifier réseau, certificats et publication du script et de sa signature.'; return 1
    fi
    if ! gpgv --keyring "$ring" "$tmp/signature" "$candidate" >/dev/null 2>&1; then
        fail 3 signature 'Signature non validée. Version installée conservée.'; return 3
    fi
    next=$(awk -F= '/^VERSION=/{if(NF!=2)exit 1;n++;v=$2} END {if(n!=1)exit 1;print v}' "$candidate") || next=''
    if ! printf '%s\n' "$next" | grep -Exq '(0|[1-9][0-9]{0,5})(\.(0|[1-9][0-9]{0,5})){2}' ||
        ! bash -n "$candidate" 2>/dev/null || [ "$(printf '%s\n' "$VERSION" "$next" | sort -V)" != "$(printf '%s\n' "$VERSION" "$next")" ]; then
        fail 3 version 'Script invalide ou version antérieure.'; return 3
    fi
    if [ "$next" = "$VERSION" ]; then
        cmp -s "$dest" "$candidate" || { fail 3 mismatch 'Même version mais contenu différent.'; return 3; }
    elif [ "$mode" = apply ]; then
        if [ -e "$dest.previous" ] || [ -L "$dest.previous" ]; then
            if ! [ -f "$dest.previous" ] || ! trusted_path "$dest.previous" ||
                ! grep -Fq '# maintenance.sh —' "$dest.previous"; then
                fail 3 backup 'Copie .previous non reconnue. Sauvegarde préservée.'; return 3
            fi
        fi
        if ! env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin timeout 15 bash "$candidate" --help >/dev/null 2>&1 ||
            ! actual=$(env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin timeout 15 bash "$candidate" --version 2>/dev/null) ||
            [ "$actual" != "$next" ] ||
            ! cp -- "$dest" "$tmp/previous" || ! cmp -s "$dest" "$tmp/previous" ||
            ! chmod 0700 "$tmp/previous" || ! chmod 0755 "$candidate" ||
            ! mv -Tf -- "$tmp/previous" "$dest.previous" || ! mv -Tf -- "$candidate" "$dest"; then
            fail 1 replace 'Échec du contrôle ou du remplacement. Vérifier les fichiers installés.'; return 1
        fi
        status=updated
    else status=available; fi
    if [ "$json" = true ]; then printf '{"status":"%s","from":"%s","to":"%s"}\n' "$status" "$VERSION" "$next"
    else
        case $status in current) status='déjà à jour' ;; available) status='disponible, non installée' ;; updated) status='installée, copie .previous conservée' ;; esac
        printf 'Signature vérifiée · version %s : %s\n' "$next" "$status"
    fi
)

self_update() {
    if ! installed || ! trusted_path "$KEYRING" || ! [ -f "$KEYRING" ] || ! [ -s "$KEYRING" ] ||
        ! command -v gpgv >/dev/null || ! lock_run update || ! installed; then
        fail 3 prerequisites "Vérifier $TARGET, root, gpgv, $KEYRING et verrou."; return 3
    fi
    if [ "$mode" = apply ]; then confirm_apply 'Remplacer la copie installée par la version signée ?' || { fail 2 confirmation 'Annulé. Hors terminal : --apply --yes.'; return 2; }; fi
    update_release "$TARGET" "$KEYRING"
}

menu_terminal() {
    # La confirmation s'affiche sur stderr : les trois flux doivent être visibles.
    [ "$json" = false ] && [ -t 0 ] && [ -t 1 ] && [ -t 2 ]
}

# Le diagnostic seul reste le défaut hors terminal, sous ash ou en cas de doute.
menu_supported() {
    [ -n "${BASH_VERSION:-}" ] || return 1
    case $role:$os in
        pve-host:debian|lxc:debian|lxc:ubuntu|vm:debian|vm:ubuntu) return 0 ;;
        *) return 1 ;;
    esac
}

menu_tool() { command -v "$1" >/dev/null 2>&1; }

# Une seule liste pour l'affichage, les flèches et les raccourcis des deux
# interfaces. La recalculer au diagnostic, pas à chaque mouvement du curseur.
menu_guest_choices() {
    local status=unavailable system_values missing inventory
    menu_order=0
    if menu_tool apt-get && menu_tool dpkg; then menu_order=01; fi
    if menu_tool locale; then menu_order=${menu_order}2; fi
    if menu_has 1; then menu_order=${menu_order}3; fi
    if is_root && menu_tool flock; then
        if menu_has 1; then menu_order=${menu_order}M; fi
        if menu_has 2 && menu_tool localedef && menu_tool dpkg &&
            locale_scan '' && [ "$status" = missing ]; then menu_order=${menu_order}L; fi
    fi
    menu_order=${menu_order}4
}

menu_has() {
    case $1 in ?) ;; *) return 1 ;; esac
    case $menu_order in *"$1"*) return 0 ;; *) return 1 ;; esac
}

menu_guest_rows() {
    printf '  %sDans cet invité%s  /  consultation\n\n' "$blue" "$reset"
    if menu_has 1; then menu_row 1 '1  Simuler APT            Sans actualiser les index'; fi
    if menu_has 2; then menu_row 2 '2  Vérifier les locales   Système et session'; fi
    if menu_has 3; then menu_row 3 '3  Aperçu cron            Simulation quotidienne, sans installer'; fi
    if menu_has M || menu_has L; then
        printf '\n  %sAvec confirmation%s  /  root · seul OUI autorise une écriture\n\n' "$yellow" "$reset"
        if menu_has M; then menu_row M 'M  Mettre à jour          Voir le plan APT avant de confirmer'; fi
        if menu_has L; then menu_row L 'L  Générer les locales    Seulement les manquantes du système'; fi
    else
        printf '\n  Consultation uniquement. Les modifications exigent root et flock.\n'
    fi
    printf '\n'
    menu_row 4 '4  Aide                   Commandes locales'
    menu_row 0 '0  Quitter                Sans modification (Entrée par défaut)'
}

menu_guest_action() {
    local mode=plan rc=0 at=''
    menu_has "$choice" || return 3
    case $choice in
        0) return 0 ;;
        1) local_upgrade ;;
        2) mode=check; locales_action '' ;;
        3)
            printf 'Simulation APT quotidienne · heure locale HH:MM (Entrée : annuler) : '
            IFS= read -r at && [ -n "$at" ] || return 0
            schedule ;;
        4)
            echo 'Dans cet invité · commandes sans menu :'
            echo '  check                 Diagnostic local'
            if menu_has 1; then echo '  upgrade --plan        Simulation APT sur les index locaux'; fi
            if menu_has 2; then echo '  locales --check       Comparer le système et la session'; fi
            if menu_has 3; then echo '  schedule --at 03:15   Aperçu cron uniquement'; fi
            if menu_has M; then echo '  upgrade --apply       Actualiser et mettre à jour après confirmation'; fi
            if menu_has L; then echo '  locales --fix         Générer les locales absentes après confirmation'; fi
            echo 'Ajouter --json pour un agent. Aide complète : --help.' ;;
        M|L)
            if [ "$choice" = M ]; then
                # Ne pas demander d'accord si le premier plan est déjà bloqué.
                local_upgrade || return $?
                echo 'Après OUI : actualiser les index, simuler à nouveau puis appliquer.'
                echo 'La liste peut changer. Le script ne demande aucun redémarrage.'
                mode=apply; local_upgrade || rc=$?
            else
                mode=fix; locales_action '' || rc=$?
            fi
            # Les moteurs CLI renvoient 2 si l'opérateur a refusé la confirmation.
            if [ "$rc" = 2 ]; then return 0; fi
            return "$rc" ;;
    esac
}

menu_host_text() {
    printf '\n%sHôte Proxmox VE%s · opérations en root\n' "$blue" "$reset"
    echo '  1  Homelab · post-installation complète, redémarrage si nécessaire'
    echo '  2  Dépôts seuls · configuration et actualisation des index APT'
    printf '     %s1 et 2 : PVE 9 autonome et vide. Aperçu avant confirmation.%s\n' "$yellow" "$reset"
    echo '  3  Inventaire des CT et VM · lecture seule'
    echo '  4  Aide et commandes pour les autres opérations'
    echo '  0  Quitter sans rien modifier (Entrée)'
}

menu_text() {
    local cursor=''
    if [ "$role" = pve-host ]; then
        menu_order=01234
        menu_host_text
    else
        printf '\n%s%s%s · %s\n' "$blue" "$menu_name" "$reset" "$os"
        menu_guest_rows
    fi
    while :; do
        printf 'Votre choix [0] : '
        IFS= read -r choice || { choice=0; return 0; }
        case $choice in
            ''|q|Q) choice=0; return 0 ;;
            m|l) choice=${choice^^} ;;
        esac
        if menu_has "$choice"; then return 0; fi
        if [ "$role" = pve-host ]; then echo 'Choisir un chiffre de 0 à 4.'
        else echo 'Choisir une des touches affichées.'; fi
    done
}

# Bash uniquement à l'exécution ; le fichier entier doit rester lisible par ash.
menu_ansi() {
    local size
    case ${TERM:-dumb} in dumb|unknown) return 1 ;; esac
    [ -n "$blue" ] || return 1
    tty_mode=$(stty -g 2>/dev/null) || return 1
    size=$(stty size 2>/dev/null) || return 1
    # Certains pseudo-terminaux ne renseignent pas la taille.
    [ "$size" = '0 0' ] || { [ "${size% *}" -ge 22 ] && [ "${size#* }" -ge 72 ]; }
}

menu_close() {
    if [ "$screen" = true ]; then printf '\033[0m\033[?25h\033[?1049l'; fi
    screen=false
}

menu_key() {
    local prefix byte seq=''
    IFS= read -rsn1 key || return 1
    case $key in
        $'\004') key=q ;;
        $'\033')
            # Échap isolé, flèches CSI/SS3. Consommer aussi les paramètres des
            # autres touches pour ne pas les prendre pour des raccourcis.
            key=back
            IFS= read -rsn1 -t 0.2 prefix || return 0
            key=ignore
            case $prefix in '['|O) ;; *) return 0 ;; esac
            while IFS= read -rsn1 -t 0.2 byte; do
                seq=$seq$byte
                case $byte in ''|[@-~]) break ;; esac
                [ "${#seq}" -lt 16 ] || return 1
            done
            case $seq in A) key=up ;; B) key=down ;; esac ;;
    esac
}

menu_move() {
    local order=$1 before step=1 pos
    before=${order%%"$cursor"*}
    if [ "$key" = up ]; then step=-1; fi
    pos=$(( (${#before} + step + ${#order}) % ${#order} ))
    cursor=${order:pos:1}
}

menu_header() {
    printf '\033[H\033[2J\n  %sHUB%s  /  Proxmox Maintenance  %s               %sLECTURE SEULE%s\n' \
        "$blue" "$reset" "$VERSION" "$green" "$reset"
    printf '  %s──────────────────────────────────────────────────────────────%s\n' "$blue" "$reset"
    printf '  %s · %s · %s\n\n' "$menu_name" "$os" "$menu_disk"
}

menu_row() {
    local pointer=' ' tint='' box=''
    case ${3:-} in true) box='[x]  ' ;; false) box='[ ]  ' ;; locked) box='[-]  ' ;; esac
    if [ "$cursor" = "$1" ]; then pointer='›'; tint=$blue; fi
    printf '  %s%s  %s%s%s\n' "$tint" "$pointer" "$box" "$2" "$reset"
}

menu_options() {
    # Ne transmettre les cases au moteur qu'à la demande d'aperçu.
    local cursor=1 upgrade=false web=false ha=false restart=false
    while :; do
        menu_header
        printf '  %sPersonnaliser%s  /  PVE 9 autonome et vide\n' "$blue" "$reset"
        printf '  Les dépôts et les index APT sont toujours inclus.\n\n'
        menu_row 1 'Mettre à niveau PVE sans suppression' "$upgrade"
        menu_row 2 'Masquer le rappel web en absence de clé' "$web"
        menu_row 3 'Désactiver HA et Corosync au prochain démarrage' "$ha"
        if [ "$upgrade" = true ]; then
            menu_row 4 'Redémarrer dans 1 min si nécessaire' "$restart"
        else
            menu_row 4 'Redémarrage indisponible sans mise à niveau' locked
        fi
        printf '\n  %s↑ ↓%s  Naviguer     %sEspace%s  Cocher ou décocher\n' "$blue" "$reset" "$blue" "$reset"
        printf '  %sEntrée%s  Voir le plan     Échap  Retour     Q  Quitter\n' "$blue" "$reset"
        menu_key || return 1
        case $key in
            up|down) menu_move 1234 ;;
            q|Q) return 1 ;;
            back) return 0 ;;
            ' ')
                case $cursor in
                    1) if [ "$upgrade" = true ]; then upgrade=false; restart=false; else upgrade=true; fi ;;
                    2) if [ "$web" = true ]; then web=false; else web=true; fi ;;
                    3) if [ "$ha" = true ]; then ha=false; else ha=true; fi ;;
                    4) if [ "$upgrade" = true ] && [ "$restart" = false ]; then restart=true; else restart=false; fi ;;
                esac ;;
            '')
                upgrade_host=$upgrade; hide_nag=$web; disable_ha=$ha; reboot_needed=$restart
                choice=P; return 0 ;;
        esac
    done
}

menu_host_rows() {
    printf '  %sPost-installation%s  /  PVE 9 autonome et vide · root\n' "$blue" "$reset"
    printf '  Aperçu du plan avant toute modification. Seul OUI confirme.\n\n'
    menu_row 1 '1  Homelab          Mise à niveau, web, HA, redémarrage si besoin'
    menu_row 2 '2  Dépôts seuls     Sources et index APT'
    menu_row P 'P  Personnaliser    Dépôts et options à cocher'
    printf '\n  %sConsultation%s\n\n' "$blue" "$reset"
    menu_row 3 "3  Inventaire       CT, VM et motifs d'exclusion"
    menu_row 4 '4  Aide             Commandes et exemples'
    printf '\n'
    menu_row 0 '0  Quitter          Sans modification'
}

menu_tui() {
    local cursor=0 key screen=false
    # Sur signal, Bash peut interrompre read -s avant de rétablir l'écho.
    trap 'stty "$tty_mode" 2>/dev/null || :; menu_close' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    while :; do
        if [ "$screen" = false ]; then screen=true; printf '\033[?1049h\033[?25l'; fi
        menu_header
        if [ "$role" = pve-host ]; then menu_host_rows; else menu_guest_rows; fi
        printf '\n  %sD%s  Diagnostic local' "$blue" "$reset"
        if [ -n "$menu_alerts" ]; then printf '   %s[!] Points à vérifier%s' "$yellow" "$reset"; fi
        printf '\n  %s↑ ↓%s  Naviguer     %sEntrée%s  Choisir     %sQ%s  Quitter\n' "$blue" "$reset" "$blue" "$reset" "$blue" "$reset"
        menu_key || break
        case $key in
            up|down) menu_move "$menu_order" ;;
            [0-9pPmMlL])
                cursor=0
                if menu_has "${key^^}"; then cursor=${key^^}; fi ;;
            q|Q|back) break ;;
            d|D)
                menu_close
                check_local || return 1
                if [ "$role" != pve-host ]; then menu_guest_choices; cursor=0; fi
                printf '\n%sEntrée%s  Revenir au menu     Q  Quitter\n' "$blue" "$reset"
                menu_key || break
                case $key in q|Q) break ;; esac ;;
            '')
                if [ "$role" = pve-host ] && [ "$cursor" = P ]; then
                    menu_options || break
                    if [ "$choice" = P ]; then break; fi
                else choice=$cursor; break; fi ;;
        esac
    done
    menu_close
    trap - EXIT HUP INT TERM
}

# Revenir au terminal normal avant toute saisie, tout plan et toute confirmation.
interactive_menu() {
    local choice=0 menu_disk menu_alerts tty_mode menu_name menu_order=012P34
    if [ -n "$mode" ] || [ "$yes" = true ] || ! menu_terminal; then
        fail 2 usage 'Le menu exige un terminal, sans --json, mode ni --yes. Pour le diagnostic : check.'; return 2
    fi
    if ! menu_supported; then
        fail 3 unsupported 'Menu Bash : hôte PVE ou CT/VM Debian ou Ubuntu requis. Pour le diagnostic : check.'; return 3
    fi
    case $role in
        pve-host) menu_name='Hôte PVE' ;;
        lxc) menu_name='CT LXC' ;;
        vm) menu_name=VM ;;
    esac
    check_local || return 1
    if [ "$role" != pve-host ]; then menu_guest_choices; fi
    if menu_ansi; then menu_tui; else menu_text; fi
    if [ "$role" != pve-host ]; then menu_guest_action; return; fi
    case $choice in
        1) homelab=true; post_install plan ;;
        2|P) post_install plan ;;
        3) guests ;;
        4) usage ;;
    esac
}

main() {
    local role os arg action='' json=false color=auto session_all=${LC_ALL:-}
    local mode='' yes=false include='' exclude='' auto=false backup=''
    local at='' day='' install=false with_update=false
    local argc=$# homelab=false upgrade_host=false hide_nag=false disable_ha=false reboot_needed=false
    export LC_ALL=C
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
    for arg in "$@"; do if [ "$arg" = --json ]; then json=true; fi; done
    while [ "$#" -gt 0 ]; do
        arg=$1; shift
        case $arg in
            -h|--help) usage; return ;;
            --version)
                if [ "$json" = true ]; then printf '{"version":"%s"}\n' "$VERSION"; else printf '%s\n' "$VERSION"; fi
                return ;;
            check|menu|post-install|locales|upgrade|guests|schedule|self-update)
                [ -z "$action" ] || { fail 2 usage 'Une seule action à la fois.'; return 2; }; action=$arg ;;
            --install) install=true ;; --with-update) with_update=true ;;
            --homelab)
                [ "$homelab" = false ] || { fail 2 usage 'Profil Homelab répété.'; return 2; }
                homelab=true ;;
            --upgrade-host) upgrade_host=true ;; --hide-nag) hide_nag=true ;;
            --disable-ha) disable_ha=true ;; --reboot-if-needed) reboot_needed=true ;;
            --at|--day)
                [ -n "${1:-}" ] || { fail 2 usage 'Valeur de planning manquante.'; return 2; }
                if [ "$arg" = --at ] && [ -z "$at" ]; then at=$1
                elif [ "$arg" = --day ] && [ -z "$day" ]; then day=$1
                else fail 2 usage 'Option de planning répétée.'; return 2; fi
                shift ;;
            --auto) auto=true ;;
            --backup)
                if [ -n "$backup" ] || ! valid_backup "${1:-}"; then
                    fail 2 backup 'Une seule option --backup STOCKAGE:HEURES (1 à 720).'; return 2
                fi
                backup=$1; shift ;;
            --include|--exclude)
                valid_list "${1:-}" || { fail 2 selectors 'Liste invalide. Voir --help.'; return 2; }
                if [ "$arg" = --include ] && [ -z "$include" ]; then include=$1
                elif [ "$arg" = --exclude ] && [ -z "$exclude" ]; then exclude=$1
                else fail 2 usage 'Une seule liste par option.'; return 2; fi
                shift ;;
            --plan|--apply|--check|--fix|--locales) [ -z "$mode" ] || { fail 2 usage 'Choisir un seul mode.'; return 2; }; mode=${arg#--} ;;
            --yes) yes=true ;;
            --json) : ;; --no-color) color=never ;;
            --color)
                case ${1:-} in auto|always|never) color=$1; shift ;; *) fail 2 usage 'Couleur : auto, always ou never.'; return 2 ;; esac ;;
            *) fail 2 usage 'Argument inconnu. Voir --help.'; return 2 ;;
        esac
    done
    colors
    role=$(local_role); os=$(detect_os '')
    if [ "$argc" = 0 ] && menu_terminal && menu_supported; then
        action=menu
    fi
    if [ "$upgrade_host" = true ] || [ "$hide_nag" = true ] || [ "$disable_ha" = true ] || [ "$reboot_needed" = true ]; then
        if [ "$action" != post-install ] || [ "$homelab" = true ]; then
            fail 2 usage 'Options individuelles réservées à post-install sans --homelab.'; return 2
        fi
    fi
    if [ "$homelab" = true ]; then
        [ "$action" = post-install ] || { fail 2 usage '--homelab exige post-install.'; return 2; }
        # Raccourci uniquement sans mode explicite : --plan ne peut jamais écrire.
        if [ "$yes" = true ] && [ -z "$mode" ]; then mode=apply; fi
    fi
    if [ "$reboot_needed" = true ] && [ "$upgrade_host" = false ]; then
        fail 2 usage '--reboot-if-needed exige --upgrade-host.'; return 2
    fi
    if [ "$action" != schedule ] && { [ -n "$at$day" ] || [ "$install" = true ] || [ "$with_update" = true ]; }; then
        fail 2 usage 'Options de planning réservées à schedule.'; return 2
    fi
    case $action:$mode in
        locales:|locales:check|locales:fix|guests:locales) ;;
        locales:*|*:check|*:fix|*:locales) fail 2 usage 'Mode incompatible avec la commande.'; return 2 ;;
    esac
    if [ -n "$backup" ]; then
        case $action:$mode in guests:plan|guests:apply|schedule:*) ;; *) fail 2 backup 'Réservé aux plans et applications PVE.'; return 2 ;; esac
    elif [ "$mode" = apply ] && { [ "$auto" = true ] || { [ "$action" = guests ] && [ "$yes" = true ]; }; }; then
        fail 2 backup_required 'Sur PVE, --apply avec --auto ou --yes exige --backup STOCKAGE:HEURES.'; return 2
    fi
    if [ "$yes" = true ] && [ "$mode" != apply ] && [ "$mode" != fix ] && [ "$install" = false ]; then
        fail 2 usage '--yes exige --apply, --fix ou --install.'; return 2
    fi
    if [ "$action" != guests ] && [ "$action" != schedule ] && { [ -n "$include$exclude" ] || [ "$auto" = true ]; }; then
        fail 2 usage 'Les filtres sont réservés aux invités PVE.'; return 2
    fi
    case ${action:-check} in
        menu)
            # En CLI, le processus qui reçoit HUP/TERM doit lui-même restaurer
            # le terminal. N'isoler que les traps d'un appelant ayant sourcé le fichier.
            if [ "${BASH_SOURCE:-$0}" != "$0" ] && [ -n "$(trap -p EXIT HUP INT TERM)" ]; then
                (interactive_menu)
            else
                interactive_menu
            fi ;;
        post-install) post_install "${mode:-plan}" ;;
        locales)
            [ -n "${BASH_VERSION:-}" ] || { fail 3 bash_required 'Utiliser Bash pour les locales.'; return 3; }
            if [ "$mode" = fix ] && [ "$yes" != true ] && { [ "$json" = true ] || ! [ -t 0 ] || ! [ -t 1 ]; }; then
                fail 2 confirmation 'Hors terminal : locales --fix --yes.'; return 2
            fi
            locales_action '' ;;
        self-update) self_update ;;
        schedule)
            if [ "$yes" = false ] && { [ "$install" = true ] || [ "$mode" = apply ]; }; then
                fail 2 confirmation 'Un planning actif ou avec application exige --yes.'; return 2
            fi
            schedule ;;
        guests)
            if [ -n "$mode" ] && [ -z "$include" ] && [ "$auto" = false ]; then
                fail 2 selection_required 'Choisir --include ou --auto. Une exclusion seule ne suffit pas.'; return 2
            fi
            guests ;;
        check) [ -z "$mode" ] || { fail 2 usage 'check est toujours en lecture seule.'; return 2; }; check_local ;;
        upgrade)
            [ -n "${BASH_VERSION:-}" ] || { fail 3 bash_required 'Utiliser Bash pour APT.'; return 3; }
            mode=${mode:-plan}; local_upgrade ;;
    esac
}

if [ "${BASH_SOURCE:-$0}" = "$0" ]; then main "$@"; fi
