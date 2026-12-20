#!/usr/bin/env bash
# Nœud jetable : fichiers dans mktemp, sondes et effets système doublés.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export LC_ALL=C
POST_ROOT=$root/node
PENDING_DIR=$POST_ROOT/var/lib/proxmox-maintenance
apt=$POST_ROOT/etc/apt
parts=$apt/sources.list.d
log=$root/actions
managed=$parts/proxmox-maintenance.sources
ln() {
    if [[ $blocked == collision && ${!#} == "$managed" ]]; then
        cp -- "$3" "$managed" || return 1
        stat -c '%d:%i' "$managed" > "$root/third"
    fi
    command ln "$@"
}
cmp() {
    if [[ $blocked == verify && ${2:-} == "$managed" && ${3:-} == */after/sources.list.d/* ]]; then
        touch "$root/verified"; return 1
    fi
    command cmp "$@"
}
blocked='' sub=notfound pve=9.3.1
local_role() { if [[ $blocked == role ]]; then echo lxc; else echo pve-host; fi; }
detect_os() { echo debian; }
is_root() { [[ $blocked != privileges ]]; }
trusted_path() { [[ $1 == "$POST_ROOT"/* && ! -L $1 && $blocked != trust ]]; }
lock_run() {
    if [[ $blocked == drift ]]; then sub=active; fi
    [[ $1 == host && $blocked != lock ]]
}
disk_ok() { [[ $blocked != disk ]]; }
reboot_flag() { echo "${system_reboot:-false}"; }
pveversion() { echo "pve-manager/$pve/abcdef01 (running kernel: 7.0.0-pve)"; [[ $blocked != version ]]; }
dpkg-query() {
    if [[ $1 == -S ]]; then echo "proxmox-widget-toolkit: $2"; else echo 'ii 9.3.0'; fi
}
dpkg() { [[ $1 == --audit && $blocked != audit ]]; }
service_state() { case $1 in corosync) echo inactive ;; *) echo active ;; esac; }
pve_get() {
    case $1 in
        /cluster/status)
            if [[ $blocked == cluster ]]; then echo '[{"type":"node","local":1,"online":1,"name":"pve","nodeid":1},{"type":"cluster","quorate":1}]'
            else echo '[{"type":"node","local":1,"online":1,"name":"pve","nodeid":0}]'; fi ;;
        /nodes/pve/subscription) printf '{"status":"%s","serverid":"never-display"}\n' "$sub"; [[ $blocked != subscription ]] ;;
        /cluster/resources) [[ $2 == --type && $3 == vm ]] || return 1
            if [[ $blocked == guests ]]; then echo '[{"vmid":101,"status":"stopped"}]'; else echo '[]'; fi ;;
        /cluster/ha/resources) if [[ $blocked == ha ]]; then echo '[{}]'; else echo '[]'; fi ;;
        /nodes/pve/tasks) [[ $2 == --source && $3 == active && $4 == --limit && $5 == 50 ]] || return 1
            case $blocked in
                tasks) echo '[{"type":"vzdump"}]' ;;
                terminal) echo '[{"type":"vncshell"}]' ;;
                *) echo '[]' ;;
            esac ;;
        /storage) if [[ $blocked == ceph ]]; then echo '[{"type":"rbd"}]'; else echo '[{"type":"dir"}]'; fi ;;
        *) return 98 ;;
    esac
}
apt-get() {
    printf '%s\n' "$*" >> "$log"
    case " $* " in
        *' update '*)
            if [[ $blocked == replaced ]]; then
                cp "$managed" "$managed.new" && mv "$managed.new" "$managed" || return 1
                stat -c '%d:%i' "$managed" > "$root/replaced"
                return 1
            fi
            if [[ $blocked == concurrent ]]; then echo '# modification simultanée' >> "$parts/vendor.sources"; return 1; fi
            [[ $blocked != refresh ]] ;;
        *' -s check '*) [[ $blocked != dependencies ]] ;;
        *' -s dist-upgrade '*)
            if [[ ! -e $root/node/updated ]]; then printf '%s\n' "$upgrade_plan"; else echo "$clean"; fi ;;
        *' dist-upgrade '*)
            [[ $* == *--no-remove* && $* == *' -y '* && $* == *'DPkg::Pre-Install-Pkgs'* && $DEBIAN_FRONTEND == noninteractive && $blocked != apply ]] || return 97
            touch "$POST_ROOT/updated"
            if [[ $blocked == late ]]; then touch "$POST_ROOT/etc/pve/corosync.conf"; fi ;;
        *) return 96 ;;
    esac
}
systemctl() {
    case " $* " in
        *' disable '*) [[ $* != *--now* && $blocked != disable ]] || return 1; echo "systemctl $*" >> "$log"; touch "$POST_ROOT/disabled" ;;
        *' is-enabled '*) if [[ -e $POST_ROOT/disabled ]]; then echo disabled; return 1; else echo enabled; fi ;;
        *) return 96 ;;
    esac
}
shutdown() { [[ $1 == -r && $2 == +1 ]] && echo shutdown >> "$log"; }
reboot() { echo reboot >> "$log"; return 96; }
fixture() {
    rm -rf -- "$root/node"
    mkdir -p "$parts" "$POST_ROOT"/{etc/pve,usr/share/keyrings,var/lib}
    printf 'ID=debian\nVERSION_ID="13"\nVERSION_CODENAME=trixie\n' > "$POST_ROOT/etc/os-release"
    printf 'fixture\n' | tee "$POST_ROOT/usr/share/keyrings/"{debian,proxmox}-archive-keyring.gpg >/dev/null
    cat > "$parts/vendor.sources" <<'SOURCES'
# admin: garder ce commentaire et cette entrée Debian
Types: deb deb-src
URIs: http://deb.debian.org/debian/
Suites: trixie trixie-updates
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: https://enterprise.proxmox.com/debian/pve
Suites: trixie
Components: pve-enterprise
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg

Types: deb
URIs: https://enterprise.proxmox.com/debian/ceph-tentacle
Suites: trixie
Components: enterprise
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
SOURCES
    cp "$parts/vendor.sources" "$root/original"
    : > "$log"
}
run() {
    local want=$1 rc=0; shift
    main "$@" --json </dev/null > "$root/result" 2> "$root/err" || rc=$?
    if [[ $rc != "$want" ]] || ! jq -es 'length==1 and (.[0]|type=="object")' "$root/result" >/dev/null; then
        printf 'Échec %s (%s) : attendu %s, reçu %s\n' "$*" "$blocked" "$want" "$rc" >&2
        awk 'NR<6' "$root/result" "$root/err" >&2; exit 1
    fi
    ! grep -q 'never-display' "$root/result" "$root/err" || exit 1
    if [[ $want != 0 ]]; then jq -e --argjson rc "$want" '.error and .code==$rc' "$root/result" >/dev/null; fi
}
# Les mêmes doubles protègent aussi les tests avec un vrai pseudo-terminal.
web_fixture() {
    mkdir -p "${ui%/*}"
    cat > "$ui" <<'JS'
const sample = { checked_command: function (orig_cmd) {
    Proxmox.Utils.API2Request({ url: '/nodes/localhost/subscription',
        success: function (response, opts) {
            let res = response.result;
            if (res === null || res === undefined || !res ||
                res.data.status.toLowerCase() !== 'active') {
                Ext.Msg.show({ title: gettext('No valid subscription') });
            } else { orig_cmd(); }
        }
    });
} };
JS
}
ui=$POST_ROOT/usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js
if [[ ${1:-} == --tty ]]; then
    shift
    fixture; web_fixture
    clean='0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
    upgrade_plan=$clean
    case ${SCENARIO:-} in
        drift) blocked=drift ;;
        refused) blocked=guests ;;
        pending) mkdir -p "$PENDING_DIR"; touch "$PENDING_DIR/pending" ;;
        nonroot) blocked=privileges ;;
        guest) blocked=role ;;
        custom) system_reboot=true ;;
        small) stty rows 14 cols 44 ;;
        enterprise) sub=active ;;
    esac
    status=0
    case ${SCENARIO:-} in
        confirmed|repos|inventory|help|quit|cancel|custom) main "$@" ;;
        *) main "$@" || status=$? ;;
    esac
    if [[ ${SCENARIO:-} == confirmed ]]; then
        [[ -e $POST_ROOT/disabled && -s $log ]] && grep -q 'notfound' "$ui" && grep -q ' -s dist-upgrade' "$log" || exit 80
    elif [[ ${SCENARIO:-} == repos ]]; then
        [[ ! -e $POST_ROOT/disabled && -s $log ]] && ! grep -q 'notfound' "$ui" && ! grep -Eq 'dist-upgrade|shutdown' "$log" || exit 81
    elif [[ ${SCENARIO:-} == custom ]]; then
        [[ -e $POST_ROOT/disabled ]] && ! grep -q 'notfound' "$ui" && grep -q ' -s dist-upgrade' "$log" && grep -qx shutdown "$log" || exit 84
    else
        [[ ! -e $POST_ROOT/disabled && ! -e $managed && ! -s $log ]] && cmp "$root/original" "$parts/vendor.sources" || exit 82
        if [[ ${SCENARIO:-} != pending && -e $PENDING_DIR ]]; then exit 83; fi
    fi
    exit "$status"
fi
fixture
run 0 post-install
jq -e '.action=="post-install" and .read_only and .status=="planned" and .channel=="no-subscription" and .ceph=="tentacle" and (.changes|index("add-trixie-security")) and (.changes|index("disable-pve-enterprise")) and .backup==null' "$root/result" >/dev/null
[[ $(main post-install --plan --no-color </dev/null) == *'aucune écriture'* ]]
main --help --json | jq -e '.commands["post-install"] | index("--apply")' >/dev/null
run 2 post-install --apply
run 2 post-install --apply --auto --yes
run 2 post-install --yes
run 2 post-install --fix
run 2 post-install --backup vault:12 --plan
for blocked in role privileges lock disk audit version cluster subscription guests ha tasks ceph trust; do
    run 3 post-install --apply --yes
done
blocked=''
for sub in invalid expired suspended new unknown; do run 3 post-install --apply --yes; done
sub=notfound
pve=8.4.0 run 3 post-install
pve=10.0.0 run 3 post-install
mkdir -p "$PENDING_DIR"; touch "$PENDING_DIR/pending"; run 3 post-install --apply --yes; rm "$PENDING_DIR/pending"
touch "$POST_ROOT/etc/pve/corosync.conf"; run 3 post-install --apply --yes; rm "$POST_ROOT/etc/pve/corosync.conf"
[[ ! -s $log ]]; cmp "$root/original" "$parts/vendor.sources"
echo 'Post-installation : aide, plan sans effets, refus hôte et abonnement OK'

run 0 post-install --apply --yes
jq -e '.status=="applied" and (.read_only|not) and .web_notice=="unchanged" and .ha=="unchanged" and .upgrade=="skipped" and .reboot=="skipped"' "$root/result" >/dev/null
backup_path=$(jq -er .backup "$root/result")
[[ $backup_path == "$PENDING_DIR"/post-* && $(stat -c %a "$backup_path") == 700 ]]
cmp "$root/original" "$backup_path/before/sources.list.d/vendor.sources"
grep -qx '# admin: garder ce commentaire et cette entrée Debian' "$parts/vendor.sources"
[[ $(grep -c '^Enabled: no' "$parts/vendor.sources") == 2 ]]
grep -qx 'Types: deb deb-src' "$parts/vendor.sources"
grep -qx 'Suites: trixie-security' "$parts"/*.sources
grep -qx 'Components: pve-no-subscription' "$parts"/*.sources
grep -qx 'Components: no-subscription' "$parts"/*.sources
grep -qx 'Components: pve-test' "$parts"/*.sources
grep -q 'APT::Update::Error-Mode=any.* update$' "$log"
if grep -Eq ' -y |systemctl|shutdown|reboot' "$log"; then exit 1; fi
# Le vrai parseur APT vérifie les strophes, hors réseau et sans installation.
# shellcheck disable=SC2016 # Variable du format d’APT, pas du shell.
/usr/bin/apt-get -o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts="$parts" -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= indextargets --no-release-info --format '$(URI)' > "$root/targets"
grep -q '/pve-no-subscription/' "$root/targets"; grep -q '/trixie-security/' "$root/targets"
if grep -Eq 'enterprise.proxmox.com|/pve-test/' "$root/targets"; then exit 1; fi
cp -a "$apt" "$root/first"
run 0 post-install --apply --yes
jq -e '.changes==[] and .backup==null' "$root/result" >/dev/null
diff -r "$root/first" "$apt"
echo 'Post-installation : strophes, sauvegarde, vrai parseur APT, idempotence OK'

fixture
sub=active run 0 post-install --apply --yes
jq -e '.channel=="enterprise"' "$root/result" >/dev/null
cmp "$root/original" "$parts/vendor.sources"
if grep -q 'pve-no-subscription' "$parts"/*.sources; then exit 1; fi
fixture
printf '%s\n' 'deb http://download.proxmox.com/debian/pve trixie pve-test' > "$apt/sources.list"
run 0 post-install --apply --yes
grep -q '^#' "$apt/sources.list"
fixture
for bad in 'deb https://mirror.example.invalid/repo trixie main' 'deb http://deb.debian.org/debian bookworm main' 'deb [trusted=yes] http://deb.debian.org/debian trixie-security main' 'deb http://deb.debian.org/debian trixie main' 'invalid'; do
    printf '%s\n' "$bad" > "$parts/custom.list"
    run 3 post-install --apply --yes
    [[ $(<"$parts/custom.list") == "$bad" ]]
done
rm "$parts/custom.list"; ln -s "$root/original" "$parts/symlink.sources"
run 3 post-install --apply --yes; rm "$parts/symlink.sources"
rm "$POST_ROOT/usr/share/keyrings/proxmox-archive-keyring.gpg"
run 3 post-install --apply --yes
cmp "$root/original" "$parts/vendor.sources"; [[ ! -s $log ]]
fixture
blocked=refresh run 1 post-install --apply --yes
jq -e '.error=="refresh_failed" and .restored and .backup' "$root/result" >/dev/null
cmp "$root/original" "$parts/vendor.sources"
[[ $(du -a "$parts" | wc -l) == 2 ]]
echo 'Post-installation : Enterprise conservé, dépôts ambigus refusés, retour arrière OK'

# sources.list est traité avant la création, vendor.sources après.
for blocked in collision verify; do
    fixture
    echo 'deb http://download.proxmox.com/debian/pve trixie pve-test' > "$apt/sources.list"
    cp "$apt/sources.list" "$root/list"
    run 1 post-install --apply --yes
    jq -e '.error=="write_failed"' "$root/result" >/dev/null
    cmp "$root/list" "$apt/sources.list"; cmp "$root/original" "$parts/vendor.sources"
    [[ ! -s $log ]]
    if [[ $blocked == collision ]]; then
        cmp "$(jq -r .backup "$root/result")/after/sources.list.d/proxmox-maintenance.sources" "$managed"
        [[ $(stat -c '%d:%i' "$managed") == "$(<"$root/third")" && -s $PENDING_DIR/post-install.pending ]]
        jq -e '.restored==false' "$root/result" >/dev/null
    else
        [[ -f $root/verified && ! -e $managed && ! -e $PENDING_DIR/post-install.pending ]]
        jq -e '.restored' "$root/result" >/dev/null
    fi
done
blocked=''
fixture
blocked=replaced run 1 post-install --apply --yes
jq -e '.restored==false and .error=="refresh_failed"' "$root/result" >/dev/null
[[ -s $root/replaced && $(stat -c '%d:%i' "$managed") == "$(<"$root/replaced")" ]]
cmp "$root/original" "$parts/vendor.sources"
echo 'Post-installation : création concurrente et restauration du lot partiel OK'

# Le shell web Proxmox est lui-même une tâche vncshell, pas une migration.
fixture
blocked=terminal run 0 post-install
printf '%s\n' 'deb http://security.debian.org/debian-security trixie-security main contrib' > "$parts/security.list"
run 0 post-install --apply --yes
grep -q '^# deb ' "$parts/security.list"
grep -qx 'Components: main contrib' "$parts"/*.sources
run 0 post-install
jq -e '.changes==[]' "$root/result" >/dev/null
fixture
printf '%s\n' 'Types: deb' 'URIs: http://download.proxmox.com/debian/pve' 'Suites: trixie' 'Components: pve-no-subscription' 'Enabled: no' > "$parts/off.sources"
run 0 post-install --apply --yes
grep -qx 'Enabled: no' "$parts/off.sources"
grep -qx 'Components: pve-no-subscription' "$parts/proxmox-maintenance.sources"
fixture
printf 'VERSION_CODENAME=bookworm\n' >> "$POST_ROOT/etc/os-release"
run 3 post-install --apply --yes
fixture
mkdir -p "$PENDING_DIR"; touch "$PENDING_DIR/post-install.pending"
run 3 post-install --apply --yes
run 3 guests --include 101 --backup vault:12 --apply --yes
jq -e '.error=="pending"' "$root/result" >/dev/null
echo 'Post-installation : console web, migration ciblée, dépôt inactif et verrou commun OK'

fixture
for opt in --upgrade-host --hide-nag --disable-ha --reboot-if-needed; do
    run 2 check "$opt"; run 2 schedule --auto --at 01:30 "$opt"
done
run 2 post-install --reboot-if-needed
run 0 post-install --upgrade-host --disable-ha --reboot-if-needed
jq -e '.read_only and .upgrade=="planned" and .ha=="disable_on_boot" and .reboot=="if_needed"' "$root/result" >/dev/null
[[ ! -s $log ]]

clean='0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
upgrade_plan='1 upgraded, 1 newly installed, 0 to remove and 0 not upgraded.
Inst pve-manager [9.3.0] (9.3.1 pve [amd64])
Inst proxmox-kernel-6.8.12-9-pve-signed:amd64 (6.8.12-9 pve [amd64])
Conf proxmox-kernel-6.8.12-9-pve-signed:amd64 (6.8.12-9 pve [amd64])
Conf pve-manager (9.3.1 pve [amd64])'
helper_plan='1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.
Inst proxmox-kernel-helper [9.0] (9.1 pve [amd64])'
upgrade_plan=$helper_plan run 0 post-install --apply --yes --upgrade-host --reboot-if-needed
if grep -qx shutdown "$log"; then echo 'Redémarrage indu : proxmox-kernel-helper' >&2; exit 1; fi
jq -e '.upgrade=="applied" and .reboot=="not_needed" and (.reboot_required|not)' "$root/result" >/dev/null
fixture
system_reboot=true upgrade_plan=$helper_plan run 0 post-install --apply --yes --upgrade-host --reboot-if-needed
grep -qx shutdown "$log"
for pkg in proxmox-kernel-7.0 linux-image-amd64:amd64 linux-image-6.1.0-32-amd64-dbg; do
    [[ $(printf '%s\n' "${helper_plan/proxmox-kernel-helper/$pkg}" | post_parse_upgrade) == '1 false' ]]
done
for pkg in proxmox-kernel-6.8.12-9-pve pve-kernel-5.15.158-2-pve:amd64 linux-image-6.1.0-32-amd64:amd64 linux-image-6.12.38+deb13-amd64; do
    [[ $(printf '%s\n' "${helper_plan/proxmox-kernel-helper/$pkg}" | post_parse_upgrade) == '1 true' ]]
done
full() { run "$1" post-install --apply --yes --upgrade-host --disable-ha --reboot-if-needed; }
for plan in 'invalid' "${upgrade_plan/0 to remove/1 to remove}" "${upgrade_plan/1 newly/2 newly}" "${upgrade_plan/0 not upgraded/1 not upgraded}" "$upgrade_plan"$'\nRemv proxmox-ve'; do
    fixture
    upgrade_plan=$plan full 3
    if grep -Eq ' -y |systemctl|shutdown' "$log"; then exit 1; fi
done
fixture
blocked=apply full 1
[[ -s $PENDING_DIR/post-install.pending && ! -e $POST_ROOT/disabled ]]
if grep -q shutdown "$log"; then exit 1; fi
full 3
fixture
blocked=concurrent run 1 post-install --apply --yes
jq -e '.restored==false and .error=="refresh_failed"' "$root/result" >/dev/null
grep -qx '# modification simultanée' "$parts/vendor.sources"
[[ -f $PENDING_DIR/post-install.pending ]]
fixture
blocked=late full 1
[[ -s $PENDING_DIR/post-install.pending && ! -e $POST_ROOT/disabled ]]
if grep -q shutdown "$log"; then exit 1; fi
fixture
blocked=disable full 1
if grep -q shutdown "$log"; then exit 1; fi
fixture
run 0 post-install --apply --yes --upgrade-host
jq -e '.reboot=="skipped" and .reboot_required and .packages==2' "$root/result" >/dev/null
if grep -Eq 'systemctl|shutdown' "$log"; then exit 1; fi
fixture
blocked=dependencies full 3
if grep -Eq ' -y |systemctl|shutdown' "$log"; then exit 1; fi
fixture
blocked=refresh full 1
if grep -Eq ' -y |systemctl|shutdown' "$log"; then exit 1; fi
fixture
full 0
jq -e '.upgrade=="applied" and .ha=="disabled_on_boot" and .reboot=="scheduled"' "$root/result" >/dev/null
grep -q 'systemctl .*disable .*pve-ha-lrm .*pve-ha-crm .*corosync' "$log"
grep -qx shutdown "$log"
: > "$log"; full 0
jq -e '.upgrade=="current" and .reboot=="not_needed"' "$root/result" >/dev/null
if grep -Eq ' -y |shutdown' "$log"; then exit 1; fi
echo 'Post-installation : simulation dist-upgrade, échecs, HA différée, redémarrage explicite OK'

fixture
mkdir -p "${ui%/*}"
echo 'unexpected' > "$ui"
run 3 post-install --hide-nag --apply --yes
[[ ! -s $log ]]; cmp "$root/original" "$parts/vendor.sources"
web_fixture
cp "$ui" "$root/vendor.js"
sub=active run 3 post-install --hide-nag --apply --yes
run 0 post-install --hide-nag
cmp "$ui" "$root/vendor.js"
run 0 post-install --hide-nag --apply --yes
jq -e '.web_notice=="hidden"' "$root/result" >/dev/null
cmp "$root/vendor.js" "$(jq -r .backup "$root/result")/before/proxmoxlib.js"
grep -q 'notfound' "$ui"
cp "$ui" "$root/once.js"; run 0 post-install --hide-nag --apply --yes; cmp "$ui" "$root/once.js"
[[ ! -e $apt/apt.conf.d/no-nag-script ]]
echo 'Post-installation : rappel web facultatif, copie, format inconnu et second passage OK'

# --homelab est un profil unique du même moteur ; --yes seul ne doit jamais
# activer d'autres actions et ne peut pas contredire un --plan explicite.
fixture; web_fixture
# Un futur appel interne ne doit pas pouvoir contourner la confirmation du menu
# ni atteindre l'écriture avec un mode inconnu, même sans passer par main.
(
    role=pve-host os=debian json=true homelab=true yes=false action=menu
    for bad_mode in apply unexpected; do
        rc=0; post_install "$bad_mode" > "$root/result" || rc=$?
        [[ $rc == 2 && ! -s $log && ! -e $PENDING_DIR ]]
    done
)
run 0 post-install --homelab
jq -e '.profile=="homelab" and .read_only and .upgrade=="planned" and .web_notice=="hide" and .ha=="disable_on_boot" and .reboot=="if_needed"' "$root/result" >/dev/null
run 0 post-install --homelab --plan
main --help --json | jq -e '(.commands | has("menu")) and (.commands["post-install"] | index("--homelab"))' >/dev/null
run 2 post-install --homelab --apply
run 2 post-install --homelab --plan --yes
run 2 post-install --yes --homelab --plan
run 2 post-install --homelab --yes --hide-nag
run 2 post-install --homelab --yes --disable-ha
run 2 post-install --upgrade-host --homelab --yes
run 2 post-install --homelab --reboot-if-needed
run 2 post-install --homelab --homelab
run 2 schedule --auto --at 01:30 --homelab --yes
run 2 guests --homelab --yes
run 2 check --homelab
run 2 --homelab --yes
run 2 menu
run 2 menu --yes
run 2 menu --apply --yes
run 2 menu --homelab
blocked=guests run 3 post-install --homelab --yes
blocked=cluster run 3 post-install --homelab --yes
blocked=role run 3 post-install --homelab --yes
sub=expired run 3 post-install --homelab --yes
[[ ! -s $log && ! -e $POST_ROOT/disabled ]]; cmp "$root/original" "$parts/vendor.sources"
run 0 post-install --homelab --yes
jq -e '.profile=="homelab" and (.read_only|not) and .web_notice=="hidden" and .upgrade=="applied" and .ha=="disabled_on_boot" and .reboot=="scheduled"' "$root/result" >/dev/null
grep -qx shutdown "$log"
fixture
sub=active run 0 post-install --homelab --apply --yes
jq -e '.profile=="homelab" and .channel=="enterprise" and .web_notice=="unchanged" and .upgrade=="applied"' "$root/result" >/dev/null
[[ ! -e $ui ]]
fixture
run 0
jq -e '.read_only and .role=="pve-host"' "$root/result" >/dev/null
if main menu </dev/null > "$root/out" 2>&1; then exit 1; else [[ $? == 2 ]]; fi
if main menu --apply --yes </dev/null > "$root/out" 2>&1; then exit 1; else [[ $? == 2 ]]; fi
main </dev/null > "$root/out"
grep -q 'Diagnostic local' "$root/out"
if grep -q 'Votre choix' "$root/out"; then exit 1; fi
echo 'Homelab : aperçu, raccourci, refus, comportement Enterprise et mode agent OK'

# Le sous-processus de test ne peut lancer que notre suite en bac, jamais la CLI root.
terminal_case() {
    local want=$1 scenario=$2 answer=$3 args=$4 rc=0
    printf '%s' "$answer" | SCENARIO="$scenario" TERM="${5:-dumb}" NO_COLOR="${6-1}" SHELL=/bin/sh timeout 20 \
        script -qec "bash tests/post-install.test.sh --tty $args" /dev/null > "$root/tty" || rc=$?
    if [[ $rc != "$want" ]]; then printf 'Cas terminal : %s attendu %s, reçu %s\n' "$scenario" "$want" "$rc" >&2; exit 1; fi
}
terminal_case 0 quit $'\n' ''
grep -q 'Diagnostic local' "$root/tty"; grep -q '1.*Homelab' "$root/tty"
terminal_case 0 cancel $'1\nnon\n' menu
grep -q 'aucune écriture' "$root/tty"; grep -q 'Annulé' "$root/tty"
terminal_case 0 cancel $'1\n\n' ''
grep -q 'Annulé' "$root/tty"
terminal_case 0 confirmed $'1\nOUI\n' ''
[[ $(grep -c 'Taper OUI' "$root/tty") == 1 ]]
grep -q 'Redémarrage dans 1 min' "$root/tty"; grep -q 'HA et Corosync' "$root/tty"
grep -q 'Aucun redémarrage nécessaire' "$root/tty"
awk '/actualiser les index APT/{repos=NR} /Simuler après/{upgrade=NR} /Taper OUI/{ok=NR} END {exit !(repos && repos<upgrade && upgrade<ok)}' "$root/tty"
terminal_case 0 repos $'2\nOUI\n' menu
if grep -Eq 'HA et Corosync|Simuler après|Redémarrage dans 1 min' "$root/tty"; then exit 1; fi
terminal_case 0 inventory $'3\n' menu
grep -q 'Inventaire seul' "$root/tty"
terminal_case 0 help $'9\n4\n' menu
grep -q 'Choisir un chiffre' "$root/tty"; grep -q -- '--homelab' "$root/tty"
terminal_case 3 drift $'1\nOUI\n' menu
grep -q 'plan a changé' "$root/tty"
for scenario in refused pending nonroot; do
    terminal_case 3 "$scenario" $'1\nOUI\n' menu
    if grep -q 'Taper OUI' "$root/tty"; then exit 1; fi
done
for args in 'menu --yes' 'menu --plan' 'menu --apply --yes' 'menu --json'; do
    terminal_case 2 invalid $'1\nOUI\n' "$args"
    if grep -Eq 'Votre choix|Taper OUI' "$root/tty"; then exit 1; fi
done
for args in check --json 'post-install --homelab --plan'; do
    terminal_case 0 explicit $'1\nOUI\n' "$args"
    if grep -Eq 'Votre choix|Taper OUI' "$root/tty"; then exit 1; fi
done
terminal_case 0 guest $'P\n0\n' menu
grep -q 'CT LXC' "$root/tty"; grep -q 'Votre choix' "$root/tty"
if grep -Eq 'Homelab|Dépôts seuls|Taper OUI' "$root/tty"; then exit 1; fi
terminal_case 0 redirected $'1\nOUI\n' '2>/dev/null'
grep -q 'Diagnostic local' "$root/tty"
if grep -q 'Votre choix' "$root/tty"; then exit 1; fi
echo 'Menu PVE : diagnostic, confirmation unique, abandon, refus, dérive et TTY réel OK'

# Les touches passent par le pseudo-terminal et les mêmes doubles que la CLI.
tui_case() {
    terminal_case "$@" xterm-256color ''
    grep -Fq $'\e[?1049h' "$root/tty" || { echo 'Écran TUI absent' >&2; exit 1; }
    grep -Fq $'\e[?25h\e[?1049l' "$root/tty"
    if grep -q 'Votre choix' "$root/tty"; then exit 1; fi
}
tui_case 0 quit $'\n' ''
grep -q 'Diagnostic local' "$root/tty"; grep -q 'Personnaliser' "$root/tty"
tui_case 0 quit $'d\nq' menu
grep -q 'Revenir au menu' "$root/tty"
[[ $(grep -Fc $'\e[?1049h' "$root/tty") == 2 ]]
tui_case 0 quit $'\e[Bq' menu
tui_case 0 quit $'\e[1;2B\n' menu
if grep -q 'Taper OUI' "$root/tty"; then exit 1; fi
tui_case 0 confirmed $'\e[B\nOUI\n' ''
[[ $(grep -c 'Taper OUI' "$root/tty") == 1 ]]
awk '/\033\[\?1049l/{close_menu=NR} /aucune écriture/{plan=NR} /Taper OUI/{ok=NR} END {exit !(close_menu && close_menu<=plan && plan<ok)}' "$root/tty"
tui_case 0 repos $'\eOB\eOB\nOUI\n' menu
tui_case 0 inventory $'\e[A\eOA\n' menu
grep -q 'Inventaire seul' "$root/tty"
tui_case 0 help $'4\n' menu
grep -q -- '--homelab' "$root/tty"
tui_case 0 cancel $'1\noui\n' menu
grep -q 'Annulé' "$root/tty"
tui_case 3 drift $'1\nOUI\n' menu
grep -q 'plan a changé' "$root/tty"
tui_case 3 refused $'1\nOUI\n' menu
if grep -q 'Taper OUI' "$root/tty"; then exit 1; fi
echo 'TUI PVE : flèches, raccourcis, sortie avant le plan et confirmation unique OK'

# P : dépôts + options. Le redémarrage ne doit jamais activer la mise à niveau.
tui_case 0 custom $'p\n \e[B\e[B \e[B \nOUI\n' ''
grep -Fq '[x]' "$root/tty"; grep -q 'Redémarrage dans 1 minute' "$root/tty"
tui_case 0 repos $'P\n\e[A \nOUI\n' menu
tui_case 0 repos $'p\n \e[A \e[B \nOUI\n' menu
if grep -q 'Redémarrage dans 1 min' "$root/tty"; then exit 1; fi
tui_case 0 quit $'P\n q' ''
tui_case 3 enterprise $'p\n\e[B \nOUI\n' menu
grep -q 'Rappel web : abonnement' "$root/tty"
if grep -q 'Taper OUI' "$root/tty"; then exit 1; fi
echo 'TUI PVE : cases à cocher, dépendance du redémarrage et abandon sans effet OK'

terminal_case 0 quit $'\n' menu dumb ''
grep -q 'Votre choix' "$root/tty"; if grep -Fq $'\e[' "$root/tty"; then exit 1; fi
terminal_case 0 quit $'\n' menu xterm 1
grep -q 'Votre choix' "$root/tty"; if grep -Fq $'\e[' "$root/tty"; then exit 1; fi
terminal_case 0 quit $'\n' 'menu --no-color' xterm ''
grep -q 'Votre choix' "$root/tty"; if grep -Fq $'\e[' "$root/tty"; then exit 1; fi
terminal_case 0 small $'\n' menu xterm ''
grep -q 'Votre choix' "$root/tty"
terminal_case 0 quit $'\n' menu unknown ''
grep -q 'Votre choix' "$root/tty"; if grep -Fq $'\e[' "$root/tty"; then exit 1; fi
tui_case 0 guest $'p\nq' ''
grep -q 'CT LXC' "$root/tty"
if grep -Eq 'Homelab|Personnaliser|Dépôts seuls|Taper OUI' "$root/tty"; then exit 1; fi
for args in check --json 'post-install --homelab --plan' '2>/dev/null'; do
    terminal_case 0 explicit $'q\n' "$args" xterm ''
    if grep -Fq $'\e[?1049h' "$root/tty"; then exit 1; fi
done
echo 'TUI PVE : repli texte, invité et modes explicites OK'

# Interrompre read -s pendant la saisie : le curseur ET l'écho doivent revenir.
python3 - <<'PY'
import os, pty, select, signal, subprocess, termios, time

master, slave = pty.openpty()
before = termios.tcgetattr(slave)
env = dict(os.environ, SCENARIO='quit', TERM='xterm', NO_COLOR='')
proc = subprocess.Popen(['bash', 'tests/post-install.test.sh', '--tty'],
                        stdin=slave, stdout=slave, stderr=slave, env=env, start_new_session=True)
try:
    deadline = time.monotonic() + 5
    while termios.tcgetattr(slave)[3] & termios.ICANON:
        assert time.monotonic() < deadline and proc.poll() is None, 'Menu inactif'
        time.sleep(0.01)
    os.killpg(proc.pid, signal.SIGINT)
    assert proc.wait(timeout=5) == 130
    assert termios.tcgetattr(slave) == before, 'Attributs du terminal non restaurés'
    assert select.select([master], [], [], 1)[0]
    assert b'\x1b[?25h\x1b[?1049l' in os.read(master, 8192)
finally:
    if proc.poll() is None:
        os.killpg(proc.pid, signal.SIGKILL)
        proc.wait()
    os.close(slave)
    os.close(master)
PY
echo 'TUI PVE : restauration du terminal après SIGINT OK'
