#!/usr/bin/env bash
# Contrats PVE simulés. Aucune commande hôte réelle, même sous root.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export LC_ALL=C
PENDING_DIR=$root/state
trusted_path() { [[ $1 == "$root"* && ! -L $1 && ${unsafe_state:-} != yes ]]; }
identity='ctime=1700000000,uid=abcdefghijklmnopqrst,rtime=1700000000000'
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
        /nodes/node-a/storage/vault/content)
            [[ $2 == --content && $3 == backup && $4 == --vmid ]] || return 1
            local now kind=ct
            now=$(date +%s); [[ $5 != 102 ]] || kind=vm
            if [[ -n ${file_case:-} ]]; then
                local stamp size=100
                stamp=$(date -d "@$now" +%Y_%m_%d-%H_%M_%S)
                [[ $file_case != wrong_date ]] || stamp=2001_01_01-00_00_00
                [[ $file_case != empty ]] || size=0
                jq -cn --arg stamp "$stamp" --argjson t "$now" --argjson s "$size" \
                    '[{vmid:101,ctime:$t,size:$s,volid:("vault:backup/vzdump-lxc-101-"+$stamp+".tar.zst")}]'
                return
            fi
            jq -cn --arg k "$kind" --argjson n "$5" --argjson t "$((now - (${age:-1800})))" --arg s "${verified:-ok}" \
                '[{vmid:$n,ctime:$t,volid:("vault:backup/"+$k+"/"+($n|tostring)+"/"+($t|todate)),verification:{state:$s}}]' ;;
        /nodes/node-a/storage)
            jq -cn --argjson a "${active:-1}" --argjson f "${free:-4294967296}" \
                '[{storage:"pool",active:$a,enabled:1,total:21474836480,avail:$f}]' ;;
        /nodes/node-a/*/config|/nodes/node-a/*/status/current)
            id=${1#/nodes/node-a/*/}; id=${id%%/*}
            item=$(jq -c --argjson n "$id" '.[] | select(.vmid==$n)' <<< "$resources")
            if [[ $1 == */config ]]; then
                if [[ ${drift:-} == yes && -f $root/seen ]]; then digest='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'; fi
                touch "$root/seen"
                jq -c --arg d "$digest" --arg mp "${mount:-}" --arg meta "${live_meta-$identity}" --arg efi "${efi:-}" \
                    '.+{digest:$d,hostname:.name,meta:$meta,protection:(if .vmid==112 then 1 else 0 end)} +
                    (if .type=="lxc" then {rootfs:"pool:subvol-101-disk-0,size=8G"} else {scsi0:"pool:vm-102-disk-0,size=16G"} end) +
                    (if $efi!="" then {bios:"ovmf",efidisk0:"pool:vm-102-disk-1"} else {} end) +
                    (if $mp!="" then {mp0:$mp} else {} end)' <<< "$item"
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
pvesm() {
    [[ $1 == extractconfig ]] || return 1
    case $2 in
        vault:backup/ct/101/*|vault:backup/vzdump-lxc-101-*.tar.zst)
            printf 'hostname: web\nrootfs: pool:subvol-101-disk-0,size=8G\n'
            if [[ -n ${saved_mount:-} ]]; then printf 'mp0: %s\n' "$saved_mount"; fi ;;
        vault:backup/vm/102/*)
            printf 'name: batch\nscsi0: pool:vm-102-disk-0,size=16G\n'
            if [[ -n ${efi:-} ]]; then
                printf 'bios: %s\nefidisk0: pool:vm-102-disk-1\n' "${bios:-ovmf}"
                if [[ $efi == mapped ]]; then printf '#qmdump#map:efidisk0:drive-efidisk0:pool:raw:\n'; fi
            fi
            if [[ ${map:-} != absent ]]; then printf '#qmdump#map:scsi0:drive-scsi0:pool:raw:\n'; fi ;;
        *) return 1 ;;
    esac
    printf 'meta: %s\n' "${saved_meta-$identity}"
    [[ ${extract:-} != partial ]]
}
pct() {
    [[ $1 == exec && $2 == 101 && $3 == --keep-env && $4 == 0 && $5 == -- ]] || return 21
    [[ ${!#} != apply || -f $PENDING_DIR/pending ]] || return 22
    printf 'ct %s %s\n' "$2" "${!#}" >> "$root/log"
    if [[ ${corrupt:-} == yes ]]; then printf 'planned 1 0 hi false\nINJECT\n'
    elif [[ ${!#} == locales ]]; then printf 'missing fr_FR.UTF-8,de_DE.UTF-8\n'
    elif [[ ${!#} == apply ]]; then printf 'applied 1 0 hello false\n'
    else printf 'planned 1 0 hello false\n'; fi
}
qm() {
    if [[ $* == 'guest cmd 102 ping' ]]; then [[ ${agent:-} != offline ]]; return; fi
    [[ $1 == guest && $2 == exec && $3 == 102 && $* == *' --timeout '* ]] || return 22
    [[ ${!#} != apply || -f $PENDING_DIR/pending ]] || return 23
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
agent=offline run 3 --include 102 --plan; [[ ! -s $root/log ]]
jq -e '.guests[1].reason=="agent_offline"' "$root/result" >/dev/null
run 2 --auto --exclude 102 --apply --yes
run 2 --include tag:maint-auto --apply --yes; [[ ! -s $root/log ]]
run 2 --include 101 --apply --yes; [[ ! -s $root/log ]]
for param in 'a:0' '1:1' 'a:-1' 'a:01' 'a:1:2' 'a:999999' 'a:1%mail' 'a;id:12' $'a:1\n'; do
    run 2 --auto --apply --yes --backup "$param"; [[ ! -s $root/log ]]
done
run 2 --auto --backup vault:1 --locales
run 2 --auto --backup vault:1 --backup vault:2 --plan
guard=(--auto --exclude 102 --backup vault:12 --apply --yes)
for age in 86400 -3600; do run 3 "${guard[@]}"; [[ ! -s $root/log ]]; done
unset age
jq -e '.guests[0].reason=="backup"' "$root/result" >/dev/null
verified=failed run 3 "${guard[@]}"; [[ ! -s $root/log ]]
extract=partial run 3 "${guard[@]}"; [[ ! -s $root/log ]]
saved_meta=${identity/qrst/qrsx} run 3 "${guard[@]}"; [[ ! -s $root/log ]]
saved_meta=${identity/%0000/0001} run 3 "${guard[@]}"; [[ ! -s $root/log ]]
for meta in 'ctime=1700000000' "${identity/qrst/qrs0}" "$identity,uid=abcdefghijklmnopqrst" "$identity,rtime=1" "${identity%,*}"; do
    live_meta=$meta saved_meta=$meta run 3 "${guard[@]}"; [[ ! -s $root/log ]]
    jq -e '.guests[0].reason=="backup"' "$root/result" >/dev/null
done
for mount in '/mnt/data,mp=/data' 'pool:subvol-101-disk-1,mp=/data' 'pool:subvol-101-disk-1,mp=/data,backup=1'; do
    run 3 "${guard[@]}"; [[ ! -s $root/log ]]
done
unset mount
mount='pool:subvol-101-disk-1,mp=/data,backup=1' saved_mount='pool:subvol-101-disk-1,mp=/data,backup=1' run 0 "${guard[@]}"
# Même volume, mais ancien emplacement des données : l’archive ne suffit pas.
for old in 'mp=/old,' 'mp=/data,mp=/elsewhere,' '' 'mp=relative,'; do
    mount='pool:subvol-101-disk-1,mp=/data,backup=1' saved_mount="pool:subvol-101-disk-1,${old}backup=1" run 3 "${guard[@]}"
    [[ ! -s $root/log ]]
    jq -e '.guests[0].reason=="backup"' "$root/result" >/dev/null
done
mount='pool:subvol-101-disk-1,backup=1,mp=/data' saved_mount='pool:subvol-101-disk-1,mp=/data,backup=1' run 0 "${guard[@]}"
file_case=normal run 0 "${guard[@]}"; [[ $(<"$root/log") == 'ct 101 apply' ]]
file_case=empty run 3 "${guard[@]}"; [[ ! -s $root/log ]]
file_case=wrong_date run 3 "${guard[@]}"; [[ ! -s $root/log ]]
active=0 run 3 "${guard[@]}"; [[ ! -s $root/log ]]
free=1073741824 run 3 "${guard[@]}"; [[ ! -s $root/log ]]
jq -e '.guests[0].reason=="storage"' "$root/result" >/dev/null
run 0 --auto --include 102 --backup vault:12 --plan
[[ $(<"$root/log") == 'vm 102 plan' ]]
map=absent run 3 --include 102 --backup vault:12 --plan; [[ ! -s $root/log ]]
efi=missing run 3 --include 102 --backup vault:12 --plan; [[ ! -s $root/log ]]
efi=mapped bios=seabios run 3 --include 102 --backup vault:12 --plan; [[ ! -s $root/log ]]
efi=mapped run 0 --include 102 --backup vault:12 --plan
unsafe_state=yes run 3 "${guard[@]}"; [[ ! -s $root/log ]]
run 0 "${guard[@]}"
[[ $(<"$root/log") == 'ct 101 apply' && ! -e $PENDING_DIR/pending ]]
qga='{"exited":1,"exitcode":0,"out-data":"ok -\n"}' run 0 --auto --locales
[[ $(<"$root/log") == $'ct 101 locales\nvm 102 locales' ]]
jq -e '.read_only and .mode=="locales" and .guests[0].missing==["fr_FR.UTF-8","de_DE.UTF-8"] and .guests[1].status=="ok"' "$root/result" >/dev/null
run 2 --locales --apply --yes --include 101; [[ ! -s $root/log ]]
run 2 --locales --exclude 101; [[ ! -s $root/log ]]
run 1 --locales --include 102 # une réponse APT ne valide pas un audit des locales
corrupt=yes run 1 --locales --include 101
run 3 --include 101 --exclude 101 --backup vault:12 --apply --yes; [[ ! -s $root/log ]]
for bad in 0101 1 102-101 tag: '' 'type:CT' ',101' '101,,103' '101;id' '101,' '101 *' 'all' $'101\n102'; do
    run 2 --include "$bad" --apply --yes; [[ ! -s $root/log ]]
done
run 2 --include 101 --include 102
run 2 --exclude 101 --apply --yes
run 2 --apply --yes
run 2 --auto --apply
host_role=lxc run 3 --auto --apply --yes --backup vault:12
locked=yes run 3 --auto --apply --yes --backup vault:12
cluster=${cluster/\"quorate\":1/\"quorate\":0} run 3 --auto --apply --yes --backup vault:12
[[ ! -s $root/log ]]
drift=yes run 3 --include 101 --backup vault:12 --apply --yes; [[ ! -s $root/log ]]
partial=yes run 3 --include 101 --backup vault:12 --apply --yes; [[ ! -s $root/log ]]
run 1 --include 102 --backup vault:12 --apply --yes # un retour « planned » ne vaut pas « applied »
rm "$PENDING_DIR/pending"
corrupt=yes run 1 --auto --apply --yes --backup vault:12; [[ $(<"$root/log") == 'ct 101 apply' ]]
run 3 "${guard[@]}"; [[ ! -s $root/log ]]
rm "$PENDING_DIR/pending"
qga='{"pid":42}' run 1 --include 102 --backup vault:12 --apply --yes
jq -e '.guests[1].status=="unconfirmed" and .guests[1].pid==42' "$root/result" >/dev/null
[[ $(<"$root/log") == 'vm 102 apply' ]]
grep -Fxq 'vm 102 42' "$PENDING_DIR/pending"
[[ $(stat -c %a "$PENDING_DIR/pending") == 600 ]]
run 3 --auto --backup vault:12 --apply --yes; [[ ! -s $root/log ]]
jq -e '.error=="pending"' "$root/result" >/dev/null
run 0 --include 102 --plan; [[ -f $PENDING_DIR/pending ]]
rm "$PENDING_DIR/pending"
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
bash -c 'source ./maintenance.sh; mode=locales; guest_payload' > "$root/locales"
bash -n "$root/locales"
[[ $(bash "$root/locales" invalid locales) == 'unsupported -' ]]
if grep -Eq 'compile_locale|apt-get |apply_plan' "$root/locales"; then exit 1; fi
echo 'PVE simulé : ciblage, CT/VM, quorum, dérive, transport et erreurs OK'
