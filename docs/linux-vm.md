# Ubuntu Desktop test rig on Windows Hyper-V

The builder creates a separate Generation 2 Ubuntu 26.04.1 Desktop VM named `RatsLinuxRig`. Windows keeps its graphics card and Hyper-V gives the guest a partition. VMConnect provides the screen, keyboard and mouse. Steam and a local copy of GE-Proton install before the tester signs in to Steam.

For tested host and guest combinations, see the [test results for your rig version](../tests/results/).

GPU-P on Windows Pro editions is experimental. Microsoft's supported configurations use Windows Server, server hardware, and specific drivers. The guest uses a Linux DirectX kernel module and Linux graphics libraries from the selected Windows GPU driver package. [Microsoft GPU support guidance](https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues)

## Before you start

| Requirement | Details |
|---|---|
| Windows host | Windows 10 or 11 Pro x64 with Hyper-V, PowerShell 5.1 or higher, WSL2 with Ubuntu, VMConnect, and the dedicated rig NAT. |
| System Performance | Minimum recommended host sizing for one rig (planning estimate).<br>**CPU** — 6-core x64 processor in the Core i5-8600K or Ryzen 5 2600X class or better (as specified by Sea Power), with SLAT and hardware virtualization enabled in firmware.<br>**RAM** — 24 GiB installed, budgeting 16 GiB for Ubuntu and 8 GiB for Windows and Hyper-V.<br>**GPU** — Partitionable NVIDIA or AMD GPU. The guest needs DirectX 11 graphics at GTX 1650 or RX 480 performance with 4 GB of usable VRAM. Budget 16 GB of host VRAM for the default 25% share and verify what the driver exposes.<br>**Disk space** — Budget 125 GiB free on the build drive after downloading the source ISO and setting up WSL. This allows the default 100 GiB VHDX to grow alongside the generated installer and VM files. Allow one additional allocated disk image while saving a baseline and room for the working disk to grow as Ubuntu writes to it. [Hyper-V hardware requirements](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/host-hardware-requirements) · [Sea Power requirements](https://store.steampowered.com/app/1286220/Sea_Power__Naval_Combat_in_the_Missile_Age/) |
| Hyper-V permissions | On the Windows host, open PowerShell with **Run as administrator** and run `Add-LocalGroupMember -SID S-1-5-32-578 -Member $env:USERNAME` to add your account to **Hyper-V Administrators**. If you opened PowerShell as a different administrator, replace `$env:USERNAME` with the rig user's account in `'COMPUTER\username'` or `'DOMAIN\username'` format. Sign out of Windows and sign back in for the membership to take effect. |
| GPU | A partitionable NVIDIA or AMD card. The current Windows driver must include its Linux D3D12 user-mode library. A second GPU is optional. Older Hyper-V modules can use a single partitionable adapter. |
| VM allocation | The builder defaults to 6 vCPUs, 16 GiB of static RAM and a dynamically growing 100 GiB VHDX. The generated installer occupies about 7 GiB on the host. |
| Installation media | Download Ubuntu **26.04.1 Desktop amd64**. The builder compares its SHA-256 with Canonical's release digest. [Ubuntu release media](https://releases.ubuntu.com/26.04.1/) |
| Host tools | An Ubuntu WSL2 distro, Windows OpenSSH Client and internet access. The build uses WSL for ISO authoring and Microsoft's matching D3D12 libraries. The installed guest boots independently of WSL, as a full Hyper-V guest VM. |
| Game | A Steam account with access to Sea Power and the desired Workshop items. |

On a fresh Windows Pro host, an administrator can enable Hyper-V with `Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All` and install the host tools distro with `wsl.exe --install -d Ubuntu`. Restart if prompted and launch Ubuntu once to finish creating its user. Check `wsl.exe -l -v` for version 2. [Install Hyper-V](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/get-started/install-hyper-v?pivots=windows) · [Install WSL](https://learn.microsoft.com/en-us/windows/wsl/install)

## Build

Interactive builds show the target and consequences and ask for confirmation before hashing the ISO or starting WSL. Press Enter to cancel. For authorized automation, add `-NonInteractive` after the script path. Missing inputs fail immediately. `-DryRun`, `-CheckOnly`, `-ShowInfo`, and help still work without confirmation. Dry runs still verify the ISO. A failed build can leave a VM, credentials, keys, or generated media. Check the paths before retrying.

Run `.\hyper-v\setup-network.ps1` once on the host in administrator PowerShell before building either rig. [Network setup](hyper-v-network.md)

From the repository root in Windows PowerShell, run `.\linux\hyper-v\build-vm.ps1 -Help` for all modes, options, defaults and examples. Running the script with no arguments displays the same guide.

1. In Windows PowerShell, install the media tools once in the host's Ubuntu WSL distro.

   ~~~powershell
   wsl.exe -d Ubuntu -u root --exec apt-get update
   wsl.exe -d Ubuntu -u root --exec apt-get install -y xorriso openssl openssh-client
   ~~~

2. From the repository root in Windows PowerShell, build the rig and wait for Steam.

   ~~~powershell
   $iso = Join-Path $env:USERPROFILE 'Downloads\ubuntu-26.04.1-desktop-amd64.iso'
   .\linux\hyper-v\build-vm.ps1 -Iso $iso -WaitForSteam
   ~~~

   The build verifies the ISO's SHA-256, checks the host and prints the VM settings and paths. For an optional preview, run `.\linux\hyper-v\build-vm.ps1 -Iso $iso -DryRun`. To diagnose GPU, driver or WSL media-tool problems independently, use `-CheckOnly`. Each invocation verifies the ISO.

   Use `-Gpu 'NVIDIA'` or `-Gpu 'Radeon'` on hosts whose Hyper-V module supports adapter selection. `-Name`, `-Root`, `-WslDistro`, `-Cores`, `-MemoryGiB` and `-DiskGiB` override the defaults. The **build directory** is the VM's folder under `-Root`. It defaults to `"$env:USERPROFILE\RatsLinuxRig\RatsLinuxRig"`.

3. When PowerShell reports **Steam sign-in window is visible**, open the Basic Session console with `vmconnect.exe localhost RatsLinuxRig`. You can also watch the installation there. Ubuntu installs automatically, provisions Steam, Proton, Keel prerequisites and the GPU driver, then reboots into the tester desktop. PowerShell reports elapsed time at each observed stage. The default wait is 120 minutes after VM startup. Use `-TimeoutMinutes` to adjust it or omit `-WaitForSteam` to return after starting the VM.

   If you close PowerShell or the wait times out, resume with `.\linux\hyper-v\wait-steam.ps1`. Pass the original `-Name` and `-Root` for a custom build. The monitor looks for the visible English sign-in window while Steam is signed out. Once Ubuntu accepts SSH, you can also read the setup log from Windows.

   ~~~powershell
   .\linux\hyper-v\guest.ps1 -Command 'journalctl -u rats-firstboot -n 30 --no-pager'
   ~~~

4. The desktop signs in as **tester**. In a terminal on that desktop run `/opt/rats/verify.sh`. A pass requires the selected physical GPU in the Vulkan output and a visible rotating cube. Repeat after shutting down Ubuntu and starting the VM again.

5. Sign in to Steam, install Sea Power, and subscribe to Keel and any other Workshop items you want to test. Wait for the game and Workshop downloads to finish. [Keel Workshop item](https://steamcommunity.com/sharedfiles/filedetails/?id=3835527459)

6. To set up Keel before the first launch, keep Sea Power closed and open an **Ubuntu terminal** as **tester**. Every new VM includes `linux/rig.sh` at `/opt/rats/rig.sh`, available from any directory as `rats-rig`. The first command uses the BepInEx archive bundled with the VM.

   ~~~bash
   RIG_BEPINEX_ARCHIVE="$HOME/.local/share/rats/bepinex.zip" rats-rig install-files
   rats-rig status
   ~~~

   Steam can stay open. Look for `BepInEx yes` and `Keel starter yes` in the status output. Keel adds its patcher on first launch. Manual setup is optional because the VM's GE-Proton profile also runs `install-files` when Sea Power starts.

7. Launch Sea Power from Steam, enable Keel in the game's **Mods** menu, quit, and launch it again from Steam. Press **Ctrl+Shift+K** to check that Keel lists your mods as running. [Mission test checklist](testing.md)

## Day to day

For automation, `guest.ps1 -NonInteractive` needs `-Command` or `-ConnectionInfo`. Commands use SSH batch mode without terminal input. Supply `-PasswordInput` only for an explicit command that reads secure input. The audio console is interactive. To change a password unattended, supply a SecureString `-NewPassword` or resume a pending change with `-Resume`.

**Change for disk scripts.** With `-Yes`, the helper now asks once. For authorized automation, first preview without `-Yes`, verify the disk paths and VM ID, then repeat with `-VMId <reviewed-ID> -Yes -NonInteractive`. Removal requires the exact ID. A changed selection stops the operation. Review it again before retrying.

To find the paths for an existing rig, run this from the repository root in Windows PowerShell. It also works when the VM is off. For a custom VM name, add `-Name YourRig`.

~~~powershell
.\linux\hyper-v\build-vm.ps1 -ShowInfo
~~~

Use **Build directory** for the credentials, SSH keys and generated installer, and **Attached hard disk** for the VHDX currently in use. The report gets the VM configuration and attachment paths from Hyper-V. If you moved the Hyper-V configuration separately from the build files, pass their original parent folder with `-Root`. New builds save the original ISO path, WSL distro and GPU driver details in `build-info.json`. Older rigs can still report their current configuration and file locations.

| Task | Command or procedure |
|---|---|
| Open the desktop with sound | With Ubuntu running and the desktop signed in, double-click **linux\hyper-v\open-vm.cmd** on Windows. It opens or reuses VMConnect and plays the guest's stereo output through the Windows audio device. Leave the launcher window open. Closing VMConnect or pressing **Ctrl+C** in the launcher stops the audio. |
| Open the desktop only | `vmconnect.exe localhost RatsLinuxRig` |
| Browse game and Workshop files | Double-click **SteamApps** on the Ubuntu desktop to open `/home/tester/.steam/debian-installation/steamapps`. After download, Sea Power is under `common/Sea Power` and its Workshop items are under `workshop/content/1286220`. |
| Enter a password in VMConnect | Type the login password with the keyboard in Basic Session. Follow the "Change the Ubuntu password" task if the password is unknown or too complicated to type in. After sign-in, use **Clipboard > Type Clipboard Text** for ordinary text. For shell commands, use the host's `guest.ps1` helper. [VMConnect clipboard support](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/use-local-resources-virtual-machine-connection) |
| Start or shut down | `Start-VM RatsLinuxRig` on the host. Use Ubuntu's power menu to shut down cleanly. |
| Open a guest shell | `.\linux\hyper-v\guest.ps1` from the host. SSH uses the per-build key and known-hosts file. The guest includes the `vim` editor. |
| List rig commands | Run `rats-rig --help` in an Ubuntu terminal for commands and examples. |
| Inspect mods | Run `rats-rig status` in the Ubuntu guest. The last launch is logged in `/home/tester/.local/share/rats/keel-install.log`. The Proton profile supplies the DLL override directly, so the Steam launch-option check can show unset. |
| Recover the Ubuntu password | Open Windows PowerShell in the **Build directory** printed by `-ShowInfo`. As the Windows user who built the rig, use `(Import-Clixml .\tester.xml).GetNetworkCredential().Password` privately. |
| Change the Ubuntu password | From the repository root on the Windows host, run `.\linux\hyper-v\change-guest-password.ps1`. Use the new password at the Ubuntu lock screen. |
| Save a clean copy | After setting up the game and mods, shut down Ubuntu. Preview with `.\linux\hyper-v\clean-copy.ps1 -Save`, then repeat with `-Yes`. It saves a standalone baseline and the matching encrypted tester credential, then attaches a fresh writable child. |
| Restore a clean copy | Shut down Ubuntu and preview with `.\linux\hyper-v\clean-copy.ps1 -Restore`. Add `-Yes` to attach a fresh child of the latest complete baseline and restore its password. Changes since that save are lost. Start the VM when you are ready. |
| Retire the rig | Shut down Ubuntu and run `.\linux\hyper-v\clean-copy.ps1 -Remove`. Review the registration and file list. Repeat with `-VMId <GUID from preview> -Yes` to unregister the VM and delete its working disk, credentials, keys, generated installer, dedicated build directory and all baseline generations. The helper preserves the source Ubuntu ISO and unrelated build-directory files. |

The sound launcher carries Ubuntu's **Dummy Output** over the existing SSH connection and plays it through WSLg on Windows. For a custom rig, run `.\linux\hyper-v\open-vm.ps1 -Name YourRig -Root 'D:\VM Builds'` in Windows PowerShell. Use `-WslDistro` to select a host WSL distro that has `pacat`, or `-VolumePercent 50` to start playback at half the default volume setting.

The dedicated rig switch supplies a fixed gateway. The builder applies the rig's private-network restrictions and permits management SSH from the host gateway. The build disables Secure Boot **in this VM** to load the out-of-tree Linux module. Keep the DVD and disk local. The DVD contains host-specific driver files, a public SSH key, and a password hash. The private key and Windows-encrypted credential stay in the host build directory.

Ubuntu stores its static IPv4 address, route, and DNS servers inside the guest. The SSH helper reads its reserved address from the Hyper-V adapter. To move an existing Default Switch rig, run `.\hyper-v\migrate-network.ps1 Ubuntu` after the one-time host setup. [Migration and clean baselines](hyper-v-network.md#move-an-existing-rig)

Run the password script with the VM running, as the Windows user who built the rig. Enter the new password twice at the masked prompts. The script verifies the new password through Ubuntu before replacing `tester.xml`. For a custom rig, supply `-Name` and `-Root`.

If you previously changed the password inside Ubuntu with `passwd`, add `-CurrentPassword (Read-Host 'Current Ubuntu password' -AsSecureString)` so the script can authenticate with that password.

If the change is interrupted and `tester.xml.pending` exists, run `.\linux\hyper-v\change-guest-password.ps1 -Resume` with the same rig settings. It uses the encrypted password you already entered.

Each baseline and its encrypted tester credential belong to the **same registered VM**. Run the helper as the Windows user who built it. For a custom rig, pass `-Name`. If you moved the configuration separately, pass the original `-Root`. Older builds without a recorded VM ID require the original configuration and build files together. Each save writes a standalone VHDX under `<build root>\clean\<VM ID>`. Subsequent saves flatten the working disk into a new baseline. A reset verifies the saved disk and credential checksums and attaches a small writable child. Older complete disk-and-password saves can also serve as parents. Keep the parent at its saved path while a child uses it. The helper supports one private boot disk with Hyper-V checkpoints disabled. If a disk switch is interrupted, shut down and repeat the same command with `-Yes`. If retirement is interrupted, repeat `-Remove -VMId <GUID> -Yes` with the original `-Root`. Removal includes an exclusively attached disk even when it was moved outside the build folder. The preview lists paths before deletion and the helper checks other registered VMs for references.

## Troubleshooting

| Symptom | What to check |
|---|---|
| A Hyper-V command returns **Access denied** | Run `whoami /groups` in the PowerShell window you use for the rig and look for `S-1-5-32-578`. If you just joined **Hyper-V Administrators**, sign out of Windows and back in, then retry. To add your account, run `Add-LocalGroupMember -SID S-1-5-32-578 -Member $env:USERNAME` in an administrator PowerShell window as described above. You can also run the rig scripts from an elevated PowerShell window. |
| No GPU matches | Check `Get-VMHostPartitionableGpu` or `Get-VMPartitionableGpu` and the installed Windows display driver. |
| Driver has no Linux library | Check the active Windows driver package for `libnvwgf2umx.so` (NVIDIA) or `amdxc64.so` (AMD). Update the host driver and regenerate the media. |
| First boot fails | In the Ubuntu guest, read the log with `journalctl -u rats-firstboot --no-pager`. After correcting the error, run `sudo systemctl restart rats-firstboot` there. The VM and build files are kept for inspection. |
| The Steam wait times out | Open VMConnect to see what Ubuntu is displaying. Check the first-boot journal above. If Ubuntu has reached the desktop, check `~/.steam/debian-installation/logs/bootstrap_log.txt` as tester for Steam update progress. Resume with `.\linux\hyper-v\wait-steam.ps1` from Windows PowerShell. |
| An older build stays on **Reconfiguring Steam runtime environment** | Check `~/.steam/debian-installation/ubuntu12_32/steam-runtime/pinned_libs_32/done` and the corresponding `pinned_libs_64/done`. If both exist and the progress dialog stays open, shut down and start Ubuntu again. New builds consume that dialog's progress messages during Steam autostart, so the completed runtime setup can exit. Other Steam dialogs still use Ubuntu's Zenity. |
| Hardware disappears after an update | Run `uname -r`, `dkms status` and `ls -l /dev/dxg` in the Ubuntu guest. Check the graphics driver version on the Windows host. Rebuild after a host driver update to synchronize the guest libraries. |
| VMConnect works but Vulkan shows only llvmpipe | Run `/opt/rats/verify.sh` on the Ubuntu guest VM desktop to test the Dozen Vulkan driver explicitly. Check the first-boot logs for its build result. |
| The desktop opens but there is no sound | Use **open-vm.cmd** and keep its window open. In Ubuntu, run `wpctl status` while the game is playing and check that Sea Power appears under **Dummy Output**. On Windows, check the selected output device and volume. Run `wsl.exe -d Ubuntu --exec pactl info` to check the host's WSLg audio connection. The WSL distro's `pulseaudio-utils` package supplies both `pactl` and `pacat`. |
| Steam opens but Sea Power fails | Under **Sea Power > Properties > Compatibility**, check that `GE-Proton11-16-x86_64` is selected. Check the Keel install log and start the game from Steam after changing mods. |
| No SSH address yet | Let the installer finish. Use VMConnect to inspect the guest network and first-boot service. |
| Ubuntu loses Internet or host SSH | From VMConnect, check the guest address with `ip -4 address` and the gateway with `ip -4 route show default`. The guest address should match its Hyper-V adapter name, and the gateway should be the rig subnet's `.1` address. [Network setup and migration](hyper-v-network.md) |

GE-Proton and Valve's Steam Linux Runtime 4 come from checksum-pinned releases. The rig keeps a local runtime with Proton so the game container can load the host-matched graphics libraries. The Sea Power profile uses WineD3D over Mesa D3D12. The separate Vulkan check exercises on-screen GPU-P presentation. [GE-Proton release](https://github.com/GloriousEggroll/proton-ge-custom/releases/tag/GE-Proton11-16) · [Valve runtime](https://repo.steampowered.com/steamrt4/images/4.0.20261021.265997/) · [Linux GPU-P module](https://github.com/staralt/dxgkrnl-dkms) · [Mesa release notes](https://docs.mesa3d.org/relnotes/26.1.0.html)
