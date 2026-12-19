#!/usr/bin/env bash
# Contrats PVE simulés. Aucune commande hôte réelle, même sous root.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export LC_ALL=C
local_role() { echo "${host_role:-pve-host}"; }
is_root() { true; }
lock_run() { [ "${locked:-}" != yes ]; }
cluster='[{"type":"node","name":"node-a","local":1,"online":1},{"type":"cluster","quorate":1}]'
resources='[
 {"vmid":101,"node":"node-a","type":"lxc","name":"web","status":"running","tags":"blue;maint-auto"},
 {"vmid":102,"node":"node-a","type":"qemu","name":"batch","status":"running","tags":"maint-auto"},
 {"vmid":103,"node":"node-a","type":"lxc","name":"sql","status":"running","tags":"critical;maint-auto"},
 {"vmid":104,"node":"node-a","type":"lxc","name":"old","status":"stopped"},
 {"vmid":105,"node":"node-a","type":"qemu","name":"model","status":"running","template":1},
 {"vmid":106,"node":"node-a","type":"qemu","name":"win","status":"running"},
 {"vmid":107,"node":"node-a","type":"lxc","name":"safe","status":"running","tags":"no-maint"},
 {"vmid":108,"node":"node-a","type":"lxc","name":"copy","status":"running","lock":"backup"},
 {"vmid":109,"node":"node-a","type":"lxc","name":"manual","status":"running"},
 {"vmid":110,"node":"node-b","type":"lxc","name":"other","status":"running","tags":"maint-auto"},
 {"vmid":111,"node":"node-a","type":"lxc","name":"keeper","status":"running","hastate":"started"},
 {"vmid":112,"node":"node-a","type":"lxc","name":"vault","status":"running"}
]'
pve_get() {
    local id item digest='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
    case $1 in
        /cluster/status) printf '%s\n' "$cluster" ;;
        /cluster/resources) printf '%s\n' "$resources" ;;
        /nodes/node-a/*/config|/nodes/node-a/*/status/current)
            id=${1#/nodes/node-a/*/}; id=${id%%/*}
            item=$(jq -c --argjson n "$id" '.[] | select(.vmid==$n)' <<< "$resources")
            if [[ $1 == */config ]]; then
                if [[ ${drift:-} == yes && -f $root/seen ]]; then digest='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'; fi
                touch "$root/seen"
                jq -c --arg d "$digest" '.+{digest:$d,hostname:.name,protection:(if .vmid==112 then 1 else 0 end)}' <<< "$item"
            else
                jq -c '.+{qmpstatus:"running",ha:{managed:0},agent:(if .vmid==106 then 0 else 1 end)}' <<< "$item"
                if [[ ${partial:-} == yes && -f $root/second ]]; then return 99; fi
                touch "$root/second"
            fi ;;
        *) return 1 ;;
    esac
}
# Remplacer aussi les transports. Contrôler leur argv, ne jamais lancer la charge --apply.
timeout() { shift; "$@"; }
pct() {
    [[ $1 == exec && $2 == 101 && $3 == --keep-env && $4 == 0 && $5 == -- ]] || return 21
    printf 'ct %s %s\n' "$2" "${!#}" >> "$root/log"
    if [[ ${corrupt:-} == yes ]]; then printf 'planned 1 0 hi false\nINJECT\n'
    elif [[ ${!#} == apply ]]; then printf 'applied 1 0 hello false\n'
    else printf 'planned 1 0 hello false\n'; fi
}
qm() {
    [[ $1 == guest && $2 == exec && $3 == 102 && $* == *' --timeout '* ]] || return 22
    printf 'vm %s %s\n' "$3" "${!#}" >> "$root/log"
    printf '%s\n' "$qga"
}
qga='{"exited":1,"exitcode":0,"out-data":"planned 1 0 hello false\n"}'
run() {
    local want=$1 rc=0; shift
    : > "$root/log"; rm -f "$root/seen" "$root/second"
    main guests "$@" --json </dev/null > "$root/result" || rc=$?
    [[ $rc == "$want" ]] || { printf 'Code %s au lieu de %s : %s\n' "$rc" "$want" "$*" >&2; jq . "$root/result" >&2; exit 1; }
    jq -e 'type=="object"' "$root/result" >/dev/null
}
run 0
jq -e '(.guests | length)==11 and ([.guests[]|select(.reason=="selected")|.id]==[101,102,109]) and (.guests[] | select(.id==106).reason=="no_agent")' "$root/result" >/dev/null
[[ ! -s $root/log ]]
run 0 --include 101-106,name:manual --exclude type:vm,tag:blue
jq -e '[.guests[]|select(.reason=="selected")|.id]==[109]' "$root/result" >/dev/null
run 0 --auto --include tag:blue,type:vm --plan
[[ $(<"$root/log") == $'ct 101 plan\nvm 102 plan' ]]
jq -e '.read_only and .selected==2 and [.guests[]|select(.status=="planned")|.id]==[101,102]' "$root/result" >/dev/null
run 0 --auto --exclude 102 --apply --yes
[[ $(<"$root/log") == 'ct 101 apply' ]]
run 3 --include 101 --exclude 101 --apply --yes; [[ ! -s $root/log ]]
for bad in 0101 1 102-101 tag: '' 'type:CT' ',101' '101,,103' '101;id' '101,' '101 *' 'all' $'101\n102'; do
    run 2 --include "$bad" --apply --yes; [[ ! -s $root/log ]]
done
run 2 --include 101 --include 102
run 2 --exclude 101 --apply --yes
run 2 --apply --yes
run 2 --auto --apply
host_role=lxc run 3 --auto --apply --yes
locked=yes run 3 --auto --apply --yes
cluster=${cluster/\"quorate\":1/\"quorate\":0} run 3 --auto --apply --yes
[[ ! -s $root/log ]]
drift=yes run 3 --include 101 --apply --yes; [[ ! -s $root/log ]]
partial=yes run 3 --include 101 --apply --yes; [[ ! -s $root/log ]]
run 1 --include 102 --apply --yes # un retour « planned » ne vaut pas « applied »
corrupt=yes run 1 --auto --apply --yes; [[ $(<"$root/log") == 'ct 101 apply' ]]
corrupt=yes run 1 --include 101 --plan
for msg in '{"pid":42}' '{"exited":1,"exitcode":10,"out-data":"planned 1 0 hello false"}' '{"exited":1,"exitcode":0,"out-truncated":1,"out-data":"planned 1 0 hello false"}' 'not JSON'; do
    qga=$msg run 1 --include 102 --plan
    jq -e '.guests[]|select(.id==102).status=="unconfirmed"' "$root/result" >/dev/null
done
resources='[]' run 3 --auto --plan
resources='[{}]' run 1
# Le code exporté, sans les fonctions de tests, doit être autonome et analysable.
bash -c 'source ./maintenance.sh; guest_payload' > "$root/payload"
bash -n "$root/payload"
[[ $(bash "$root/payload" invalid apply) == 'unsupported 0 0 - false' ]]
echo 'PVE simulé : ciblage, CT/VM, quorum, dérive, transport et erreurs OK'
