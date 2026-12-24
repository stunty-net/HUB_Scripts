#!/usr/bin/env bash
# Moteur simulé : aucun accès au socket ni au registre.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
# shellcheck disable=SC2317
dock_history_dir() { echo "$root/state"; }
local_role() { echo lxc; }
detect_os() { echo debian; }
hex() { printf '%064d' "$1"; }
containers='[{"Id":"'"$(hex 1)"'","Names":["/admin"],"State":"running","Image":"portainer/portainer-ce:lts","ImageID":"sha256:'"$(hex 2)"'","Labels":{"com.docker.compose.project":"admin","com.docker.compose.service":"ui","com.docker.compose.config-hash":"'"$(hex 8)"'","private":"NEVER_PRINT"},"Mounts":[{"Type":"volume","Name":"data","Destination":"/data","RW":true},{"Type":"bind","Source":"/NEVER_PRINT","Destination":"/socket","RW":false}]},{"Id":"'"$(hex 3)"'","Names":["/idle"],"State":"exited","Image":"busybox:latest","ImageID":"sha256:'"$(hex 4)"'","Mounts":[{"Type":"volume","Name":"old","Destination":"/archive"}]}]'
images='[{"Id":"sha256:'"$(hex 2)"'","RepoTags":["portainer/portainer-ce:lts"],"RepoDigests":["portainer/portainer-ce@sha256:'"$(hex 6)"'"]},{"Id":"sha256:'"$(hex 4)"'","RepoTags":["busybox:latest"]},{"Id":"sha256:'"$(hex 5)"'","RepoTags":["tools:stable"]},{"Id":"sha256:'"$(hex 7)"'","RepoTags":null}]'
volumes='{"Volumes":[{"Name":"data"},{"Name":"old"},{"Name":"backup"},{"Name":"test","Labels":{"maintenance.keep":"true"}}]}'
# shellcheck disable=SC2317
dock_api() {
    case $1 in
        version) echo '{"ApiVersion":"1.52","Version":"29.0.0"}' ;;
        */containers/json*)
            if [[ ${move_tag:-no} == yes && -e $root/pulled && ! -e $root/up ]]; then
                jq -c '.[0].Image=.[0].ImageID' <<< "$containers"
            elif [[ ${move_tag:-no} == yes && -e $root/up ]]; then
                jq -c --arg new "sha256:$(hex 5)" '.[0].ImageID=$new' <<< "$containers"
            else printf '%s\n' "$containers"; fi ;;
        "v1.52/containers/$(hex 1)/json")
            jq -cn --arg id "$(hex "${inspect_id:-1}")" --arg img "sha256:$(hex "${inspect_img:-2}")" \
                --arg ref "${inspect_ref:-portainer/portainer-ce:lts}" \
                '{Id:$id,Image:$img,Config:{Image:$ref,Env:["NEVER_PRINT"]}}' ;;
        */images/json*) echo "$images" ;;
        */volumes) echo "$volumes" ;;
        *) return 1 ;;
    esac
}
run() {
    local rc=0 want=$1; shift
    main "$@" --json > "$root/result" || rc=$?
    [[ $want == "$rc" ]] || { cat "$root/result"; exit 1; }
    jq -se 'length==1' "$root/result" >/dev/null
    if grep -q NEVER_PRINT "$root/result"; then exit 1; fi
}
run 0 docker
jq -e '.read_only and .containers[0].portainer and .containers[0].project=="admin" and (.unused_images|length)==2 and .unused_images[0].keep and (.unused_volumes|map(.name))==["backup","test"] and .unused_volumes[1].keep' "$root/result" >/dev/null
containers=$(jq -c '.[0].Image=.[0].ImageID' <<< "$containers") run 0 docker
jq -e '.containers[0] | .portainer and .image=="portainer/portainer-ce:lts" and (has("mounts")|not)' "$root/result" >/dev/null
volumes='{"Warnings":["NEVER_PRINT"]}' run 1 docker
containers='[{}]' run 1 docker
run 2 docker --apply --yes
run 2 check --online
run 2 docker --stack ../oops
run 2 schedule --stack all --at 03:15
run 2 docker --stack all --apply --yes
echo 'Docker : inventaire, arrêtés, protections, refus et données filtrées OK'
# shellcheck disable=SC2317
dock_digest() { printf 'sha256:%s\n' "$(hex 9)"; }
run 0 docker --online
jq -e '.containers[0].update=="different" and .containers[1].update=="unknown"' "$root/result" >/dev/null
run 0 docker --stack admin
jq -e '.projects==[{"name":"admin","status":"portainer"}]' "$root/result" >/dev/null
jq -e '.containers|length==1' "$root/result" >/dev/null
run 3 docker --stack absent
run 2 docker --stack all --allow-portainer --apply --yes --backup-confirmed
main docker | grep -q 'tools:stable'
# shellcheck disable=SC2317
is_root() { return 0; }
lock_run() { true; }
disk_ok() { true; }
trusted_path() { [[ $1 == "$root"/* ]]; }
# shellcheck disable=SC2317
dock_file() { echo "$root/$1.yaml"; }
touch "$root/admin.yaml"
model='{"services":{"ui":{"image":"portainer/portainer-ce:lts","volumes":[{"type":"volume","source":"store","target":"/data"},{"type":"bind","source":"/NEVER_PRINT","target":"/socket","read_only":true}] }},"volumes":{"store":{"name":"data"}}}'
# shellcheck disable=SC2317
dock_compose() {
    echo "$*" >>"$root/log"
    case $* in
        'config --hash *') echo "ui $(hex 8)" ;;
        'config --format json') if [[ -f $root/pulled ]]; then printf '%s\n' "${late_config:-$model}"; else printf '%s\n' "$model"; fi ;;
        'pull --policy always') touch "$root/pulled" ;;
        'up -d --wait --wait-timeout 120 --no-build --pull never') [[ -f $root/pulled ]] && touch "$root/up" ;;
        *) return 1 ;;
    esac
}
# shellcheck disable=SC2317
dock_local_id() { printf 'sha256:%s\n' "$(hex "${new_id:-2}")"; }
apply() { run "$1" docker --stack admin --apply --yes --backup-confirmed --allow-portainer; }
run 3 docker --stack admin --apply --yes --backup-confirmed
containers=${containers/\/data/\/bad} apply 3
bind_model=$(jq -c '.services.ui.volumes[0]={type:"bind",source:"/NEVER_PRINT",target:"/data"}' <<< "$model")
containers=$(jq -c '.[0].Mounts[0]={Type:"bind",Source:"/other",Destination:"/data",RW:true}' <<< "$containers") model=$bind_model apply 3
model=${model/NEVER_PRINT/other} apply 3
model=${model/\"data\"/\"wrong\"} apply 3
model=${model/\"store\"/\"unknown\"} apply 3
model=${model/\/socket/\/other} apply 3
model=${model/true/false} apply 3
model=${model/\"bind\"/\"volume\"} apply 3
model=${model/\/socket/\/data} apply 3
containers=${containers/running/exited} apply 3
containers=${containers/$(hex 8)/$(hex 9)} apply 3
[[ ! -e $root/pulled ]]
for late_config in "${model/NEVER_PRINT/other}" "${model/\"data\"/\"wrong\"}"; do
    apply 1
    [[ -e $root/pulled && ! -e $root/up ]]
    rm "$root/pulled"
done
unset late_config
move_tag=yes new_id=5 inspect_id=9 apply 1
[[ ! -e $root/up ]]
rm "$root/pulled"
move_tag=yes new_id=5 inspect_img=9 apply 1
[[ ! -e $root/up ]]
rm "$root/pulled"
move_tag=yes new_id=5 inspect_ref=other:latest apply 1
[[ ! -e $root/up ]]
rm "$root/pulled"
move_tag=yes new_id=5 apply 0
# Contrôler le refus de Portainer en lot même si son fichier est autorisé.
[[ -e $root/up ]]
jq -e '.read_only==false and .verified==["admin"]' "$root/result" >/dev/null
echo 'Compose : protections Portainer, empreinte, pull, attente et relecture OK'
main --help --json | jq -e '.commands.docker and .commands.engine and .commands.agents' >/dev/null
run 2 engine --apply --yes
run 2 docker --remember --apply --stack admin --backup-confirmed --yes
run 0 docker --remember
jq -e '.history_saved and (.read_only|not)' "$root/result" >/dev/null
containers='[]' run 0 docker
jq -e '(.unused_volumes[]|select(.name=="old")|.keep and .recent) and .unused_images[0].recent' "$root/result" >/dev/null
if (( EUID != 0 )); then
    chmod 600 "$root/state"
    rc=0
    main docker --json > "$root/result" || rc=$?
    chmod 700 "$root/state"
    [[ $rc == 3 ]] && jq -e '.error=="history"' "$root/result" >/dev/null || exit 1
fi
printf 'invalid\n' > "$root/state/usage.json"
run 3 docker --remember
[[ $(<"$root/state/usage.json") == invalid ]]
echo 'Historique facultatif : rattachements mémorisés et état corrompu préservé'
rm "$root/up" "$root/pulled"
run 3 docker --stack all --apply --yes --backup-confirmed
[[ ! -e $root/up && ! -e $root/pulled ]]
containers=${containers//portainer\/portainer-ce:lts/nginx:stable}
model=${model//portainer\/portainer-ce:lts/nginx:stable}
run 0 docker --stack all --apply --yes --backup-confirmed
[[ -f $root/up && -f $root/pulled ]]
# shellcheck disable=SC2317
dock_local_id() { printf 'sha256:%s\n' "$(hex 5)"; }
run 1 docker --stack all --apply --yes --backup-confirmed
jq -e '.verified==[]' "$root/result" >/dev/null
echo 'Lot autorisé : Portainer exclu, image inattendue après redéploiement refusée'
