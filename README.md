# Sea Power: R.A.T.S. Test Rig

Build a Windows or Ubuntu test VM on a Windows Hyper-V host, or add the R.A.T.S. mod setup to an existing Linux Steam installation.

| Project | Details |
|---|---|
| Questions | Ask for help or share ideas on the [R.A.T.S. Discord](https://discord.gg/CzuHd4f8Yf). |
| Latest release | [Release notes, downloads, and test results][latest-release] |
| Game and mod | Use a Steam account with access to Sea Power and subscribe to [Keel in the Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3835527459). |
| Bug reports | [R.A.T.S. feedback board](https://hub.sewerlabs.dev/s/keel) |
| Source | [R.A.T.S. Source License](LICENSE) |
| For maintainers | [Release procedure](docs/release-process.md) |

## What you get

- Your choice of two unattended Hyper-V guests. Both use GPU partitioning (GPU-P) to share a physical graphics card with Windows.

  - **Windows:** Windows 11 Pro with Steam and the Visual C++ runtime. After signing in to Steam and downloading Sea Power and Keel, run `KeelSetup.exe` from the Workshop item. For Git, Python and the .NET 8 SDK, run `windows\install-guest.ps1 -Dev` on the host.
  - **Linux:** Ubuntu 26.04.1 Desktop LTS with a 25% GPU-P share. On first boot, the rig sets up the guest graphics driver, installs Steam and GE-Proton, configures Proton for Sea Power, and caches a verified BepInEx archive. After Ubuntu reboots, Steam opens for sign-in.

    Install Sea Power and subscribe to Keel. Once both downloads finish, launch the game from Steam. Its Proton profile installs BepInEx if needed and copies the Keel starter into the game's plugins folder. Enable Keel in the game's **Mods** menu, then quit and relaunch from Steam.

- For an existing Linux Steam installation, `linux/rig.sh` installs BepInEx and the Keel starter, sets the Proton launch option, reports installation status, and can undo the setup.
- Both VMs have internet access and restrict private-network traffic by default. The Ubuntu rig allows SSH from the host gateway. The Windows guest builder offers `-AllowLan` to skip its LAN restrictions.
- Both Hyper-V rigs save the guest disk and its matching tester credential together. A reset attaches a fresh differencing VHDX backed by the saved disk and restores the saved credential.
- A shared [mission checklist and report format](docs/testing.md) for comparing results across rigs.
- Windows guest controls for launching the game, taking screenshots, sending clicks and running a test mission. [Game driver](windows/driver/) · [Step-by-step testing guide for people and AI agents](docs/agent-testing.md)

## Install

On the [latest release page][latest-release], open **Assets** and download **Source code (zip)** for a Windows Hyper-V host or **Source code (tar.gz)** for an existing Linux Steam installation. Both archives contain all three setups.

Extract the whole archive, open a shell in the folder containing `README.md`, and follow the guide for your setup.

| Setup | What you need | Steps |
|---|---|---|
| Windows host, Windows guest | Windows 10/11 Pro, Enterprise or Education with Hyper-V, a GPU and host driver that support GPU-P with the Windows 11 guest, and an English x64 ISO containing Windows 11 Pro. | [Windows VM](docs/windows.md) |
| Windows host, Ubuntu guest | Windows 10/11 Pro with Hyper-V, a partitionable NVIDIA or AMD GPU with matching driver libraries, WSL2 with Ubuntu for media preparation, Windows OpenSSH Client, and the Ubuntu 26.04.1 Desktop amd64 ISO. Client GPU-P is experimental. | [Ubuntu VM](docs/linux-vm.md) |
| Existing Linux installation | Steam (native or Flatpak), Proton, Sea Power installed, and the Keel Workshop item downloaded. | [Linux mod setup](docs/linux.md) |

For either Hyper-V guest, run `.\hyper-v\setup-network.ps1` once in administrator PowerShell before building the VM. Windows keeps the rig's gateway fixed across restarts. Existing rigs can migrate without a rebuild. [Network setup and migration](docs/hyper-v-network.md)

For a **Windows guest**, run this in Windows PowerShell with the path to your ISO.

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\windows\setup.ps1 -Iso 'C:\path\to\Win11.iso'
```

For an **Ubuntu guest**, install the host tools listed in the Ubuntu VM guide, then run this in Windows PowerShell. `-WaitForSteam` reports when the Steam sign-in window is visible on the guest desktop. Open it with `vmconnect.exe localhost RatsLinuxRig`.

```powershell
$iso = Join-Path $env:USERPROFILE 'Downloads\ubuntu-26.04.1-desktop-amd64.iso'
.\linux\hyper-v\build-vm.ps1 -Iso $iso -WaitForSteam
```

For an **existing Linux Steam installation**, follow the Linux guide to prepare the game and Workshop files. Exit the game and Steam so the script can update Sea Power's launch option, then run these commands as your Steam user.

```bash
./linux/rig.sh status
./linux/rig.sh install
```

## Confirming changes and running unattended

High-impact commands show their target and consequences before work starts. Only `y` or `yes` proceeds. Enter cancels. Review the network with `-Preview`, builds with `-DryRun`, and disk operations without `-Yes`. Checks, inspection, and previews never ask for confirmation. If the target changes, review it again before retrying.

For authorized automation, pass **`-NonInteractive` after the script path**. Missing required inputs and prompt-only options fail immediately. The PowerShell host's own flag goes before `-File` and cannot authorize script actions. This example still previews.

```powershell
powershell.exe -NoProfile -NonInteractive -File .\windows\clean-copy.ps1 -Restore -NonInteractive
```

**Compatibility change.** Both clean-copy scripts now ask even with `-Yes`. Update unattended execution to `-Yes -NonInteractive`. Retirement also requires the exact `-VMId` from the preview. The switch preserves validation, ownership checks, warnings, and errors. See [agent guidance](docs/agent-testing.md) and [Linux commands](docs/linux.md).

## Keep in mind

- To play Sea Power on the host and in the VM at the same time, use two Steam accounts with two available copies of the game. A Steam Family can share one copy for play at different times. [Steam Families FAQ](https://help.steampowered.com/en/faqs/view/054C-3167-DD7F-49D4)
- The Windows installer uses a generic setup key to select Windows 11 Pro. You are responsible for licensing and activating the Windows guest under the terms that apply to you. [Microsoft License Terms](https://www.microsoft.com/useterms)
- Keep personal mail, password managers and unrelated credentials off the test VM. Use a Steam account you are comfortable using for mod tests.

## Credits and license

- The Linux rig uses the official BepInEx 5.4.23.2 Windows x64 archive and verifies its SHA-256. The Ubuntu VM caches that archive during first boot. The BepInEx project license at this release is MIT. [Release](https://github.com/BepInEx/BepInEx/releases/tag/v5.4.23.2) · [License at v5.4.23.2](https://github.com/BepInEx/BepInEx/blob/v5.4.23.2/LICENSE)
- This repository uses the [R.A.T.S. Source License](LICENSE).

[latest-release]: https://github.com/SEARATS/sp-testrig/releases/latest
