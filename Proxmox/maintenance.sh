#!/usr/bin/env bash
# maintenance.sh — Bilan Linux et maintenance prudente des invités PVE.
# Usage : ./maintenance.sh [check] [--json] ; voir --help pour les actions.
# Diagnostic : Bash 4+ ou BusyBox ash (pipefail), df/awk. Ni réseau ni root requis.
# Maintenance : Bash, APT et dpkg sur Debian/Ubuntu, coreutils, flock. Sur PVE :
# pvesh, pct, qm et Perl/JSON::PP ; VM avec QEMU Guest Agent. Aucun SSH ni reboot.
# Options : cron/logger avec --install ; gpgv et curl ou GNU wget pour GitHub.
# Variables facultatives : NO_COLOR, TERM. Ne jamais charger de configuration shell.
# Sorties : 0 bilan/succès ; 1 erreur d'exécution ; 2 usage ; 3 opération refusée.
set -euo pipefail
VERSION=0.2.1

usage() {
    if [ "$json" = true ]; then
        printf '{"version":"%s","default":"check","commands":' "$VERSION"
        printf '%s' '{"check":[],"upgrade":["--plan","--apply","--yes"],'
        printf '%s' '"guests":["--auto","--include","--exclude","--plan","--apply","--yes"],'
        printf '%s' '"schedule":["--at","--day","--auto","--include","--exclude","--plan","--apply","--with-update","--install","--yes"],'
        printf '%s' '"self-update":["--plan","--apply","--yes"]},"global":["--help","--version","--color","--no-color","--json"],'
        printf '%s' '"selectors":"101,120-130,name:db,tag:web,type:ct,type:vm","auto_tag":"maint-auto","deny_tags":["critical","no-maint"],'
        printf '%s' '"rules":["--apply requires --yes in JSON","guests --plan/--apply requires --include or --auto","schedule --at HH:MM is a preview until --install --yes"],'
        printf '%s\n' '"exit_codes":{"0":"ok","1":"failed","2":"usage","3":"refused"}}'
        return
    fi
    cat <<'HELP'
Usage : ./maintenance.sh [check|upgrade|guests|schedule|self-update] [options]

  check                  Bilan local en lecture seule (par défaut, sans root).
  upgrade                Simuler APT localement dans un CT/une VM Debian ou Ubuntu.
  guests                 Inventaire du nœud PVE local seulement (root, pvesh, Perl).
  --include LISTE        ID, plage, nom, tag, type ; union des critères exacts.
  --exclude LISTE        Prioritaire. Ex. 101,120-130,name:db,tag:prod,type:vm
  --auto                 Seulement le tag maint-auto, en plus des autres filtres.
                         --plan/--apply exigent --include ou --auto sur l’hôte.
                         Jamais de démarrage, SSH, invité HA, verrouillé, protégé,
                         modèle ou tag critical/no-maint. CT : pct ; VM : qm + QGA.
  --plan                 Simulation sans actualiser les index APT.
  --apply                Actualiser, simuler puis appliquer après confirmation.
  --yes                  Confirmer --apply sans saisie (obligatoire en JSON/cron).
                         Sauvegarde préalable indispensable. Aucun reboot demandé.
                         Un paquet sensible bloque le lot, même avec --yes.
                         Bash, APT, dpkg, awk ; application : root et flock.

  schedule --at HH:MM    Aperçu cron local ; simulation par défaut. PVE : --auto.
  --day daily|mon|tue|wed|thu|fri|sat|sun   Heure locale, daily par défaut.
  --apply --yes          Programmer les mises à jour APT plutôt que le bilan.
  --with-update          Ajouter la mise à jour signée du script après le passage.
  --install --yes        Écrire /etc/cron.d/proxmox-maintenance, sans écrasement.
  self-update            Vérifier GitHub Raw, ajouter --apply --yes pour remplacer.
                         Copie root /usr/local/sbin/proxmox-maintenance.sh, gpgv,
                         clé dédiée /etc/proxmox-maintenance.gpg obtenue séparément.
  --json                 Une réponse machine, sans couleur ni question.
  --color auto|always|never, --no-color   NO_COLOR reste prioritaire.
  -h, --help             Cette aide.    --version   Version du script.

Exemples (sur un hôte Proxmox VE) :
  ./maintenance.sh guests --include type:ct,tag:web --exclude 110-120 --plan
  ./maintenance.sh guests --auto --exclude tag:prod --plan --json
  ./maintenance.sh guests --include 101 --apply
  ./maintenance.sh schedule --auto --at 03:15 --day sun --exclude tag:prod

Sorties : 0 bilan/succès (lire les alertes) ; 1 échec ; 2 usage ; 3 refus.
HELP
}

