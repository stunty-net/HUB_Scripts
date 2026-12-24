#!/usr/bin/env bash
# Menus CT et VM : vrai terminal, aucun accès PVE ni changement système.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
export LC_ALL=C LANG=C

if [[ ${1:-} == --tty ]]; then
    shift
    : "${GUEST:?}" "${DISTRO:?}" "${SCENARIO:?}" "${LOG:?}"
    local_role() { printf '%s\n' "$GUEST"; }
    detect_os() { printf '%s\n' "$DISTRO"; }
    disk_stats() { echo '7340032 26'; }
    service_state() { echo absent; }
    is_root() { [[ $SCENARIO != user ]]; }
    agents_report() { printf 'agents en ligne : %s\n' "$online"; }
    engine_report() { printf 'moteur : %s\n' "$mode"; }
    docker_report() { printf 'docker en ligne : %s\n' "$online"; }
    cleanup_report() { printf 'assistant : %s\n' "$interactive"; }
    portainer_report() { printf 'portainer : %s\n' "$mode"; }
    post_install() { exit 91; }
    guests() { exit 92; }
    write_cron() { exit 93; }
    # Contrôler aussi les raccourcis masqués sur une installation minimale.
    menu_tool() {
        case $SCENARIO:$1 in
            minimal:apt-get|minimal:locale|minimal:jq|no_lock:flock) return 1 ;;
            *) return 0 ;;
        esac
    }
    # Doubler les moteurs à effets ; conserver la vraie confirmation APT.
    worker() {
        printf '%s:%s\n' "$1" "$2" >> "$LOG"
        case $2:$SCENARIO in
            plan:blocked) echo 'sensitive 1 0 docker-ce false' ;;
            plan:broken) echo 'truncated' ;;
            plan:*) echo 'planned 1 0 hello false' ;;
            apply:*) echo 'applied 1 0 hello false' ;;
            *) return 1 ;;
        esac
    }
    locale_inventory() {
        printf 'C\nC.utf8\n'
        if [[ $SCENARIO == missing ]]; then cat "$LOG"; fi
    }
    locale_config() { if [[ $SCENARIO == missing ]]; then echo LANG=fr_FR.UTF-8; else echo LANG=C; fi; }
    # Conserver le vrai moteur (confirmation et relecture comprises) ; seul
    # son préfixe de fichiers change. Aucun accès en écriture au système.
    sandbox=${LOG%/*}/locale
    trusted_path() { [[ $1 == "$sandbox"/* && -f $1 && ! -L $1 ]]; }
    lock_run() { [[ $SCENARIO == missing && $1 == guest ]] || exit 94; }
    # Appels indirects depuis real_fix_locales, chargée ci-dessous. La sonde
    # command -v doit trouver localedef, sans jamais pouvoir le lancer en vrai.
    # shellcheck disable=SC2317
    {
        disk_ok() { return 0; }
        dpkg() { [[ $1 == --audit ]]; }
        localedef() { exit 98; }
        compile_locale() { printf '%s\n' "$1" >> "$LOG"; }
    }
    # shellcheck source=/dev/null
    source <(declare -f fix_locales | sed '1s/^fix_locales/real_fix_locales/')
    fix_locales() {
        [[ $SCENARIO == missing && $mode == fix && $yes == false && -n $missing ]] || exit 97
        real_fix_locales "$sandbox"
    }
    if [[ $SCENARIO == small ]]; then stty rows 12 cols 40; fi
    main "$@"
    exit
fi

root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
run() {
    local want=$1 keys=$2 args=${3:-} rc=0
    : > "$root/log"
    printf '%s' "$keys" | SHELL=/bin/sh GUEST="${guest:-lxc}" DISTRO="${distro:-debian}" \
        LOG="$root/log" TERM="${term:-xterm}" NO_COLOR='' SCENARIO="${scenario:-user}" \
        timeout 10 script -qec "bash tests/menu.test.sh --tty $args" /dev/null > "$root/tty" || rc=$?
    if [[ $rc != "$want" ]]; then printf '%s : %s attendu, %s reçu\n' "$args" "$want" "$rc" >&2; exit 1; fi
}
seen() { grep -Fq -- "$1" "$root/tty" || { printf 'Absent : %s\n' "$1" >&2; exit 1; }; }
absent() { if grep -Fq -- "$1" "$root/tty"; then printf 'Inattendu : %s\n' "$1" >&2; exit 1; fi; }
no_host() { absent Homelab; absent Personnaliser; absent Inventaire; absent 'Dépôts seuls'; }
run 0 $'\n'
seen 'CT LXC'; seen 'Simuler APT'; seen 'Vérifier les locales'; seen 'Aperçu cron'; seen 'Quitter'
seen $'\e[?1049h'; seen $'\e[?25h\e[?1049l'; no_host
absent 'Mettre à jour'; absent 'Générer les locales'; [[ ! -s $root/log ]]
guest=vm distro=ubuntu run 0 $'\e[B\n' menu
seen 'VM · ubuntu'; seen 'simulation sur index locaux'; no_host
[[ $(< "$root/log") == vm:plan ]]
run 0 $'5\n'
seen 'agents en ligne : true'
run 0 $'6\n'
seen 'moteur : plan'
term=dumb run 0 $'7\n'
seen 'docker en ligne : false'
run 0 $'8\n'
seen 'assistant : false'
scenario=root run 0 $'8\n'
seen 'assistant : true'
term=dumb run 0 $'9\n'
seen 'portainer : plan'
run 0 $'d\n2\n'
seen 'Revenir au menu'; seen 'locales système disponibles'; no_host
[[ ! -s $root/log ]]
run 0 $'p\nOUI\n'; no_host; [[ ! -s $root/log ]]
run 0 $'M\nOUI\n'; absent 'Taper OUI'; [[ ! -s $root/log ]]
run 0 $'4\n' menu
seen 'upgrade --plan'; seen 'locales --check'; no_host
echo 'Invités : rôles, raccourcis, flèches et consultation sans root OK'

term=dumb guest=vm run 0 $'P\nM\n2\n'
seen 'Votre choix'; seen 'locales système disponibles'; absent $'\e['; no_host
scenario=small run 0 $'0\n' menu
seen 'Votre choix'; absent $'\e[?1049h'
run 0 $'3\n03:15\n' 'menu --no-color'
seen 'Aperçu uniquement'; seen '15 3 * * * root'; seen 'upgrade --plan --json'; absent 'guests --auto'
run 0 $'3\n\n'; absent '15 3'; absent 'Aperçu uniquement'
run 2 $'3\n25:61\n'; seen 'HH:MM'; absent 'Aperçu uniquement'
echo 'Invités : menu texte, horaire validé et aperçu seul OK'

scenario=root run 0 $'m\nOUI\n'
seen 'Mettre à jour'; absent 'Générer les locales'; no_host
[[ $(< "$root/log") == $'lxc:plan\nlxc:apply' && $(grep -c 'Taper OUI' "$root/tty") == 1 ]]
awk '/\033\[\?1049l/{closed=NR} /simulation sur index locaux/{plan=NR} /Taper OUI/{ok=NR} /mise à jour effectuée/{done=NR}
    END {exit !(closed && closed<=plan && plan<ok && ok<=done)}' "$root/tty"
scenario=root guest=vm run 0 $'M\noui\n' 'menu --no-color'
seen 'Annulé'; [[ $(< "$root/log") == vm:plan ]]
scenario=blocked run 3 $'M\nOUI\n'
seen 'lot bloqué'; absent 'Taper OUI'; [[ $(< "$root/log") == lxc:plan ]]
scenario=broken run 1 $'M\nOUI\n'
seen 'résultat indéterminé'; absent 'Taper OUI'; [[ $(< "$root/log") == lxc:plan ]]
mkdir -p "$root/locale/etc" "$root/locale/usr/share/i18n"
printf 'LANG=fr_FR.UTF-8\n' > "$root/locale/etc/locale.conf"
printf 'fr_FR.UTF-8 UTF-8\n' > "$root/locale/usr/share/i18n/SUPPORTED"
: > "$root/locale/etc/locale.gen"
scenario=missing run 0 $'l\n\n'
seen 'Générer les locales'; seen 'Générer fr_FR.UTF-8'; seen 'annulé'
[[ ! -s $root/log && ! -s $root/locale/etc/locale.gen ]]
scenario=missing run 0 $'L\noui\n' 'menu --no-color'
seen 'annulé'; [[ ! -s $root/log && ! -s $root/locale/etc/locale.gen ]]
scenario=missing guest=vm run 0 $'L\nOUI\n'
seen 'génération vérifiée'; [[ $(grep -c 'Taper OUI' "$root/tty") == 1 ]]
[[ $(< "$root/log") == fr_FR.UTF-8 && $(< "$root/locale/etc/locale.gen") == $'\nfr_FR.UTF-8 UTF-8' ]]
scenario=root run 0 $'L\nOUI\n'
absent 'Générer les locales'; [[ ! -s $root/log ]]
scenario=root run 0 $'Md\n\nOUI\n'
absent 'Taper OUI'; [[ ! -s $root/log ]]
scenario=minimal run 0 $'1\nOUI\n'
absent 'Simuler APT'; absent 'Aperçu cron'; absent 'Vérifier les locales'; absent 'Mettre à jour'
[[ ! -s $root/log ]]
scenario=minimal run 0 $'\e[B\n'
seen 'commandes sans menu'; absent 'upgrade --plan'; absent 'locales --check'; [[ ! -s $root/log ]]
scenario=no_lock run 0 $'M\nOUI\n'
seen 'Simuler APT'; absent 'Mettre à jour'; [[ ! -s $root/log ]]
echo 'Invités : confirmation unique, refus avant écriture et locales ciblées OK'

for guest in ambiguous unknown container; do
    run 0 $'M\nOUI\n'; seen 'Diagnostic local'; absent 'Simuler APT'; absent 'Votre choix'; absent $'\e[?1049h'
    run 3 $'M\nOUI\n' menu; [[ ! -s $root/log ]]
done
unset guest
distro=alpine run 0 $'M\nOUI\n'; seen 'Diagnostic local'; absent $'\e[?1049h'
distro=alpine run 3 $'M\nOUI\n' menu
for args in 'check' '--json' 'check --json' '--no-color' '2>/dev/null' '</dev/null' '>/dev/null'; do
    scenario=root run 0 $'M\nOUI\n' "$args"; absent $'\e[?1049h'; absent 'Votre choix'; [[ ! -s $root/log ]]
done
for args in 'menu --yes' 'menu --apply' 'menu --fix' 'menu --json' 'menu --homelab' 'menu --install --yes' 'menu --auto'; do
    run 2 $'M\nOUI\n' "$args"; absent 'Votre choix'; absent $'\e[?1049h'; [[ ! -s $root/log ]]
done
./maintenance.sh --help --json | jq -e '.commands.menu==[] and any(.rules[]; contains("CT/VM"))' >/dev/null
echo 'Invités : rôles non pris en charge, redirections et contrat agent OK'

# La CLI doit restaurer le terminal avant de rendre la main, même si le
# signal vise tout le groupe. Aucun clavier simulé, aucune action choisie.
python3 - "$root/log" <<'PY'
import os, pty, select, signal, subprocess, sys, termios, time

env = dict(os.environ, GUEST='lxc', DISTRO='debian', LOG=sys.argv[1],
           TERM='xterm', NO_COLOR='', SCENARIO='user')
for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
    master, slave = pty.openpty()
    before = termios.tcgetattr(slave)
    proc = subprocess.Popen(['bash', 'tests/menu.test.sh', '--tty'],
                            stdin=slave, stdout=slave, stderr=slave, env=env, start_new_session=True)
    try:
        deadline = time.monotonic() + 5
        while termios.tcgetattr(slave)[3] & termios.ICANON:
            assert time.monotonic() < deadline and proc.poll() is None, 'Menu inactif'
            time.sleep(0.01)
        os.killpg(proc.pid, sig)
        code = proc.wait(timeout=5)
        assert code == 128 + sig, (sig.name, code)
        assert termios.tcgetattr(slave) == before, sig.name
        screen = b''
        while select.select([master], [], [], 0)[0]:
            screen += os.read(master, 8192)
        assert screen.count(b'\x1b[?1049h') == screen.count(b'\x1b[?25h\x1b[?1049l') == 1, sig.name
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait()
        os.close(slave)
        os.close(master)
PY
echo 'Invités : curseur, écran et saisie restaurés après HUP, INT et TERM OK'
