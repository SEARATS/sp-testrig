# R.A.T.S. Test Rig on Linux

Sea Power is a Windows game; on Linux it runs through Steam's Proton. `linux/rig.sh` adds BepInEx and Keel to it and takes them out again.

To build a complete Ubuntu Desktop VM guest on a Windows Hyper-V host, see the [Linux VM guide](linux-vm.md).

For Linux versions, Proton versions, and setup commands covered by testing, see the [test results for your rig version](../tests/results/).

## Before you start

- Steam (native or Flatpak) with Sea Power installed; Proton picked in Steam if Sea Power does not start by itself.
- Start the game once without mods, so you know it runs.
- Subscribe to [Keel](https://steamcommunity.com/sharedfiles/filedetails/?id=3835527459), start the game, switch Keel on in Mods, close the game.
- `curl`, `sha256sum` and one of `unzip`, `bsdtar` or `python3` (most distros have them).

## Steps

Review the game directory and affected Steam accounts. Installation, removal, and launch option changes ask once before downloads or writes. Press Enter to cancel. Authorized automation can use `./linux/rig.sh install -NonInteractive` or `--non-interactive`. Use `status` first to check the installation. The guest Proton profile explicitly uses unattended `install-files`, which leaves launch options alone.

Run `./linux/rig.sh --help` for the command list and examples. Running it without arguments also prints the guide. Use `status` for the installation report.

1. `chmod +x linux/rig.sh`
2. `./linux/rig.sh status`: finds the game and Keel in every Steam library.
3. Close Steam (Steam > Exit), then `./linux/rig.sh install`:
   - downloads BepInEx 5.4.23.2 from its GitHub release and checks it against the same pinned hash as KeelSetup.exe;
   - copies Keel's starter file into `BepInEx/plugins`;
   - sets Sea Power's launch option `WINEDLLOVERRIDES="winhttp=n,b" %command%` (without it Proton never loads BepInEx).
   - Steam still running: it says so; set the option by hand (Steam > Sea Power > Properties > Launch Options) or close Steam and run `./linux/rig.sh launch-option`.
   - Steam's settings file is saved first as `localconfig.vdf.rig-bak`.
4. Start Steam and the game, restart once (Keel puts its takeover in place at the first start).
5. Ctrl+Shift+K shows Keel's report; `./linux/rig.sh status` counts error lines in the log.

## Undo

- Steam closed, `./linux/rig.sh restore`: Keel's files out, BepInEx moved aside to `BepInEx.rig-off-<date>` (not deleted), the files the zip added next to the game removed, the launch option taken out.

## Keeping tests apart from your own game

For an existing Linux Steam installation, these options keep your test files separate or let you restore them after a run.

| Way | How |
|---|---|
| Restore after testing | `rig.sh restore`; your own mods' settings stay in the moved folder |
| A second Linux user | its own Steam, own game files, own Proton prefix; only the drive is shared |

## Known

- Keel's Mods menu *Restart* starts the game without the launch option on Linux: start it from Steam instead ([Keel issue 4](https://github.com/SEARATS/sp-rats-keel/issues/4)).
- A screensaver or screen lock stalls the game at "Starting the game's web view" until the screen wakes up: switch it off for test runs (Xfce: `xfconf-query -c xfce4-screensaver -p /saver/enabled -n -t bool -s false`).