colors() {
    green='' yellow='' red='' blue='' reset=''
    if [ "$json" = false ] && [ -z "${NO_COLOR:-}" ] &&
        { [ "$color" = always ] || { [ "$color" = auto ] && [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; }; }; then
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
    if [ "$json" = true ]; then printf ']}\n'; else
        printf '\nAucune modification. '
        case $role:$os in
            pve-host:*) printf 'Voir les CT et VM : %sguests%s (root). ' "$blue" "$reset" ;;
            lxc:debian|lxc:ubuntu|vm:debian|vm:ubuntu) printf 'Simuler APT : %supgrade --plan%s. ' "$blue" "$reset" ;;
        esac
        printf 'Options : %s--help%s\n' "$blue" "$reset"
    fi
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
        if ($2 ~ /^(docker|moby-|containerd|runc|podman|cri-o|lxc|linux-|pve-|proxmox|qemu|zfs|ceph|postgresql|mariadb|mysql|redis|valkey|mongodb|nginx|apache2|caddy|traefik|haproxy|openssh|systemd|libsystemd|nftables|iptables|ufw|wireguard|tailscale|cron|postfix|fail2ban|grafana|prometheus|libc6|libssl|grub|initramfs)/) sensitive=$2
    }
    END {
        if (bad || summaries!=1 || count+0!=updates) exit 1
        print (sensitive?"sensitive":count?"planned":"current"), updates, held, (sensitive?sensitive:count?sample:"-")
    }'
}

# Vérifier aussi les archives juste avant dpkg. Si les index changent entre
# simulation et application, refuser un paquet/version absent du plan validé.
apply_plan() {
    local PM_ALLOWED
    PM_ALLOWED=$(printf '%s\n' "$1" | awk '/^Inst / {sub(/:.*/,"",$2); print $2 "=" substr($4,2)}') || return 1
    [ -n "$PM_ALLOWED" ] || return 1
    export PM_ALLOWED DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
    shift
    # shellcheck disable=SC2016 # Le hook est interprété par APT, pas par ce shell.
    apt-get "$@" -y -o Dpkg::Options::=--force-confold -o 'DPkg::Pre-Install-Pkgs::=set -eu
        while IFS= read -r deb; do
            name=$(dpkg-deb -f "$deb" Package)
            ver=$(dpkg-deb -f "$deb" Version)
            printf "%s\n" "$PM_ALLOWED" | grep -Fxq -- "$name=$ver" || exit 1
        done' upgrade </dev/null >/dev/null 2>&1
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
        if apply_plan "$simulation" "$@" && audit=$(dpkg --audit 2>&1) && [ -z "$audit" ]; then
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
        NF==5 && $1~/^(planned|current|applied|sensitive|privileges|lock|disk|audit|refresh_failed|unsafe_plan|apply_failed|unsupported)$/ &&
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
        confirm_apply 'Appliquer les mises à jour dans cet invité ?' || { fail 2 confirmation 'Annulé. Hors terminal : --apply --yes.'; return 2; }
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

guest_payload() {
    # Liste fermée de fonctions locales : ni source distant ni concaténation
    # de noms/tags dans du code. Rôle et mode sont des arguments positionnels.
    printf '%s\n' 'set -euo pipefail'
    declare -f detect_os detect_role local_role disk_stats disk_ok is_root reboot_flag lock_run parse_plan apply_plan worker || return 1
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
                die unless $r->{exited} && defined($r->{exitcode}) && $r->{exitcode} eq "0" &&
                    !$r->{"out-truncated"} && !$r->{"err-truncated"} && !$r->{signal};
                print $r->{"out-data"};' 2>/dev/null
    fi
}

reason_label() {
    case $1 in
        selected) echo 'retenu' ;; excluded) echo 'exclusion explicite' ;; not_auto) echo 'sans tag maint-auto' ;;
        not_included) echo 'hors sélection' ;; stopped) echo 'non actif' ;; template) echo 'modèle' ;;
        protected) echo 'protection PVE ou tag no-maint/critical' ;; ha) echo 'haute disponibilité' ;;
        locked) echo 'verrou PVE (sauvegarde, migration…)' ;; no_agent) echo 'QEMU Guest Agent non activé' ;;
        changed) echo 'état, configuration ou quorum modifié' ;; unverified) echo 'contrôles PVE incomplets' ;;
        halted) echo 'lot interrompu après erreur' ;;
    esac
}

