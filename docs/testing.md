# Testing with the rig

The same checks on every PC, written down the same way, so results from different rigs line up.

For the configurations tested and the outcomes of those runs, see the [test results for your rig version](../tests/results/).

## Offline interaction tests

From the repository root, run these in Windows PowerShell 5.1 and PowerShell 7. They use synthetic VM records, temporary files, and isolated child processes with an open input pipe. No administrator privileges or live rigs are required.

```powershell
.\tests\interaction.ps1
.\tests\unattended.ps1
.\tests\ubuntu-ssh.ps1
```

Run `bash tests/linux-interaction.sh` as a regular user with Bash, Python 3, and GNU coreutils. It uses a temporary Steam library. The Windows and Ubuntu disk suites and the network rules suite create real Hyper-V resources. Schedule those separately on an authorized test host.

## Before a test

Preview the relevant disk operation, verify the VM ID, parent, working disk, and deletion list, then add `-Yes` and confirm. Authorized automation must use `-Yes -NonInteractive` with the reviewed ID. Without `-Yes`, both commands below only preview.

- Game on the current main version (Steam, public branch); the version is in the main menu's bottom corner.
- For the Windows rig, shut down normally and preview `.\windows\clean-copy.ps1 -Restore` on the host if the last test used other authors' mods. The VM restarts on a fresh differencing disk backed by the saved baseline.
- For an Ubuntu Hyper-V rig, shut down Ubuntu and preview `.\linux\hyper-v\clean-copy.ps1 -Restore`. Start the VM after applying the restore. This discards the previous working disk and restores the matching tester password.
- Only the mods the test is about switched on in Mods, plus Keel (and R.A.T.S. Rigging for R.A.T.S. code mods).

## The checks

| # | Check | Pass when |
|---|---|---|
| 1 | Start | main menu comes up; Keel's card shows, no red or amber mark |
| 2 | Keel report (Ctrl+Shift+K) | every mod of the test listed as running |
| 3 | A mission | For a mod "smoke test", Scenarios > Intro Scenarios > 01 loads and runs a few minutes. For a full playthrough, play a scenario mission through to completion. |
| 4 | The mod's own feature | what the mod's page says it does, seen in that mission |
| 5 | Leave and load a second mission | no error box, game stays up |
| 6 | Errors | count `[Error` lines in `BepInEx\LogOutput.log` (Linux: `./linux/rig.sh status`) |

## Reporting

- One post on the [R.A.T.S. feedback board](https://hub.sewerlabs.dev) in the mod's section, or in the R.A.T.S. Discord.
- Say: rig (Windows VM / Linux Proton), game version, mod versions from Keel's report, the table with pass/fail per row.
- Something broke: Keel's *Send report* button sends the logs with your user name taken out, and gives a report number to name.
- No screenshots with other people's names in them (Discord overlay, chats).
