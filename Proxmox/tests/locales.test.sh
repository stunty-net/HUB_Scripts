#!/usr/bin/env bash
# Audit et correction dans un arbre temporaire, sans écriture sur le système.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export LC_ALL=C LANG=C
unset SSH_CLIENT SSH_CONNECTION LC_TIME LC_MESSAGES LC_NUMERIC LC_CTYPE
./maintenance.sh --help --json | jq -e '(.commands.locales | index("--fix")) and (.commands.guests | index("--locales"))' >/dev/null
./maintenance.sh locales --check --json | jq -e '.read_only and .session.LC_ALL=="C" and .role and .os' >/dev/null
for args in 'locales --fix --json' 'locales --fix --check' 'locales --apply --yes' 'locales --check --yes' 'guests --locales' 'guests --auto --fix' 'upgrade --check' 'schedule --at 01:00 --locales' 'check --fix --yes'; do
    rc=0; read -r -a argv <<< "$args"
    ./maintenance.sh "${argv[@]}" --json </dev/null > "$root/output" || rc=$?
    [[ $rc == 2 ]] || { printf 'Options non refusées : %s (%s)\n' "$args" "$rc" >&2; exit 1; }
    jq -e '.error and .code==2' "$root/output" >/dev/null
done
mkdir -p "$root/etc/default" "$root/usr/share/i18n" "$root/usr/lib/locale"
conf=$root/etc/locale.conf
legacy=$root/etc/default/locale
gen=$root/etc/locale.gen
printf 'C\nC.utf8\nen_US.utf8\nPOSIX\n' > "$root/available"
printf 'fr_FR.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n' > "$root/usr/share/i18n/SUPPORTED"
printf '# choix conservé\n# fr_FR.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n' > "$gen"
cp "$gen" "$root/before"
# Même si les tests tournent en root, aucun générateur réel n'est lancé.
locale_inventory() { [[ ${blocked:-} != inventory ]] && cat "$root/available"; }
compile_locale() {
    printf '%s\n' "$1" >> "$root/log"
    [[ ${blocked:-} != compile && ${blocked:-} != "$1" ]] || return 42
    if [[ ${blocked:-} != silent ]]; then printf '%s.utf8\n' "${1%.*}" >> "$root/available"; fi
}
local_role() { printf '%s\n' "${sim_role:-lxc}"; }
detect_os() { printf '%s\n' "${sim_os:-debian}"; }
trusted_path() { [[ ! -L $1 && ${blocked:-} != trust ]]; }
is_root() { [[ ${blocked:-} != privileges ]]; }
lock_run() { [[ $1 == guest && ${blocked:-} != lock ]]; }
disk_ok() { [[ ${blocked:-} != disk ]]; }
dpkg() { [[ $1 == --audit && ${blocked:-} != audit ]]; }
run() {
    local want=$1 mode=$2 rc=0 role os json=true yes=true session_all=${override:-C} green='' blue='' yellow='' reset=''
    role=$(local_role); os=$(detect_os '')
    locales_action "$root" > "$root/output" || rc=$?
    [[ $rc == "$want" ]] || { printf 'Code %s attendu %s\n' "$rc" "$want" >&2; jq . "$root/output" >&2; exit 1; }
    jq -se 'length==1 and .[0].status' "$root/output" >/dev/null
}
run 0 check
jq -e '.status=="unconfigured" and .fallback=="C.UTF-8"' "$root/output" >/dev/null
printf 'LANG="en_US.UTF-8"\nLC_TIME=C.UTF-8\nLANGUAGE=fr:en\n' > "$legacy"
override=fr_CA.UTF-8 SSH_CONNECTION=example run 0 check
jq -e '.status=="ok" and .system.LANG=="en_US.UTF-8" and .ssh and .session_differs and .session.LC_ALL=="fr_CA.UTF-8" and .session_missing==["fr_CA.UTF-8"] and .missing==[]' "$root/output" >/dev/null
override=fr_CA.UTF-8 SSH_CONNECTION=example run 3 fix
[[ ! -e $root/log ]]
printf 'LANG=fr_FR.UTF-8\n' > "$conf"
run 0 check; jq -e '.status=="invalid_config"' "$root/output" >/dev/null
run 3 fix
rm "$legacy"; ln -s ../locale.conf "$legacy"
# shellcheck disable=SC2016 # Vérifier que la substitution reste du texte.
printf 'LANG=$(touch %s/injected)\n' "$root" > "$conf"
run 3 fix; [[ ! -e $root/injected ]]
printf 'LANG=de_DE.UTF-8\nLANG=fr_FR.UTF-8\n' > "$conf"; run 3 fix
printf 'LANG=zz_ZZ.UTF-8\n' > "$conf"; run 3 fix
printf 'LC_ALL=fr_FR.UTF-8\n' > "$conf"; run 3 fix
printf 'LANG=en_US.UTF-8\n' > "$conf"
LC_TIME=fr_FR.UTF-8 override=en_US.UTF-8 run 0 check
jq -e '(.session_differs|not) and .session_missing==["fr_FR.UTF-8"]' "$root/output" >/dev/null
LC_TIME=fr_FR.UTF-8 override=en_US.UTF-8 run 0 fix
jq -e '.status=="ok" and .session_effective_missing==[] and .read_only' "$root/output" >/dev/null
override=fr_FR.UTF-8 run 3 fix
jq -e '.status=="session_only" and .session_effective_missing==["fr_FR.UTF-8"]' "$root/output" >/dev/null
printf 'LANG=en_US.utf8\n' > "$conf"
override=en_US.UTF-8 run 0 check; jq -e '(.session_differs|not)' "$root/output" >/dev/null
printf 'LANG=fr_FR.utf8\nLC_MONETARY="fr_FR.UTF-8"\nLC_TIME=de_DE.UTF-8\n' > "$conf"
cp "$conf" "$root/config-before"
override=$'bad"\ntext' run 0 check
jq -e '.status=="missing" and (.missing|sort)==["de_DE.UTF-8","fr_FR.UTF-8"] and .session_invalid and .read_only' "$root/output" >/dev/null
for blocked in lock disk audit privileges trust; do run 3 fix; done
blocked=inventory run 1 check
blocked=''
for sim_role in pve-host unknown ambiguous container; do run 3 fix; done
sim_role=lxc; sim_os=alpine run 3 fix
[[ ! -e $root/log ]]; cmp "$root/before" "$gen"
blocked=compile run 1 fix; cmp "$root/before" "$gen"
blocked=silent run 1 fix; cmp "$root/before" "$gen"
: > "$root/log"
run 0 fix
jq -e '.status=="fixed" and (.generated|sort)==["de_DE.UTF-8","fr_FR.UTF-8"] and .missing==[] and (.read_only|not)' "$root/output" >/dev/null
cmp "$conf" "$root/config-before"; [[ -L $legacy ]]
[[ $(grep -c '^fr_FR.UTF-8 UTF-8$' "$gen") == 1 && $(grep -c '^de_DE.UTF-8 UTF-8$' "$gen") == 1 ]]
grep -Fxq '# choix conservé' "$gen"
cp "$gen" "$root/after"; run 0 fix; cmp "$root/after" "$gen"
[[ $(wc -l < "$root/log") == 2 ]]
jq -e '.status=="ok" and .read_only' "$root/output" >/dev/null
# Après un échec au deuxième choix, le premier doit rester déclaré à la reprise.
cp "$root/before" "$gen"
printf 'C\nC.utf8\nen_US.utf8\nPOSIX\n' > "$root/available"
: > "$root/log"
blocked=de_DE.UTF-8 run 1 fix
jq -e '.status=="generation_failed" and .missing==["de_DE.UTF-8"] and .generated==["fr_FR.UTF-8"]' "$root/output" >/dev/null
grep -Fxq 'fr_FR.UTF-8 UTF-8' "$gen"
if grep -Fxq 'de_DE.UTF-8 UTF-8' "$gen"; then exit 1; fi
run 0 fix
jq -e '.status=="fixed" and .generated==["de_DE.UTF-8"]' "$root/output" >/dev/null
[[ $(grep -c '^fr_FR.UTF-8 UTF-8$' "$gen") == 1 && $(grep -c '^de_DE.UTF-8 UTF-8$' "$gen") == 1 ]]
[[ $(grep -c '^fr_FR.UTF-8$' "$root/log") == 1 ]]
cmp "$conf" "$root/config-before"
printf 'Locales : session, configuration, garde-fous, compilation contrôlée et idempotence OK\n'
