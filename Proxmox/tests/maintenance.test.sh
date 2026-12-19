#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
script=./maintenance.sh
[[ -x $script ]] || { echo 'Script Proxmox absent ou non exécutable' >&2; exit 1; }
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
mkdir -p "$root"/{etc/pve,usr/bin,run/systemd}
touch "$root/usr/bin/pveversion"
chmod +x "$root/usr/bin/pveversion"
printf 'ID=debian\n' > "$root/etc/os-release"
[[ $(detect_role "$root" none) == pve-host ]]
[[ $(detect_role "$root" lxc) == ambiguous ]]
rm "$root/usr/bin/pveversion"
[[ $(detect_role "$root" none) == ambiguous ]]
rmdir "$root/etc/pve"
[[ $(detect_role "$root" lxc) == lxc ]]
[[ $(detect_role "$root" kvm) == vm ]]
[[ $(detect_role "$root" none) == unknown ]]
echo 'Détection de rôle OK'
printf 'ID="alpine"\nVERSION_ID=3.22\n' > "$root/etc/os-release"
printf 'lxc\n' > "$root/run/systemd/container"
[[ $(detect_role "$root" unknown) == lxc ]]
[[ $(detect_os "$root") == alpine ]]
printf 'ID=ubuntu\n' > "$root/etc/os-release"
[[ $(detect_os "$root") == ubuntu ]]
# shellcheck disable=SC2016 # Le fichier doit contenir la substitution littérale.
printf 'ID=$(exit 1)\n' > "$root/etc/os-release"
[[ $(detect_os "$root") == unknown ]]
"$script" --help | grep -q -- '--json'
"$script" check --json | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["read_only"] and "docker" in d["commands"] and d["os"] and d["role"]'
rc=0
"$script" upgrade --apply </dev/null 2>/dev/null || rc=$?
[[ $rc == 2 ]]
echo 'OS, CLI et JSON OK'

# Le rendu humain doit rester exploitable dans les journaux et sans systemd.
plain=$("$script" check)
[[ $plain != *$'\e['* && $plain == *'Disque'* && $plain == *'Services'* ]]
colored=$(env -u NO_COLOR "$script" check --color always)
[[ $colored == *$'\e['* ]]
[[ $(NO_COLOR=1 "$script" check --color always) != *$'\e['* ]]
[[ $("$script" check --no-color) == *'lecture seule'* ]]
for shell in bash 'busybox ash'; do
    $shell "$script" --color always check --json | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["read_only"] and "docker" in d["services"] and "sshd" in d["commands"]
assert isinstance(d["reboot_required"],bool) and isinstance(d["warnings"],list)
assert 0 <= d["root_used_pct"] <= 100 and d["root_free_kib"] >= 0
assert set(d["services"].values()) <= {"active","inactive","failed","unknown","absent","activating","deactivating","reloading"}'
done
[[ $(service_state docker) =~ ^(active|inactive|failed|unknown|absent|activating|deactivating|reloading)$ ]]
[[ $(systemctl() { printf 'LoadState=not-found\nActiveState=inactive\n'; }; service_state fake) == absent ]]
[[ $(systemctl() { return 1; }; service_state fake) == unknown ]]
echo 'Rendu, couleurs, disque et distinction service/client OK'
"$script" --help --json | jq -e '(.commands | has("guests") and has("schedule")) and .version' >/dev/null
"$script" --json --version | jq -e '.version' >/dev/null
[[ $("$script" --version) == "$VERSION" ]]
echo 'Aide agent et version JSON OK'
