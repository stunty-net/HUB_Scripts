#!/usr/bin/env bash
# Bilan et mise à jour Docker sur doubles. Bash, jq, dpkg (comparaisons).
# Usage : bash tests/engine.test.sh ; aucune variable requise ; 0 succès, sinon échec.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh

log=$(mktemp -d)
trap 'rm -rf -- "$log"' EXIT
role=lxc os=debian mode=plan yes=false json=true fault=none
is_root() { [[ $fault != root ]]; }
lock_run() { echo "lock $1" >> "$log/events"; [[ $1 == guest && $fault != lock ]]; }
disk_ok() { [[ $fault != disk ]]; }
service_state() {
    echo service >> "$log/events"
    case $fault in inactive|unknown) echo "$fault" ;; *) echo active ;; esac
}
timeout() { shift; "$@"; }
docker() { echo docker >> "$log/events"; [[ $fault != daemon && $* == "--host unix:///var/run/docker.sock info" ]]; }
dpkg() {
    case $1 in
        --audit) if [[ $fault == audit ]]; then echo anomalie; fi ;;
        --compare-versions) command dpkg "$@" ;;
        *) return 1 ;;
    esac
}
dpkg-query() {
    case $fault in
        absent) printf 'docker-ce rc  1 amd64\ndockerXio ii  1 amd64\ncontainerdXio ii  1 amd64\n'; return ;;
        held) echo 'docker-ce hi  1 amd64'; return ;;
        family) printf '%s ii  1 amd64\n' docker.io containerd docker-buildx docker-compose-v2; return ;;
    esac
    local v=1
    if [[ -f $log/applied && $fault != stale ]]; then v=2; fi
    printf 'docker-ce ii  %s amd64\ndocker-compose-plugin ii  1 amd64\nlibc6 ii  1 amd64\n' "$v"
}
apt-cache() {
    case $fault in
        downgrade) echo '  Candidate: 0'; return ;;
        no_candidate) echo '  Candidate: (none)'; return ;;
        malformed) echo '  Candidate: 2 invalid'; return ;;
    esac
    case ${!#} in docker-ce) echo '  Candidate: 2' ;; *) echo '  Candidate: 1' ;; esac
}
apt-get() {
    case " $* " in
        *' check '*) [[ $fault != check ]] ;;
        *' update '*) echo update >> "$log/events"; [[ $fault != update ]] ;;
        *' -s '*' install '*|*' -s install '*)
            echo simulation >> "$log/events"
            case $fault in
                other) printf '1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.\nInst libc6 [1] (2 repo [amd64])\nConf libc6 (2 repo [amd64])\n'; return ;;
                extra) echo 'Conf libc6 (1 repo [amd64])' ;;
                removal) echo 'Remv libc6' ;;
                truncated) return 0 ;;
                warning) echo 'W: incohérence' >&2 ;;
                new) echo 'Inst containerd (2 repo [amd64])' ;;
                bad_arch) printf '1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.\nInst docker-ce [1] (2 repo [arm64])\nConf docker-ce (2 repo [arm64])\n'; return ;;
                version) printf '1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.\nInst docker-ce [1] (3 repo [amd64])\nConf docker-ce (3 repo [amd64])\n'; return ;;
            esac
            printf '1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.\nInst docker-ce [1] (2 repo [amd64])\nConf docker-ce (2 repo [amd64])\n'
            ;;
        *' install '*)
            echo install >> "$log/events"
            [[ " $* " == *' --only-upgrade '* && " $* " == *' --no-remove '* && " $* " == *' docker-ce=2 '* ]] || return 1
            local option
            for option do
                case $option in DPkg::Pre-Install-Pkgs::=*)
                    printf '%s\n' fake.deb | bash -c "${option#*=}" || return 1
                    touch "$log/applied"; return ;;
                esac
            done
            return 1 ;;
        *) echo unexpected >> "$log/events"; return 1 ;;
    esac
}
: > "$log/events"
engine_report > "$log/report"
jq -e '.read_only and .status=="planned" and (.packages|length)==2 and .packages[0]=={name:"docker-ce",installed:"1",candidate:"2"}' "$log/report" >/dev/null
[[ $(<"$log/events") == simulation ]]
printf 'OK engine plan\n'
dpkg-deb() {
    case $3 in
        Package) if [[ $fault == drift ]]; then echo libc6; else echo docker-ce; fi ;;
        Version) echo 2 ;;
        Architecture) echo amd64 ;;
    esac
}
export -f dpkg-deb
export fault
reject() {
    : > "$log/events"; rm -f "$log/applied"
    if engine_report > "$log/report"; then echo "Accepté à tort : $fault" >&2; exit 1; fi
    jq -e '.status != "applied" and .status != "planned"' "$log/report" >/dev/null
    case $fault in
        daemon) [[ -f $log/applied ]]; jq -e '.status=="daemon" and .packages[0].installed=="2"' "$log/report" >/dev/null ;;
        stale) [[ -f $log/applied ]] ;;
        drift) [[ ! -f $log/applied ]] && grep -qx install "$log/events" ;;
        *) ! grep -Eq 'install|unexpected' "$log/events" || exit 1 ;;
    esac
}
fault=absent
engine_report > "$log/report"
jq -e '.status=="absent" and .packages==[]' "$log/report" >/dev/null
fault=family
engine_report > "$log/report"
jq -e '.status=="current" and (.packages|length)==4' "$log/report" >/dev/null
for fault in held downgrade malformed no_candidate other extra removal truncated version; do reject; done
mode=apply fault=confirmation
reject
[[ ! -s $log/events ]]
yes=true role=pve-host fault=host
reject
role=vm os=alpine fault=os
reject
os=ubuntu
for fault in root lock disk audit check update unknown new bad_arch warning other extra removal truncated version drift stale daemon; do reject; done
fault=none
: > "$log/events"; rm -f "$log/applied"
engine_report > "$log/report"
jq -e '.read_only==false and .status=="applied" and .packages[0].installed=="2"' "$log/report" >/dev/null
[[ $(<"$log/events") == $'lock guest\nupdate\nsimulation\nservice\ninstall\nservice\ndocker' ]]
: > "$log/events"
engine_report > "$log/report"
jq -e '.status=="current"' "$log/report" >/dev/null
[[ $(<"$log/events") == $'lock guest\nupdate' ]]
fault=inactive
: > "$log/events"; rm -f "$log/applied"
engine_report > "$log/report"
[[ -f $log/applied && $(<"$log/events") != *docker* ]]
mode=plan yes=false json=false
engine_report > "$log/report"
grep -q 'docker-ce' "$log/report"
grep -q 'à jour' "$log/report"
printf 'OK engine refus, application et réexécution\n'
