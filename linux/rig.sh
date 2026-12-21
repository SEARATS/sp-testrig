#!/usr/bin/env bash
# Manage BepInEx and Keel for Sea Power under Steam Proton.
set -euo pipefail

APPID=1286220
KEEL_ID=3835527459
BEPINEX_VER=5.4.23.2
BEPINEX_ZIP="BepInEx_win_x64_${BEPINEX_VER}.zip"
BEPINEX_URL="https://github.com/BepInEx/BepInEx/releases/download/v${BEPINEX_VER}/${BEPINEX_ZIP}"
# the same pin KeelSetup.exe checks on Windows
BEPINEX_SHA256=f752ce4e838f4c305b9da1404b6745f2cff23b8bfd494f79f0c84d0a01f59b46
LAUNCH_OPTION='WINEDLLOVERRIDES="winhttp=n,b" %command%'

say()  { printf '%-14s %s\n' "$1" "$2"; }
die()  { echo "rig: $*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage
  ./linux/rig.sh <command> [-NonInteractive]    From the repository root
  rats-rig <command> [-NonInteractive]          In the Ubuntu test VM

Changes require one confirmation (default No). For authorized automation,
use -NonInteractive or --non-interactive. Status and help never ask.

Commands
  status         Find Sea Power and the Keel Workshop item across Steam libraries.
                 Report the loader, Keel starter and patcher, BepInEx log error
                 count (when available), and Steam launch option.
  install        Install BepInEx $BEPINEX_VER if needed, copy Keel's starter DLL,
                 and set Sea Power's launch option. An existing loader is kept.
  install-files  Install the same game files and leave Steam settings alone.
                 The test VM runs this at game launch through its Proton profile.
  launch-option  Set Sea Power's launch option on its own. This replaces the
                 existing value with $LAUNCH_OPTION
  restore        Remove Keel's starter and patcher and the loader files. Move
                 the remaining BepInEx folder to BepInEx.rig-off-<timestamp>
                 beside the game and clear Sea Power's launch option.
  help           Show this guide. Also accepts -h, --help, or no arguments.

Run game commands as the Linux user who runs Steam. To prepare Steam, install
Sea Power, subscribe to Keel in the Workshop, and start the game once.
Exit Steam before changing launch options. With Steam open, the script prints
the manual Steam Properties steps. Automatic changes use python3 and save each
Steam account's original settings alongside localconfig.vdf as localconfig.vdf.rig-bak.

The installer downloads BepInEx with curl. To use a local ZIP, set
RIG_BEPINEX_ARCHIVE to its path. Both sources use the same SHA-256 check.
Extraction requires unzip, bsdtar, or python3.

Examples
  ./linux/rig.sh status
  ./linux/rig.sh install
  RIG_BEPINEX_ARCHIVE="/path/to/$BEPINEX_ZIP" ./linux/rig.sh install-files
  rats-rig --help
EOF
}

run_as_steam_user() {
    (( EUID != 0 )) || die "run as your own user, not root: Steam's files belong to you"
    "$@"
}

# Steam lives in one of these, depending on the distro and on Flatpak
steam_roots() {
    for d in "$HOME/.steam/steam" "$HOME/.local/share/Steam" "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam"; do
        [ -f "$d/steamapps/libraryfolders.vdf" ] && readlink -f "$d"
    done | sort -u
}

# every library folder Steam knows, from libraryfolders.vdf ("path" lines)
libraries() {
    local root
    while IFS= read -r root; do
        echo "$root"
        sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$root/steamapps/libraryfolders.vdf"
    done < <(steam_roots) | sort -u
}

find_game() {
    local lib
    while IFS= read -r lib; do
        if [ -f "$lib/steamapps/common/Sea Power/Sea Power.exe" ]; then
            GAME="$lib/steamapps/common/Sea Power"
            return 0
        fi
    done < <(libraries)
    return 1
}

find_keel() {
    local lib
    while IFS= read -r lib; do
        local d="$lib/steamapps/workshop/content/$APPID/$KEEL_ID"
        if [ -f "$d/copy-to-BepInEx-plugins/SeaPowerKeel.Stub.dll" ]; then KEEL="$d"; return 0; fi
    done < <(libraries)
    return 1
}

