#!/usr/bin/env bash
# Contrat sans transport : aiguillage Portainer et refus croisés. Bash et jq.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
local_role() { echo lxc; }
detect_os() { echo debian; }
portainer_report() {
    jq -cn --arg e "$endpoint" --arg p "$stack" --arg m "$mode" '{endpoint:$e,stack:$p,mode:$m}'
}
run() {
    local rc=0 want=$1 output; shift
    output=$(main "$@" --json) || rc=$?
    [[ $rc == "$want" ]] || { echo "$output"; exit 1; }
    jq -es 'length==1' <<< "$output" >/dev/null
    if [[ $want == 0 ]]; then jq -e '.endpoint=="Docker local" and .stack=="app" and .mode=="apply"' <<< "$output" >/dev/null; fi
}
run 0 portainer --endpoint 'Docker local' --stack app --apply --yes --backup-confirmed
run 2 portainer --stack app
run 2 portainer --endpoint local --stack all
run 2 portainer --endpoint local --stack app --apply --yes
run 2 portainer --endpoint local --apply --yes --backup-confirmed
run 2 portainer --endpoint local --stack app --apply --yes --allow-portainer --backup-confirmed
run 2 portainer --endpoint local --endpoint other
run 2 portainer --endpoint --apply
run 2 portainer --endpoint $'local\nalias'
run 2 docker --endpoint local
run 2 portainer --stack app --endpoint local --online
run 2 cleanup --endpoint local
main --help --json | jq -e '.commands.portainer and .commands.cleanup' >/dev/null
echo 'Portainer : validation des commandes et périmètre OK'
# Une clé synthétique ne doit pas parvenir aux processus du diagnostic initial.
export PORTAINER_API_KEY=FAKE_CANARY
local_role() {
    if env | grep -q '^PORTAINER_API_KEY='; then echo exposed; else echo lxc; fi
}
portainer_report() { [[ $role == lxc && ${PORTAINER_API_KEY:-} == FAKE_CANARY ]]; }
main portainer --json
