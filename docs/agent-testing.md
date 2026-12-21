# Testing Sea Power mods with the rig - for people and for AI agents (Claude, Codex ...)

Run each mod test plan on **both Hyper-V guests**, Windows 11 Pro (`RatsTestRig`) and Ubuntu Desktop with Proton (`RatsLinuxRig`). Use the same mod build, game version, and mission on each so the results can be compared. With one copy of Sea Power, finish the run and exit the game in one guest before starting it in the other. [Shared mission checklist](testing.md)

Each mod's repo supplies its build steps, offline checks, and expected log lines. [Keel's testing guide](https://github.com/SEARATS/sp-rats-keel/blob/main/docs/how-to-test.md)

## Ground rules

- **Keep tests inside the two VMs.** Use the Steam installation in each guest.
- **Work in rounds.** Implement the changes, run the mod's offline checks until green, and write one test plan. Run it in each guest, record findings from both, and then fix them before the next round.
- **Count the game starts first.** A plan is written per game start (A, B, C ...), not per feature: everything one running game
  can show is checked in that game. Prepare with the game closed so the start already shows what a row needs.
- **No retry starts**: a row that fails is written down as seen; the fixes come after the whole plan.
- **Agents**: no game start, click or key press on a person's own PC without their OK in that moment. Inside the VM, the person's
  "test on your own" is the OK for the whole plan. Never type a person's passwords or Steam login; they sign in themselves.
- **No secrets in the VM**: no tokens, no SSH keys, no personal mail or Steam login you would not want there.
- **Other authors' mods are untrusted.** Test them only inside the VMs. After collecting results, restore each guest's own clean copy.

## Unattended runs

1. Establish permission for the specific operation. Preview host networking with `-Preview`, either build with `-DryRun`, and a disk operation without `-Yes`. Use `-CheckOnly` for supported prerequisite checks.
2. Compare the VM name and ID, working disk, parent, credential, switch, power actions, and deletion list with the plan. Check available disk space. Windows can force a stop, remove failed builds by default, and delete older baselines and matching legacy disks on save.
3. For an authorized change, supply all required inputs and add `-NonInteractive` after the script path. The PowerShell host switch before `-File` is separate. Missing inputs, prompt-only options, failed validation, and changed targets require a fresh review. Never pipe approvals. Interactive users get one confirmation with cancellation as the default.
4. **Update old callers.** `-Yes` alone now prompts. For a disk change, repeat the reviewed command with `-Yes -NonInteractive` and pin the previewed `-VMId`. Removal requires that ID. The switch alone still previews. Preserve the same options on a retry.
5. Use non-prompting guest commands. In Windows, include `-NonInteractive` on both the host wrapper and the game command for an authorized start, mission exit without saving, or quit. On Ubuntu, use `guest.ps1 -NonInteractive -Command 'rats-rig status'`. Pass the switch to any nested installer too. A guest command string is your own program. Avoid tools that wait for input or open dialogs.

## 1. Set up both VMs (once)

Run the host commands from the repository root in Windows PowerShell. Substitute the path to each OS installer for the example ISO path.

Before building either guest, preview `.\hyper-v\setup-network.ps1 -Preview`, then run `.\hyper-v\setup-network.ps1 -NonInteractive` once in administrator PowerShell. Both guests share the fixed gateway. [Hyper-V network setup](hyper-v-network.md)

| Step | Windows guest | Ubuntu guest |
|---|---|---|
| Build on the host | `powershell.exe -ExecutionPolicy Bypass -File .\windows\setup.ps1 -Iso 'C:\ISO\Win11.iso' -NonInteractive`. For optional Git, Python, and .NET 8 tools, run `.\windows\install-guest.ps1 -Dev -NonInteractive`. [Windows VM guide](windows.md) | Prepare WSL2 as described in the guide, then run `.\linux\hyper-v\build-vm.ps1 -Iso 'C:\ISO\ubuntu-26.04.1-desktop-amd64.iso' -WaitForSteam -NonInteractive`. [Ubuntu VM guide](linux-vm.md) |
| Set up Keel in the guest | After Steam downloads Sea Power and Keel, run `KeelSetup.exe` from Keel's Workshop folder. Enable Keel in the game's Mods menu and restart. | Launch from Steam to let the rig's Proton profile install BepInEx and the Keel starter. Enable Keel in Mods, quit, and relaunch from Steam. Run `rats-rig status` in an Ubuntu terminal to check the installation. |
| Save a clean copy from the host | Shut down Windows and run `.\windows\clean-copy.ps1 -Save -VMId <reviewed-ID> -Yes -NonInteractive`. The helper restarts the VM. | Shut down Ubuntu and run `.\linux\hyper-v\clean-copy.ps1 -Save -VMId <reviewed-ID> -Yes -NonInteractive`. Use `Start-VM RatsLinuxRig` when ready to test. |

The tester signs in to Steam personally in each guest, installs Sea Power, and subscribes to Keel. Before saving each baseline, open Keel's report with **Ctrl+Shift+K** and confirm that Keel is running.

## 2. Before a game start

- The mod's offline checks are green (its repo says which).
- **Test plan**: a table `# / Check / Pass when / Windows result / Ubuntu result`, plus *Before* (setup), *After* (put back), and the number of game starts per guest. Every
  change of the round gets a row; each row names a mission that can reach it (a submarine row needs a submarine mission).
  Pass-when texts use the mod's own words. Plans and records stay out of the mod's public repo.
- **Deploy the same build to both guests.** With the game closed, use each guest's **SteamApps** desktop shortcut to find `workshop/content/1286220/<item id>` or the game's `StreamingAssets` folder, as specified by the mod. Keep a copy of what you replace.
- Only the mods of the test switched on in Mods, plus Keel (and R.A.T.S. Rigging for R.A.T.S. code mods).

## 3. Run the plan in each guest

Use the same pass criteria on both guests. Check Keel's report, exercise the mod in the planned mission, return to the main menu, and load a second mission. If the plan calls for a full playthrough, complete the mission on each guest and record how far each run reached. [Mission checklist](testing.md)

### Windows guest

Open the desktop from the host with `.\windows\open-vm.ps1`. Use `.\windows\vm-run.ps1 -Command "..."` for a guest shell command and `.\windows\vm-desktop.ps1 -Command "..."` for the signed-in desktop. Copy `windows\driver\` into the Windows VM and run its scripts there. They move the guest's mouse.

| Command | Does |
|---|---|
| `game.ps1 start` | starts Sea Power from Steam, takes a picture of the version question and clicks Ignore, waits for the main menu, closes the News window |
| `game.ps1 ignore` | after a start made another way (Keel's Restart): click the version question |
| `game.ps1 mission` | Scenarios > Intro > 01 Red Sea Breakout, past the briefing, paused |
| `game.ps1 leave-mission` / `quit` | back to the main menu without saving / close the game window |
| `g.ps1 shot NAME [X Y W H]` | screenshot to `%TEMP%\sea-power-shots\s_NAME.png` (1920x1080 coordinates) |
| `g.ps1 click X Y` / `key esc` / `type TEXT` | input; refused unless the game is in front |
| `g.ps1 burst NAME N MS -After 'Keel] ...'` | N frames MS apart once a log line shows (animations) |

- The game folder is found through Steam; set `SEAPOWER_DIR` for a copy elsewhere.
- The menu positions in the driver are for the 0.9.x menus at 16:9; after a game update check them on a shot first.

### Ubuntu guest (Proton)

Open the Ubuntu desktop from the host with `vmconnect.exe localhost RatsLinuxRig`. For sound, use `.\linux\hyper-v\open-vm.cmd`. Drive Steam and the game inside the VMConnect window. Keep the guest desktop awake during the run.

Launch Sea Power from the guest's Steam Library. After changing mods, quit and relaunch from Steam so the rig's Proton profile is applied. From the settled main menu, use **Scenarios > Intro Scenarios > 01 Red Sea Breakout** for the shared smoke test, or select the mission in the mod's plan. Continue past the briefing and unpause to exercise the feature.

For installation status and the last BepInEx error count, run `.\linux\hyper-v\guest.ps1 -Command 'rats-rig status'` from the host. The guest's **SteamApps** shortcut leads to `common/Sea Power/BepInEx/LogOutput.log`. If the loader or starter is missing, inspect `~/.local/share/rats/keel-install.log` inside Ubuntu. The Proton profile supplies the DLL override directly, so an unset Steam launch option alone does not indicate failure.

### During either run

- **Read the current guest's log.** Each game start creates a fresh `BepInEx/LogOutput.log` under that guest's Sea Power folder. Match each line with its prefix (`Keel] ...`) because logged changelogs can contain the same words.

| Log line | Means |
|---|---|
| `Keel] Game message box: <first words>` | a game message box is up now: shoot it, then click it |
| `The game's mod version dialog is shown with Keel's list.` | the version question is up: click Ignore |
| `Start-up load screen done` | the load screen ended; Keel starts mods next |
| `Started N plugin(s) in ... ms` | all code mods started |
| `Mods menu: Restart button and Reload follow-up ready.` | main menu is up and usable |

- Boxes that block a start: the version question (Ignore), a mod's own error box (OK), the News window (X). Look at a shot
  before waiting longer.
- Never click main-menu entries by a fixed position: mods add entries. Find them on a fresh shot. Esc does not leave a menu page:
  click its Back.
- Load missions only from a settled main menu; a load mid-mission or right after start can crash the game.

## 4. Record and put back

- For a rig release, record the host OS, GPU, guest OS, and actual outcome in `tests/results/vX.Y.Z.md`. [Release procedure](release-process.md)
- For every check, fill in both guest columns with GREEN or RED and a short observation. If a guest is unavailable or a check could not run, enter **NOT RUN** for that guest and give the reason. Report game starts per guest.
- Before restoring a guest, collect its `BepInEx/Keel-report.txt` (mod states and game build), `Keel-log.txt` (timestamps), and error count from the current `LogOutput.log`. On Ubuntu, `rats-rig status` also reports this count when the log exists.
- Mark later events such as damage, late contacts, or campaign endings **NOT RUN** in any guest where you did not reach them.
- A step this file or the plan got wrong is fixed in the same round.
- With the game closed, put back the mod list, configs, and replaced files. After testing other authors' mods, restore the saved baseline in each guest you used. Shut down both guests normally. Preview `-Restore` on the applicable clean-copy script, verify paths and IDs, then repeat with `-VMId <reviewed-ID> -Yes -NonInteractive`. Windows starts automatically. Use `Start-VM RatsLinuxRig` when needed.
- Report the two guest columns together in the PR or on the feedback board, with the game and mod versions from each guest's Keel report. Crop out other people's names from screenshots. [R.A.T.S. feedback board](https://hub.sewerlabs.dev)