# the launch option sits in localconfig.vdf of each Steam user; a line with the override is a good sign
launch_option_set() {
    local root
    while IFS= read -r root; do
        grep -qs 'winhttp=n,b' "$root"/userdata/*/config/localconfig.vdf && return 0
    done < <(steam_roots)
    return 1
}

unzip_to() {
    if command -v unzip >/dev/null; then unzip -oq "$1" -d "$2"
    elif command -v bsdtar >/dev/null; then bsdtar -xf "$1" -C "$2"
    elif command -v python3 >/dev/null; then python3 -I -m zipfile -e "$1" "$2"
    else die "need unzip, bsdtar or python3 to unpack BepInEx"; fi
}

cmd_status() {
    if find_game; then say "game" "$GAME"; else say "game" "NOT FOUND (installed through Steam?)"; fi
    if find_keel; then say "Keel item" "$KEEL"; else say "Keel item" "missing: subscribe on the Workshop, start the game once"; fi
    if [ -n "${GAME:-}" ]; then
        [ -f "$GAME/winhttp.dll" ] && [ -d "$GAME/BepInEx/core" ] && say "BepInEx" "yes" || say "BepInEx" "no"
        [ -f "$GAME/BepInEx/plugins/SeaPowerKeel.Stub.dll" ] && say "Keel starter" "yes" || say "Keel starter" "no"
        [ -f "$GAME/BepInEx/patchers/SeaPowerKeel.Patcher.dll" ] && say "Keel takeover" "yes" || say "Keel takeover" "not yet (Keel adds it at the first start)"
        [ -f "$GAME/BepInEx/LogOutput.log" ] && say "last log" "$(grep -c '^\[Error' "$GAME/BepInEx/LogOutput.log" || true) error line(s) in BepInEx/LogOutput.log"
    fi
    if launch_option_set; then say "launch option" "set"; else say "launch option" "NOT SET: Steam > Sea Power > Properties > Launch Options: $LAUNCH_OPTION"; fi
}

cmd_install() {
    if [ -d "$GAME/BepInEx/core" ] && [ -f "$GAME/winhttp.dll" ]; then
        say "BepInEx" "already there, kept"
    else
        # global, so the EXIT trap still sees it after the function returned
        RIG_TMP=$(mktemp -d)
        trap 'rm -rf "$RIG_TMP"' EXIT
        say "BepInEx" "downloading $BEPINEX_ZIP"
        if [ -n "${RIG_BEPINEX_ARCHIVE:-}" ]; then
            cp -- "$RIG_BEPINEX_ARCHIVE" "$RIG_TMP/$BEPINEX_ZIP"
        else
            curl -fsSL "$BEPINEX_URL" -o "$RIG_TMP/$BEPINEX_ZIP"
        fi
        echo "$BEPINEX_SHA256  $RIG_TMP/$BEPINEX_ZIP" | sha256sum -c --quiet - || die "BepInEx download does not match the pinned hash: nothing installed"
        ls -A "$GAME" | sort > "$RIG_TMP/before"
        unzip_to "$RIG_TMP/$BEPINEX_ZIP" "$GAME"
        # note which top-level files the zip added, so restore takes exactly those away again
        ls -A "$GAME" | sort | comm -13 "$RIG_TMP/before" - | grep -vx 'BepInEx' > "$GAME/BepInEx/rig-added-files.txt" || true
        say "BepInEx" "installed"
    fi
    mkdir -p "$GAME/BepInEx/plugins"
    cp -f "$KEEL/copy-to-BepInEx-plugins/SeaPowerKeel.Stub.dll" "$GAME/BepInEx/plugins/"
    say "Keel starter" "copied"
    echo
    echo "Then start the game from Steam, switch Keel on in Mods, restart once. Ctrl+Shift+K shows Keel's report."
}

cmd_restore() {
    rm -f "$GAME/BepInEx/plugins/SeaPowerKeel.Stub.dll" "$GAME/BepInEx/patchers/SeaPowerKeel.Patcher.dll"
    say "Keel" "starter and takeover removed"
    if [ -d "$GAME/BepInEx" ]; then
        # moved, not deleted: other mods' settings and logs may live in there
        local aside="$GAME/BepInEx.rig-off-$(date +%Y%m%d-%H%M%S)" f
        if [ -f "$GAME/BepInEx/rig-added-files.txt" ]; then
            while IFS= read -r f; do [ -n "$f" ] && rm -f "$GAME/$f"; done < "$GAME/BepInEx/rig-added-files.txt"
        else
            # BepInEx came from somewhere else: take only its loader files, never a file the game might own
            # changelog.txt is BepInEx's too: the game ships none
            rm -f "$GAME/winhttp.dll" "$GAME/doorstop_config.ini" "$GAME/.doorstop_version" "$GAME/changelog.txt"
        fi
        mv "$GAME/BepInEx" "$aside"
        say "BepInEx" "moved to $(basename "$aside")"
    fi
}

# Steam rewrites localconfig.vdf when it closes, so the option can only be written while Steam is not running
# by process name only: -f would also match any command line that merely mentions steamwebhelper
steam_running() { pgrep -x steam >/dev/null || pgrep -x steamwebhelper >/dev/null; }

set_launch_option() {
    local mode="$1"
    if steam_running; then
        echo "Steam is running: close it (Steam > Exit), then run this again, or do it by hand:"
        if [ "$mode" = set ]; then
            echo "  Steam > Sea Power > Properties > Launch Options: $LAUNCH_OPTION"
        else
            echo "  Steam > Sea Power > Properties > Launch Options: empty the box"
        fi
        return 1
    fi
    command -v python3 >/dev/null || die "python3 is needed to write Steam's settings"
    check_configs
    python3 -I "$(dirname "$(readlink -f "$0")")/launch_option.py" "$mode" -NonInteractive "${roots[@]}"
}

list_configs() {
    local root file
    for root in "${roots[@]}"; do
        for file in "$root"/userdata/*/config/localconfig.vdf; do
            if [[ -f "$file" ]]; then readlink -f "$file"; fi
        done
    done
}

