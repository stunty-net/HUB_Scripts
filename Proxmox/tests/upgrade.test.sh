#!/usr/bin/env bash
# Jamais de modification de la distribution de test, même si on est root.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export LC_ALL=C
clean='0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
changes='1 upgraded, 0 newly installed, 0 to remove and 2 not upgraded.
Inst hello [1.0] (2.0 Debian:stable [amd64])
Conf hello (2.0 Debian:stable [amd64])'
[[ $(parse_plan <<< "$changes") == 'planned 1 2 hello' ]]
[[ $(parse_plan <<< "${changes/Inst hello/Inst docker-ce:amd64}") == 'sensitive 1 2 docker-ce:amd64' ]]
for bad in '' 'truncated' "$clean"$'\nRemv foo' "${changes/0 newly/1 newly}" "${changes/1 upgraded/2 upgraded}" "${changes/Inst hello/Inst bad;cmd}"; do
    ! parse_plan <<< "$bad" >/dev/null || exit 1
done

# Ces doublures n'existent que dans le processus de test, pas de drapeau caché.
local_role() { printf '%s\n' "${sim_role:-lxc}"; }
detect_os() { printf '%s\n' "${sim_os:-debian}"; }
is_root() { true; }
lock_run() { [ "${blocked:-}" != lock ]; }
disk_ok() { [ "${blocked:-}" != disk ]; }
reboot_flag() { echo false; }
dpkg() { [[ $1 == --audit ]] || return 1; if [[ ${blocked:-} == audit ]]; then echo pending; fi; }
apt-get() {
    printf '%s\n' "$*" >> "$root/log"
    case " $* " in
        *' update '*) [[ ${blocked:-} != update ]] ;;
        *' -s check '*) [[ ${blocked:-} != dependencies ]] ;;
        *' -s '*) printf '%s\n' "$plan" ;;
        *' upgrade '*) [[ ${blocked:-} != apply ]] ;;
        *) return 96 ;;
    esac
}
plan=$changes
[[ $(worker lxc plan) == 'planned 1 2 hello false' ]]
[[ $(wc -l < "$root/log") == 2 ]]; grep -q ' -s check' "$root/log"
blocked=dependencies; [[ $(worker lxc apply) == 'dependencies '* ]]
if grep -Eq ' update$| -y ' "$root/log"; then exit 1; fi
blocked=''
: > "$root/log"
for sim_role in ambiguous pve-host unknown vm; do [[ $(worker lxc apply) == 'unsupported '* ]]; done
sim_role=lxc
sim_os=alpine; [[ $(worker lxc apply) == 'unsupported '* ]]; sim_os=debian
for blocked in lock disk audit; do [[ $(worker lxc apply) == "$blocked "* ]]; done
[[ ! -s $root/log ]]
blocked=update; [[ $(worker lxc apply) == 'refresh_failed '* ]]
blocked=''; plan="${changes/Inst hello/Inst openssh-server}"
[[ $(worker lxc apply) == 'sensitive '* ]]
plan="${changes/Inst hello/Inst locales}"
[[ $(worker lxc apply) == 'sensitive '* ]]
plan=$clean; [[ $(worker lxc apply) == 'current '* ]]
plan="${changes/0 to remove/1 to remove}"; [[ $(worker lxc apply) == 'unsafe_plan '* ]]
! grep -q ' -y ' "$root/log" || exit 1
plan=$changes
[[ $(worker lxc apply) == 'applied 1 2 hello false' ]]
grep -q -- '--no-remove' "$root/log"; grep -q ' -y ' "$root/log"
blocked=apply; [[ $(worker lxc apply) == 'apply_failed '* ]]
blocked=''
main upgrade --json | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["status"]=="planned" and d["updates"]==1 and d["held"]==2 and d["read_only"]'
# Un agent ne doit ni confirmer à l'aveugle ni rester en attente de stdin.
rc=0; main upgrade --apply --json </dev/null >/dev/null || rc=$?; [[ $rc == 2 ]]
rc=0; main upgrade --plan --apply --yes >/dev/null 2>&1 || rc=$?; [[ $rc == 2 ]]
rc=0; sim_role=pve-host main upgrade --apply --yes --json >/dev/null || rc=$?; [[ $rc == 3 ]]
echo 'APT : simulation, garanties, échecs et application isolée OK'

# Exercer le hook d'APT avec un vrai paquet local, sans l'installer.
mkdir -p "$root/pkg/DEBIAN"
printf '%s\n' 'Package: hello' 'Version: 2.0' 'Architecture: all' 'Maintainer: Test' 'Description: test' > "$root/pkg/DEBIAN/control"
dpkg-deb --root-owner-group --build "$root/pkg" "$root/hello.deb" >/dev/null
apt-get() {
    local arg
    for arg in "$@"; do
        if [[ $arg == DPkg::Pre-Install-Pkgs::* ]]; then
            printf '%s\n' "$root/hello.deb" | /bin/sh -c "${arg#*=}"
            return $?
        fi
    done
    return 88
}
apply_plan "$changes" --no-remove
# Le noyau ou une nouvelle dépendance du nœud ne porte pas de [version installée].
apply_plan "${changes/ \[1.0\] / }" dist-upgrade --no-remove
if apply_plan "${changes/2.0/2.1}" --no-remove; then exit 1; fi
if apply_plan "${changes/Inst hello/Inst other}" --no-remove; then exit 1; fi
mode=apply
for forged in 'applied 0 0 - false' ' planned 5 0 dummy false' 'current 1 0 dummy false'; do
    if valid_report "$forged"; then printf 'Retour incohérent accepté : %s\n' "$forged" >&2; exit 1; fi
done
echo 'Archives réelles hors installation et cohérence des retours OK'
