#!/usr/bin/env bash
# Run as an ordinary user. Only synthetic Steam files are visible to the helper.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export HOME="$scratch/test home"
steam="$HOME/.local/share/Steam"
game="$steam/steamapps/common/Sea Power"
keel="$steam/steamapps/workshop/content/1286220/3835527459/copy-to-BepInEx-plugins"
config="$steam/userdata/123/config/localconfig.vdf"
mkdir -p "$game/BepInEx/core" "$keel" "$(dirname "$config")" "$scratch/bin"
printf '#!/bin/sh\nexit 1\n' > "$scratch/bin/pgrep"
chmod +x "$scratch/bin/pgrep"
export PATH="$scratch/bin:$PATH"
touch "$steam/steamapps/libraryfolders.vdf" "$game/Sea Power.exe" "$game/winhttp.dll"
touch "$keel/SeaPowerKeel.Stub.dll"
echo '"UserLocalConfigStore" { }' > "$config"
rig() { timeout 10 bash "$repo/linux/rig.sh" "$@"; }
rig status -NonInteractive </dev/null | grep 'BepInEx.*yes'
if rig install <<< ''; then exit 1; fi
[[ ! -e $config.rig-bak && ! -e $game/BepInEx/plugins ]]
rig install <<< yes
[[ -e $config.rig-bak && -f $game/BepInEx/plugins/SeaPowerKeel.Stub.dll ]]
grep -q LaunchOptions "$config"
rig install-files -NonInteractive </dev/null
if rig restore <<< no; then exit 1; fi
[[ -f $game/winhttp.dll ]]
rig --non-interactive restore </dev/null
[[ ! -e $game/winhttp.dll && ! -e $game/BepInEx ]]
if grep -q LaunchOptions "$config"; then exit 1; fi
if rig -NonInteractive </dev/null; then exit 1; fi
echo 'PASS Linux status, cancellation, installation, launch settings, and unattended restore'