guests() {
    local node data rows='' id kind name tags reason digest decision report sep='' read_only=true
    local outcome=0 selected=0 ids='' total=0 tint
    if [ "$role" != pve-host ] || ! is_root || [ -z "${BASH_VERSION:-}" ]; then
        fail 3 host_required 'Hôte PVE confirmé, Bash et root requis. Aucun invité contacté.'; return 3
    fi
    if [ "$mode" = apply ]; then
        lock_run host || { fail 3 lock 'Autre maintenance en cours ou verrou impossible.'; return 3; }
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
        report=''; tint=$yellow
        if [ "$reason" = selected ]; then
            if [ -z "$mode" ]; then tint=$green
            elif [ "$outcome" = 1 ] && [ "$mode" = apply ]; then reason=halted
            elif ! still_selected; then reason=changed
            elif ! report=$(run_guest) || ! valid_report "$report"; then report='unconfirmed 0 0 - false'
            fi
        fi
        case $reason in changed|unverified) if [ "$outcome" = 0 ]; then outcome=3; fi ;; esac
        if [ "$json" = true ]; then
            printf '%s{"id":%s,"type":"%s","name":"%s","tags":"%s","reason":"%s"' "$sep" "$id" "$kind" "$name" "$tags" "$reason"
            if [ -n "$report" ]; then printf ','; show_report "$report"; fi
            printf '}'; sep=,
        else
            printf '  %s %-6s %-18s ' "$kind" "$id" "$name"
            if [ -n "$report" ]; then show_report "$report"; else printf '%s%s%s · %s\n' "$tint" "$(reason_label "$reason")" "$reset" "$tags"; fi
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
    local hour minute dow job line installed_now=false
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
            if [ -n "$exclude" ]; then job="$job --exclude $exclude"; fi ;;
        lxc:debian|lxc:ubuntu|vm:debian|vm:ubuntu)
            if [ "$auto" = true ] || [ -n "$include$exclude" ]; then fail 2 filters 'Pas de filtre PVE dans un invité.'; return 2; fi
            job="$TARGET upgrade" ;;
        *) fail 3 unsupported 'Planification réservée à PVE ou aux invités Debian/Ubuntu confirmés.'; return 3 ;;
    esac
    if [ "$mode" = apply ]; then job="$job --apply --yes"; else job="$job --plan"; fi
    job="$job --json"
    if [ "$with_update" = true ]; then job="$job ; $TARGET self-update --apply --yes --json"; fi
    line="${minute#0} ${hour#0} * * $dow root ( $job ) 2>&1 | /usr/bin/logger -S 65536 -t proxmox-maintenance"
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

main() {
    local role os arg action='' json=false color=auto
    local mode='' yes=false include='' exclude='' auto=false
    local at='' day='' install=false with_update=false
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
            check|upgrade|guests|schedule|self-update)
                [ -z "$action" ] || { fail 2 usage 'Une seule action à la fois.'; return 2; }; action=$arg ;;
            --install) install=true ;; --with-update) with_update=true ;;
            --at|--day)
                [ -n "${1:-}" ] || { fail 2 usage 'Valeur de planning manquante.'; return 2; }
                if [ "$arg" = --at ] && [ -z "$at" ]; then at=$1
                elif [ "$arg" = --day ] && [ -z "$day" ]; then day=$1
                else fail 2 usage 'Option de planning répétée.'; return 2; fi
                shift ;;
            --auto) auto=true ;;
            --include|--exclude)
                valid_list "${1:-}" || { fail 2 selectors 'Liste invalide. Voir --help.'; return 2; }
                if [ "$arg" = --include ] && [ -z "$include" ]; then include=$1
                elif [ "$arg" = --exclude ] && [ -z "$exclude" ]; then exclude=$1
                else fail 2 usage 'Une seule liste par option.'; return 2; fi
                shift ;;
            --plan|--apply) [ -z "$mode" ] || { fail 2 usage 'Choisir --plan ou --apply.'; return 2; }; mode=${arg#--} ;;
            --yes) yes=true ;;
            --json) : ;; --no-color) color=never ;;
            --color)
                case ${1:-} in auto|always|never) color=$1; shift ;; *) fail 2 usage 'Couleur : auto, always ou never.'; return 2 ;; esac ;;
            *) fail 2 usage 'Argument inconnu. Voir --help.'; return 2 ;;
        esac
    done
    colors
    role=$(local_role); os=$(detect_os '')
    if [ "$action" != schedule ] && { [ -n "$at$day" ] || [ "$install" = true ] || [ "$with_update" = true ]; }; then
        fail 2 usage 'Options de planning réservées à schedule.'; return 2
    fi
    if [ "$yes" = true ] && [ "$mode" != apply ] && [ "$install" = false ]; then fail 2 usage '--yes exige --apply ou --install.'; return 2; fi
    if [ "$action" != guests ] && [ "$action" != schedule ] && { [ -n "$include$exclude" ] || [ "$auto" = true ]; }; then
        fail 2 usage 'Les filtres sont réservés aux invités PVE.'; return 2
    fi
    case ${action:-check} in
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
