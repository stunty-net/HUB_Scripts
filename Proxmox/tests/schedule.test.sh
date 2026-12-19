#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
local_role() { printf '%s\n' "${host_role:-lxc}"; }
detect_os() { echo debian; }
is_root() { false; }
result() {
    local rc=0 want=$1; shift
    main schedule "$@" --json >"$root/result" || rc=$?
    [[ $rc == "$want" ]] || { printf 'Code %s au lieu de %s : %s\n' "$rc" "$want" "$*" >&2; exit 1; }
    jq -e 'type=="object"' "$root/result" >/dev/null
}
result 0 --at 03:08 --day sun
line=$(jq -er '.cron' "$root/result")
[[ $line == '8 3 * * 0 root '* && $line == *' upgrade --plan --json'* && $line != *--yes* ]]
result 0 --at 00:00 --apply --yes --with-update
line=$(jq -er '.cron' "$root/result")
[[ $line == '0 0 * * * root '*' upgrade --apply --yes --json'*' self-update --apply --yes --json'* ]]
# Exécuter uniquement des doublures, jamais les commandes installées ou syslog.
cat > "$root/job" <<'JOB'
#!/bin/sh
echo "$1" >> "$LOG"
echo test
if [ "$1" = self-update ]; then exit "$UPDATE"; fi
exit "$JOB"
JOB
cat > "$root/logger" <<'LOGGER'
#!/bin/sh
cat >/dev/null
exit "$LOGGER"
LOGGER
chmod +x "$root/job" "$root/logger"
cron_test() {
    local rc=0 cmd=${line#* root }
    cmd=${cmd//"$TARGET"/job}; cmd=${cmd//\/usr\/bin\/logger/logger}
    [[ $cmd != *"$TARGET"* && $cmd != */usr/bin/logger* && $cmd == *'job upgrade '* ]]
    : > "$root/log"
    env -i PATH="$root:/usr/bin:/bin" LOG="$root/log" JOB="$1" LOGGER="$2" UPDATE="$3" /bin/sh -c "$cmd" || rc=$?
    [[ $rc == "$4" && $(<"$root/log") == "$5" ]] || { printf 'cron : code %s, actions : %s\n' "$rc" "$(<"$root/log")" >&2; exit 1; }
}
cron_test 3 0 0 3 upgrade
cron_test 0 1 0 1 upgrade
cron_test 0 0 1 1 $'upgrade\nself-update'
cron_test 0 0 0 0 $'upgrade\nself-update'
host_role=pve-host result 2 --at 23:59 --auto --apply --yes
result 2 --at 23:59 --backup vault:12 --apply --yes
host_role=pve-host result 0 --at 23:59 --day sat --auto --include tag:blue --exclude 103,110-120 --backup vault:12 --apply --yes
line=$(jq -er '.cron' "$root/result")
[[ $line == '59 23 * * 6 root '*' guests --auto --include tag:blue --exclude 103,110-120 --backup vault:12 --apply --yes --json'* ]]
# Le format crontab utilisateur omet le champ « root ». -n ne l'installe pas.
if command -v crontab >/dev/null; then
    printf '%s\n' "${line/ root / }" > "$root/check"
    crontab -n "$root/check"
fi
result 2 --at 00:00 --auto
host_role=pve-host result 2 --at 00:00 --include 101
host_role=unknown result 3 --at 00:00
result 2 --at 00:00 --apply
result 2 --at 00:00 --day fri --day sun
result 3 --at 00:00 --install --yes
for bad in 24:00 00:60 3:00 '' '01:00%mail' $'01:00\n'; do result 2 --at "$bad"; done
# La publication atomique doit être idempotente et préserver les éditions manuelles.
file=$root/cron
write_cron "$file" "$line"
[[ $(stat -c %a "$file") == 644 ]]
cp "$file" "$root/before"
write_cron "$file" "$line"; cmp "$root/before" "$file"
printf '# autre tâche\n' >> "$file"
if write_cron "$file" "$line"; then exit 1; fi
[[ $(<"$file") == *'autre tâche' ]]
ln -s "$root/before" "$root/link"
if write_cron "$root/link" "$line"; then exit 1; fi
[[ -L $root/link ]]
echo 'Cron : syntaxe, aperçu, opt-in, idempotence et conflits OK'
