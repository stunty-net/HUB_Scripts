#!/usr/bin/env bash
# Dépôt et clé de test éphémères. Pas de connexion GitHub ni d'accès aux clés de l'utilisateur.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh
root=$(mktemp -d)
export GNUPGHOME=$root/gnupg
mkdir -m 700 "$GNUPGHOME"
trap 'gpgconf --homedir "$GNUPGHOME" --kill gpg-agent || :; rm -rf -- "$root"' EXIT
export LC_ALL=C
gpg --batch --passphrase '' --quick-generate-key 'Local test only' ed25519 sign 0 2>/dev/null
gpg --batch --export > "$root/keyring.gpg"
file=$root/proxmox-maintenance.sh
cp ./maintenance.sh "$file"
make_release() {
    awk -v v="$1" '/^VERSION=/{print "VERSION="v; next} {print}' ./maintenance.sh > "$root/release"
    gpg --batch --yes --detach-sign -o "$root/release.sig" "$root/release"
}
# Les doubles remplacent seulement le téléchargement et la barrière système.
fetch_release() {
    case $1 in
        https://raw.githubusercontent.com/stunty-net/HUB_Scripts/main/Proxmox/maintenance.sh) cp "$root/release" "$2" ;;
        https://raw.githubusercontent.com/stunty-net/HUB_Scripts/main/Proxmox/maintenance.sh.sig) cp "$root/release.sig" "$2" ;;
        *) return 1 ;;
    esac
}
run() {
    local want=$1 rc=0
    mode=$2 json=true yes=true update_release "$file" "$root/keyring.gpg" > "$root/result" || rc=$?
    [[ $rc == "$want" ]] || { printf 'Code %s au lieu de %s\n' "$rc" "$want" >&2; exit 1; }
    jq -e 'type=="object"' "$root/result" >/dev/null
}
make_release 0.0.1; run 3 apply
make_release "$VERSION"; run 0 plan
printf '# divergence\n' >> "$root/release"
gpg --batch --yes --detach-sign -o "$root/release.sig" "$root/release"
run 3 apply
make_release 9.0.0; printf '# après signature\n' >> "$root/release"; run 3 apply
cmp ./maintenance.sh "$file"
make_release 9.0.0; run 0 plan; cmp ./maintenance.sh "$file"
printf 'sauvegarde manuelle\n' > "$file.previous"
run 3 apply
[[ $(<"$file.previous") == 'sauvegarde manuelle' ]]; rm "$file.previous"
# Le candidat affiche la bonne version mais signale un échec.
awk '{print} /^main\(\) \{/ {print "    if [ \"$1\" = --version ]; then echo 9.0.0; return 1; fi"}' "$root/release" > "$root/candidate"
mv "$root/candidate" "$root/release"
gpg --batch --yes --detach-sign -o "$root/release.sig" "$root/release"
run 1 apply; cmp ./maintenance.sh "$file"
make_release 9.0.0
run 0 apply
cmp "$root/release" "$file"; cmp ./maintenance.sh "$file.previous"
[[ -x $file && $($file --version) == 9.0.0 ]]
shopt -s nullglob
left=("$root"/.pm-*)
[[ ${#left[@]} == 0 ]]
echo 'GitHub simulé : signatures réelles, altération, régression, vérification, copie précédente OK'
