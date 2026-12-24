#!/usr/bin/env bash
# Inventaire des agents : Bash 4+, jq et coreutils, sans réseau ni installation.
# Usage : bash tests/agents.test.sh ; TMPDIR facultatif ; 0 succès, sinon échec.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../maintenance.sh
source ./maintenance.sh

box=$(mktemp -d)
trap 'rm -rf -- "$box"' EXIT
export HOME=$box XDG_DATA_HOME=$box/.local/share
original_path=$box/bin
mkdir -p "$original_path" "$box/lib/node_modules/@openai/codex/bin"
pkg=$box/lib/node_modules/@openai/codex
printf '%s\n' '{"name":"@openai/codex","version":"1.9.0"}' > "$pkg/package.json"
# shellcheck disable=SC2016
printf '#!/bin/sh\ntouch "$HOME/executed"\n' > "$pkg/bin/codex.js"
chmod +x "$pkg/bin/codex.js"
ln -s "$pkg/bin/codex.js" "$original_path/codex"
ln -s "$pkg/bin/codex.js" "$original_path/pi"
# shellcheck disable=SC2034
role=vm os=debian json=true online=false
report=$(agents_report)
printf '%s\n' "$report" | jq -es 'length == 1 and (.[0] | .read_only and (.online == false) and
    (.agents | any(.id == "codex" and .detected and .version == "1.9.0" and .latest == null)) and
    (.agents | any(.id == "pi" and .detected and .version == null)))' >/dev/null
[[ ! -e $box/executed && $report != *"$box"* ]]
# Le lanceur est un indice, pas une preuve d'installation du paquet.
mkdir -p "$HOME/.local/share/applications"
cp "$pkg/bin/codex.js" "$HOME/.local/share/applications/cursor.desktop"
dpkg-query() {
    case ${!#} in code) printf 'installed 1.99.0-123' ;; *) return 1 ;; esac
}
report=$(agents_report)
printf '%s\n' "$report" | jq -e '(.agents | any(.id=="cursor" and .kind=="desktop" and .detected and .version==null)) and
    (.agents | any(.id=="code" and .kind=="desktop" and .version=="1.99.0-123"))' >/dev/null
[[ ! -e $box/executed ]]
# Transport simulé : seuls les agents repérés sont interrogés.
agent_http() {
    printf '%s\n' "$1" >> "$box/urls"
    case $1 in
        https://registry.npmjs.org/@openai%2fcodex/latest) printf '{"version":"1.10.0"}' ;;
        https://registry.npmjs.org/@earendil-works%2fpi-coding-agent/latest) printf '{"version":"invalid-touch"}' ;;
        https://update.code.visualstudio.com/api/releases/stable) return 28 ;;
        *) return 1 ;;
    esac
}
agents_report >/dev/null
[[ ! -e $box/urls ]]
online=true
report=$(agents_report)
printf '%s\n' "$report" | jq -e '.online and (.agents | any(.id=="codex" and .latest=="1.10.0" and .status=="newer_upstream")) and
    (.agents | any(.id=="pi" and .latest==null and .status=="unavailable")) and
    (.agents | any(.id=="cursor" and .status=="manual")) and
    (.agents | any(.id=="code" and .status=="unavailable"))' >/dev/null
[[ $(grep -c 'registry.npmjs.org' "$box/urls") == 2 && $report != *touch* ]]
[[ $(grep -c 'update.code.visualstudio.com' "$box/urls") == 1 ]]
json=false
text=$(agents_report)
[[ $text == *'lecture seule'* && $text == *'plus récente en amont'* && $text == *'Canal'* ]]
[[ ! -e $box/executed ]]
# Le binaire autonome Codex encode la version dans le répertoire de publication.
release=$box/standalone/releases/2.0.0-x86_64-unknown-linux-musl/bin
mkdir -p "$release"
cp "$pkg/bin/codex.js" "$release/codex"
ln -sf "$release/codex" "$original_path/codex"
json=true
agents_report | jq -e '.agents | any(.id=="codex" and .version=="2.0.0" and .status=="newer_local")' >/dev/null
[[ ! -e $box/executed ]]
# Métadonnées de l’environnement virtuel associé, sans importer Python.
venv=$box/venv
mkdir -p "$venv/bin" "$venv/lib/python3.12/site-packages/aider_chat-0.80.1.dist-info"
cp "$pkg/bin/codex.js" "$venv/bin/aider"
ln -s "$venv/bin/aider" "$original_path/aider"
online=false
agents_report | jq -e '.agents | any(.id=="aider" and .version=="0.80.1")' >/dev/null
[[ ! -e $box/executed ]]
# Une réponse surdimensionnée ne doit pas devenir un argument du processus suivant.
agent_http() { jq -nc '{version:("9" * 140000)}'; }
online=true
agents_report | jq -e '.agents | any(.id=="codex" and .status=="unavailable")' >/dev/null
# VS Code ajoute une révision Debian numérique à la version éditeur.
agent_http() {
    case $1 in
        https://update.code.visualstudio.com/api/releases/stable) printf '["1.99.0"]' ;;
        *) return 1 ;;
    esac
}
agents_report | jq -e '.agents | any(.id=="code" and .version=="1.99.0-123" and .status=="same")' >/dev/null
printf 'Agents : OK\n'
# Lanceurs Linux et version de base de l'installation standard Hermes.
online=false
mkdir -p "$HOME/.hermes/hermes-agent" "$HOME/.local/bin"
cp "$pkg/bin/codex.js" "$HOME/.local/bin/hermes"
original_path=$HOME/.local/bin:$original_path
printf '%s\n' '{"baseVersion":"1.0.1"}' > "$HOME/.hermes/hermes-agent/install-stamp.json"
touch "$HOME/.local/share/applications/"{com.nousresearch.hermes,claude-desktop,codex-desktop}.desktop
agents_report | jq -e '(.agents|any(.id=="hermes" and .version=="1.0.1")) and
    ([.agents[]|select(.kind=="desktop" and .detected)|.id]|contains(["com.nousresearch.hermes","claude-desktop","codex-desktop"]))' >/dev/null
[[ ! -e $box/executed ]]
