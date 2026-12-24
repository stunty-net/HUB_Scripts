#!/usr/bin/env bash
# Contrat Portainer hors réseau, clé et API synthétiques.
set -euo pipefail
unset PORTAINER_API_KEY PORTAINER_BASE_URL
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
export sandbox PATH="$sandbox:$PATH"
export PORTAINER_BASE_URL=https://test.invalid:9443 PORTAINER_API_KEY=FAKE_CANARY
is_root() { return 0; }
lock_run() { [ "$1" = guest ] && [ "$scenario" != locked ]; }
cat > "$sandbox/curl" <<'DOUBLE'
#!/usr/bin/env bash
set -euo pipefail
url=${!#}
[[ $1 == -q && $url == https://test.invalid:9443/api/* && ! ${PORTAINER_API_KEY+x} ]]
[[ $* != *CANARY* && $* != *PRIVATE* && $* != *insecure* && $* != *location* ]]
[[ " $* " != *' -k '* && " $* " != *' -L '* && " $* " == *' --proto =https '* ]]
route=${url#*/api/}
printf '%s\n' "$route" >> "$sandbox/log"
if [[ $route != system/status ]]; then
    read -r header <&3
    [[ $header == 'X-API-Key:'" FAKE_CANARY" ]]
fi
case $route in
    system/status)
        case $scenario in
            async|failed) printf '{"Version":"2.42.0","InstanceID":"instance"}' ;;
            old) printf '{"Version":"2.33.0","InstanceID":"instance"}' ;;
            redirect) printf '{"Version":"2.39.0","InstanceID":"instance"}\n302'; exit 0 ;;
            tls) exit 60 ;;
            *) printf '{"Version":"2.39.0","InstanceID":"instance"}' ;;
        esac ;;
    endpoints)
        if [[ $scenario == echo_key ]]; then printf '[{"Id":7,"Name":"FAKE_CANARY"}]\n200'; exit 0; fi
        printf '[{"Id":7,"Name":"lab","Status":1,"Type":1,"URL":"unix:///var/run/docker.sock"}]' ;;
    endpoints/7/docker/version) printf '{"Version":"28.1.0","ApiVersion":"1.49"}' ;;
    endpoints/7/docker/info) printf '{"ID":"engine","Swarm":{"LocalNodeState":"inactive"}}' ;;
    stacks|stacks/9|stacks/9\?endpointId=7)
        row='{"Id":9,"Name":"app","Type":2,"Status":1,"EndpointId":7,"SwarmId":"","GitConfig":null,"EntryPoint":"docker-compose.yml","AdditionalFiles":null,"FromAppTemplate":false,"AutoUpdate":null,"UpdateDate":1,"Env":[{"name":"VAR","value":"PRIVATE"}]}'
        if [[ $route == *'?'* ]]; then
            [[ " $* " == *' --request PUT '* && " $* " == *' --data-binary @- '* ]]
            jq -e '.=={Env:[{name:"VAR",value:"PRIVATE"}],StackFileContent:"services:\n  web:\n    image: nginx:stable\n# PRIVATE\n",Prune:false,RepullImageAndRedeploy:true}' >/dev/null
            touch "$sandbox/put"
            if [[ $scenario == timeout ]]; then exit 28; fi
        fi
        if [[ -e $sandbox/put && $scenario != stale ]]; then row=$(printf '%s' "$row" | jq '.UpdateDate=2'); fi
        if [[ $route == stacks/9 && $scenario == drift && $(grep -cx stacks/9 "$sandbox/log") == 2 ]]; then
            row=$(printf '%s' "$row" | jq '.Env=[]')
        fi
        if [[ -e $sandbox/put && ( $scenario == async || $scenario == failed ) ]]; then
            if [[ $route == *'?'* || ! -e $sandbox/polled ]]; then
                row=$(printf '%s' "$row" | jq '.Status=3|.DeploymentStatus=[{Status:3,Time:2}]')
                if [[ $route == stacks/9 ]]; then touch "$sandbox/polled"; fi
            elif [[ $scenario == failed ]]; then
                row=$(printf '%s' "$row" | jq '.DeploymentStatus=[{Status:4,Time:3}]')
            else
                row=$(printf '%s' "$row" | jq '.DeploymentStatus=[{Status:3,Time:2},{Status:1,Time:3}]')
            fi
        fi
        case "$scenario" in
            pending_239) if [[ $route == *'?'* ]]; then row=$(printf '%s' "$row" | jq '.Status=3'); fi ;;
            contradictory) if [[ $route == stacks ]]; then row=$(printf '%s' "$row" | jq '.GitConfig={}'); fi ;;
            git) row=$(printf '%s' "$row" | jq '.GitConfig={}') ;;
            swarm) row=$(printf '%s' "$row" | jq '.Type=1') ;;
            edge) row=$(printf '%s' "$row" | jq '.EdgeStackId=1') ;;
            inactive) row=$(printf '%s' "$row" | jq '.Status=2') ;;
            missing) row=$(printf '%s' "$row" | jq 'del(.GitConfig)') ;;
        esac
        case $route in
            stacks) if [[ $scenario == duplicate ]]; then printf '[%s,%s]' "$row" "$row"; else printf '[%s]' "$row"; fi ;;
            *) printf '%s' "$row" ;;
        esac ;;
    stacks/9/file)
        if [[ $scenario == changed && $(grep -cx stacks/9/file "$sandbox/log") == 2 ]]; then
            printf '{"StackFileContent":"different"}\n200'; exit 0
        fi
        printf '%s' '{"StackFileContent":"services:\n  web:\n    image: nginx:stable\n# PRIVATE\n"}' ;;
    endpoints/7/docker/containers/json\?all=1)
        if [[ $scenario == vanished && -e $sandbox/put ]]; then printf '[]\n200'; exit 0; fi
        image=nginx:stable
        if [[ $scenario == self ]]; then image=portainer/portainer-ce; fi
        printf '[{"Id":"%064d","Names":["/app-web-1"],"Image":"%s","State":"running","Labels":{"com.docker.compose.project":"app","com.docker.compose.service":"web"}}]' 1 "$image" ;;
    endpoints/7/docker/images/nginx:stable/json)
        n=4
        if [[ $scenario == wrong_image ]]; then n=8; fi
        printf '{"Id":"sha256:%064d"}' "$n" ;;
    endpoints/7/docker/containers/*/json)
        health=healthy
        if [[ $scenario == broken && -e $sandbox/put ]]; then health=starting; fi
        if [[ $scenario == sick ]]; then health=unhealthy; fi
        printf '{"Id":"%064d","Image":"sha256:%064d","State":{"Running":true,"Status":"running","Restarting":false,"Paused":false,"Health":{"Status":"%s"}},"Mounts":[],"RestartCount":0}' 1 4 "$health" ;;
    *) exit 99 ;;
esac
printf '\n200'
DOUBLE
cat > "$sandbox/docker" <<'DOUBLE'
#!/usr/bin/env bash
set -euo pipefail
[[ ! ${PORTAINER_API_KEY+x} && $* == *'config'* && $* == *'--no-interpolate'* && $* != *PRIVATE* ]]
grep -q 'image: nginx:stable'
printf '{"services":{"web":{"image":"nginx:stable"}}}'
DOUBLE
chmod +x "$sandbox/curl" "$sandbox/docker"

check_port() {
    local scenario=$1 mode=$2 endpoint=$3 stack=$4 expected=$5 puts=$6 rc=0
    # Variables dynamiques de maintenance.sh
    # shellcheck disable=SC2034
    local json=true role=${7:-vm} os=debian backup_ok=${8:-true} yes=${9:-true}
    export scenario
    : > "$sandbox/log"
    rm -f "$sandbox/put" "$sandbox/polled"
    portainer_report > "$sandbox/out" 2> "$sandbox/err" || rc=$?
    if ! { [ "$rc" = "$expected" ] && [ "$(grep -c '^stacks/9?' "$sandbox/log" || :)" = "$puts" ] &&
        ! grep -Eq 'CANARY|PRIVATE' "$sandbox/out" "$sandbox/err" &&
        jq -es --argjson rc "$rc" 'length==1 and (if $rc==0 then .[0].error==null else .[0].code==$rc end)' "$sandbox/out" >/dev/null; }; then
        printf 'Échec %s (%s) : retour %s attendu %s\n' "$scenario" "$mode" "$rc" "$expected" >&2
        exit 1
    fi
}
check_port discovery plan '' '' 0 0
jq -e '.read_only and .endpoints==["lab"]' "$sandbox/out" >/dev/null
check_port echo_key plan '' '' 1 0
check_port inventory plan lab '' 0 0
jq -e '.stacks==["app"]' "$sandbox/out" >/dev/null
check_port absent plan LAB '' 3 0
check_port duplicate plan lab app 3 0
check_port all plan lab all 3 0
check_port target plan lab app 0 0
jq -e '.read_only and .services==["web"]' "$sandbox/out" >/dev/null
for bad in contradictory git swarm edge inactive missing sick self; do
    check_port "$bad" plan lab app 3 0
done
check_port apply apply lab app 0 1
jq -e '.read_only==false and .verified==true' "$sandbox/out" >/dev/null
for bad in locked drift changed; do check_port "$bad" apply lab app 3 0; done
check_port backup apply lab app 3 0 vm false
check_port yes apply lab app 3 0 vm true false
check_port role apply lab app 3 0 ambiguous
check_port wildcard apply lab all 3 0
check_port everything apply lab '' 3 0
for bad in pending_239 broken timeout stale vanished wrong_image; do
    check_port "$bad" apply lab app 1 1
    grep -A 30 '^stacks/9?' "$sandbox/log" | grep -q '^stacks/9$'
done
for bad in old tls redirect; do
    check_port "$bad" plan lab app 1 0
    [ "$(wc -l < "$sandbox/log")" = 1 ]
done
PORTAINER_BASE_URL=http://test.invalid check_port http plan lab app 3 0
PORTAINER_BASE_URL=https://user@test.invalid check_port userinfo plan lab app 3 0
PORTAINER_API_KEY=$'test\nsecond' check_port injection plan lab app 3 0
check_port async apply lab app 0 1
check_port failed apply lab app 1 1
printf 'Portainer : inventaires, garde-fous, PUT unique et relectures OK\n'
scenario=discovery endpoint='' stack='' role=lxc os=debian mode=plan json=false portainer_report > "$sandbox/text"
grep -q 'Environnements' "$sandbox/text"
grep -q 'lab' "$sandbox/text"
unset PORTAINER_API_KEY
rc=0
json=true portainer_report > "$sandbox/out" || rc=$?
[[ $rc == 3 ]]
jq -e '.error=="portainer_config"' "$sandbox/out" >/dev/null