check_configs() {
    [[ "$(list_configs)" == "$configs" ]] || die "Steam account files changed. Review the targets and retry."
}

plan_change() {
    local action=$1 answer before_game before_keel
    if [[ $action != launch-option ]]; then
        find_game || die "Sea Power not found in any Steam library"
        before_game=$(readlink -f "$GAME")
        if [[ $action == restore ]]; then
            echo "Remove Keel and loader files and move BepInEx aside in $before_game."
        else
            find_keel || die "Keel not found: subscribe on the Workshop and start the game once"
            before_keel=$(readlink -f "$KEEL")
            echo "Install missing BepInEx files and copy the Keel starter from $before_keel into $before_game."
        fi
    fi
    if [[ $action != install-files ]]; then
        mapfile -t roots < <(steam_roots)
        configs=$(list_configs)
        if steam_running; then
            skip_settings=1
            echo "Steam is running. Leave launch options unchanged."
        else
            [[ -n $configs ]] || die "No Steam configs found. Sign in first."
            if [[ $action == restore ]]; then echo "Clear Sea Power's launch option in:"
            else echo "Replace Sea Power's launch option with $LAUNCH_OPTION in:"; fi
            printf '%s\n' "$configs"
        fi
    fi
    if (( ! unattended )); then
        printf 'Proceed? [y/N] ' >&2
        IFS= read -r answer && [[ ${answer,,} == y || ${answer,,} == yes ]] || die "Cancelled. No changes made."
    fi
    if [[ $action != launch-option ]]; then
        find_game && [[ $(readlink -f "$GAME") == "$before_game" ]] || die "Game path changed. Review and retry."
        if [[ $action != restore ]]; then
            find_keel && [[ $(readlink -f "$KEEL") == "$before_keel" ]] || die "Keel path changed. Review and retry."
        fi
    fi
    if [[ $action != install-files ]] && (( ! skip_settings )); then
        check_configs
        if steam_running; then die "Steam started. Close it and retry."; fi
    fi
}

unattended=0
skip_settings=0
action=
for arg in "$@"; do
    case "$arg" in
        -NonInteractive|--non-interactive)
            (( ! unattended )) || die "Duplicate -NonInteractive"
            unattended=1 ;;
        *) [[ -z $action ]] || die "Expected one command"; action=$arg ;;
    esac
done
if (( unattended )); then
    [[ -n $action ]] || die "Supply a command"
    exec </dev/null
fi

case "${action:-help}" in
    help|-h|--help) usage ;;
    status) run_as_steam_user cmd_status ;;
    install|install-files|restore|launch-option)
        run_as_steam_user plan_change "$action"
        mode=set
        case "$action" in
            install|install-files) cmd_install ;;
            restore) cmd_restore; mode=unset ;;
        esac
        if [[ $action != install-files ]]; then
            if (( skip_settings )); then
                echo "Close Steam and rerun to update the launch option." >&2
                [[ $action != launch-option ]]
            else
                set_launch_option "$mode"
            fi
        fi ;;
    *) printf 'rig: unknown command "%s"\n\n' "$action" >&2; usage >&2; exit 2 ;;
esac
