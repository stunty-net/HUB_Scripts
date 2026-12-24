#!/usr/bin/env bash
# Nettoyage : moteur entièrement simulé, y compris au lancement sous PTY.
# Bash, jq, coreutils et script ; aucun accès Docker. Code non nul si échec.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export LC_ALL=C
local_role() { echo lxc; }
detect_os() { echo debian; }
dock_history_dir() { echo "$root/state"; }
trusted_path() { [[ $1 == "$root"/* ]]; }
img=$(printf 'sha256:%064d' 1)
# shellcheck disable=SC2317
dock_api() {
    case $1 in
        version) echo '{"ApiVersion":"1.52"}' ;;
        */containers/json*) echo '[]' ;;
        */images/json*)
            if [[ -e $root/image ]]; then echo '[]'; return; fi
            jq -cn --arg id "$img" '[{Id:$id,RepoTags:[]}]' ;;
        */volumes)
            if [[ -e $root/volume ]]; then echo '{"Volumes":[{"Name":"archive"}]}'; return; fi
            echo '{"Volumes":[{"Name":"cache"},{"Name":"archive"}]}' ;;
        */system/df\?*)
            if [[ ${fault:-} == drift ]]; then
                if [[ -e $root/recheck ]]; then fault=used; fi
                touch "$root/recheck"
            fi
            jq -cn --arg id "$img" --arg fault "${fault:-}" '
             {ImageUsage:{Items:[{Id:$id,Size:4096,SharedSize:1024,Containers:0,RepoTags:[]}]},
              VolumeUsage:{Items:[{Name:"cache",Driver:"local",Scope:"local",CreatedAt:"2026-01-01T00:00:00Z",
                Labels:{"maintenance.cleanup":"true"},UsageData:{Size:1024,RefCount:0}},
                {Name:"archive",Driver:"local",Scope:"local",UsageData:{Size:999,RefCount:0}}]}} |
              if $fault=="legacy" then {Images:.ImageUsage.Items,Volumes:.VolumeUsage.Items}
              elif $fault=="size" then .ImageUsage.Items[0].SharedSize=-1
              elif $fault=="keep" then .VolumeUsage.Items[0].Labels["maintenance.keep"]="true"
              elif $fault=="used" then .VolumeUsage.Items[0].UsageData.RefCount=1
              elif $fault=="tag" then .ImageUsage.Items[0].RepoTags=["x:latest"]
              elif $fault=="bad_array" then .ImageUsage.Items=null
              elif $fault=="volume_options" then .VolumeUsage.Items[0].Options={device:"other"}
              elif $fault=="no_permission" then del(.VolumeUsage.Items[0].Labels)
              elif $fault=="incomplete" then {} else . end' ;;
        *) return 1 ;;
    esac
}
# Remplacer le transport lui-même : même une erreur de sélection ne touche aucun socket.
curl() {
    echo "$*" >> "$root/deletes"
    case ${!#} in
        "http://localhost/v1.52/images/$img?force=false&noprune=true")
            if [[ $fault != stale ]]; then touch "$root/image"; fi
            printf 200 ;;
        'http://localhost/v1.52/volumes/cache?force=false') touch "$root/volume"; printf 204 ;;
        *) return 1 ;;
    esac
}
is_root() { true; }
lock_run() { [[ $1 == guest && $fault != locked ]]; }
if [[ ${1:-} == --tty ]]; then
    fault=$2
    jq() {
        if [[ ${!#} == 'any(.candidates[];.kind=="volume")' ]]; then
            case $fault in
                jq_error) echo false; return 5 ;;
                jq_invalid) echo null; return 0 ;;
            esac
        fi
        command jq "$@"
    }
    touch "$root/deletes"
    rc=0
    main cleanup --interactive || rc=$?
    printf 'DELETES=%s\n' "$(wc -l < "$root/deletes")"
    exit "$rc"
fi
run() {
    local rc=0 want=$1; shift
    main "$@" --json > "$root/result" || rc=$?
    [[ $want == "$rc" ]] || { cat "$root/result"; exit 1; }
    jq -se 'length==1' "$root/result" >/dev/null
}
for fault in none legacy; do
    run 0 cleanup --plan
    jq -e '.read_only and .estimated_bytes==4096 and (.candidates|length)==2 and .protected==1' "$root/result" >/dev/null
done
for fault in size keep used tag no_permission volume_options; do
    run 0 cleanup
    jq -e '(.candidates|length)==1' "$root/result" >/dev/null
done
fault=incomplete run 1 cleanup
fault=bad_array run 1 cleanup
fault=none
mkdir "$root/state"
jq -cn --arg id "$img" '{($id):(now|floor),cache:(now|floor)}' > "$root/state/usage.json"
run 0 cleanup
jq -e '.candidates==[] and .estimated_bytes==0' "$root/result" >/dev/null
rm "$root/state/usage.json"
run 2 cleanup --apply --yes
run 2 cleanup --interactive
run 2 cleanup --interactive --plan
run 2 docker --interactive
echo 'Nettoyage : estimation, historique et protections OK'
tty_case() {
    local rc=0
    printf '%s' "$4" | timeout 10 script -qec "bash tests/cleanup.test.sh --tty $1" /dev/null > "$root/out" || rc=$?
    if [[ $rc != "$2" ]] || ! grep -Fq "DELETES=$3" "$root/out"; then cat "$root/out"; exit 1; fi
}
tty_case none 0 0 $'\n'
tty_case none 2 0 $'0\n'
tty_case none 2 0 $'1,1\n'
tty_case none 2 0 $'8\n'
tty_case none 0 0 $'1\nOUI\n'
tty_case none 0 0 $'2\nSUPPRIMER 1\n'
tty_case jq_error 1 0 $'2\nSUPPRIMER 1\n'
tty_case jq_invalid 1 0 $'2\nSUPPRIMER 1\n'
tty_case locked 3 0 $'1\nSUPPRIMER 1\n'
tty_case drift 3 0 $'2\nSAUVEGARDE SUPPRIMER 1\n'
tty_case stale 1 1 $'1\nSUPPRIMER 1\n'
tty_case none 0 1 $'1\nSUPPRIMER 1\n'
tty_case none 0 2 $'1,2\nSAUVEGARDE SUPPRIMER 2\n'
grep -q '4096 o' "$root/out"
echo 'Nettoyage PTY : annulation, sélection, sauvegarde, dérive et relecture OK'
