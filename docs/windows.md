# R.A.T.S. Test Rig on Windows

A Hyper-V Windows 11 Pro VM for a Windows 10 or Windows 11 host. The scripts set up Windows and Steam, and you sign in to Steam yourself.

For tested host and guest combinations, see the [test results for your rig version](../tests/results/).

Microsoft supports running a Windows 11 guest in a Generation 2 VM with Secure Boot and vTPM. The scripts use `Get-VMPartitionableGpu` on hosts with the older Hyper-V module and `Get-VMHostPartitionableGpu` where available. A card listed on the host still needs a working driver inside the guest, especially when the host runs Windows 10 and the guest runs Windows 11. [Windows 11 VM requirements](https://learn.microsoft.com/en-us/windows/whats-new/windows-11-requirements), [Microsoft GPU-P support guidance](https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/troubleshoot-hyper-v-gpu-assignment-partitioning-passthrough-issues)

## Before you start

| Requirement | Details |
|---|---|
| Windows host | Windows 10 or 11 Pro, Enterprise or Education with 64-bit Windows PowerShell 5.1 or higher. |
| System Performance | Minimum host sizing for one rig (planning estimate).<br>**CPU** — 6-core x64 processor in the Core i5-8600K or Ryzen 5 2600X class or faster, with SLAT and hardware virtualization enabled in firmware.<br>**RAM** — 24 GiB installed, budgeting 16 GiB for the Windows guest and 8 GiB for the host and Hyper-V.<br>**GPU** — Hyper-V-partitionable GPU. The guest needs DirectX 11 graphics at GTX 1650 or RX 480 performance with 4 GB of usable VRAM. Budget 16 GB of host VRAM for the default 25% share and verify what the driver exposes.<br>**Disk space** — Budget 175 GiB free on the build drive after downloading the Windows ISO. This allows the default 150 GiB VHDX to grow alongside the VM files. Allow room for another standalone disk image while saving a baseline and for the working differencing disk to grow between resets. [Hyper-V hardware requirements](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/host-hardware-requirements) · [Sea Power requirements](https://store.steampowered.com/app/1286220/Sea_Power__Naval_Combat_in_the_Missile_Age/) |
| Hyper-V | In an administrator PowerShell window, run `Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All`, then restart Windows. |
| Hyper-V permissions | In an administrator PowerShell window, run `Add-LocalGroupMember -SID S-1-5-32-578 -Member $env:USERNAME` to add your account to **Hyper-V Administrators**. Sign out of Windows and back in. You can also run the scripts from an elevated PowerShell window. |
| GPU driver | Install a recent NVIDIA, AMD or Intel display driver that supports GPU partitioning. Setup copies the matching driver files into the guest. |
| VM allocation | The builder defaults to 6 vCPUs, 12 GiB of static RAM and a dynamically growing 150 GiB VHDX. Pass `-Memory 16GB` to `windows\setup.ps1` or `windows\build-vm.ps1` to meet Sea Power's published RAM minimum. Use `-Disk 100GB` for a smaller virtual disk. |
| Installation media | Download an English x64 Windows 11 ISO containing Windows 11 Pro. Choose **Download Windows 11 Disk Image (ISO)** on [Microsoft's download page](https://www.microsoft.com/software-download/windows11). |

## Confirmations and automation

Preview full setup with `windows\setup.ps1 -Iso <path> -DryRun`. The standalone builder accepts `-ValidateOnly`. Neither creates a VM. Review the VM directory, password method, switch, LAN policy, installed software, and failure cleanup. Setup asks once before collecting a requested password and starting provisioning. Declining leaves the build untouched. GPU setup can force a stop and restart. Even `-DriverOnly` restarts the VM.

For authorized automation, add `-NonInteractive` after the script path. Full setup generates a password and skips VMConnect. It rejects `-PromptForPassword`. The standalone builder also accepts a SecureString `-TesterPassword`. Password changes require a SecureString `-NewPassword` or an existing pending change with `-Resume`. Use a secure source in the calling PowerShell session. Never pass plaintext passwords on a command line. Guest command wrappers require `-Command`. VMConnect requires an interactive session.

## Steps

Run these commands from 64-bit Windows PowerShell 5.1 or higher in the rig folder. Host scripts take `-Name` (default `RatsTestRig`). Scripts that read or write rig files also take `-Root` (default `~\RatsTestRig`).

Use `windows\setup.ps1 -Iso <path to ISO> -PromptForPassword` to choose and confirm the initial password for `tester` in a masked prompt. Setup generates a random password by default. Use a password unique to this VM, since the generated `unattend.iso` contains the initial password for Windows Setup.

1. **Prepare**: Set the default rig network by running `.\hyper-v\setup-network.ps1` once in an administrator PowerShell window. [Network setup](hyper-v-network.md)
2. **Build**: `windows\build-vm.ps1 -Iso <path to ISO>`
   - Windows installs by itself, restarts once or twice; 15-45 minutes.
3. **Wait**: `windows\wait-ready.ps1 -Minutes 60` until it says READY.
4. **Graphics**: `windows\gpu-setup.ps1`
   - `windows\gpu-setup.ps1 -CheckOnly` checks whether Hyper-V lists a GPU and can match it to a host driver. It can run before a VM exists.
   - `-Gpu 'NVIDIA'` filters the card by name. If several cards are partitionable, the host's adapter cmdlet must support `-InstancePath` to select one.
   - gives the VM a quarter of the card (`-Share 0.3` for a bit more; stay under 0.35).
   - after **every** graphics driver update on your PC: `windows\gpu-setup.ps1 -DriverOnly`.
5. **Steam**: `windows\install-guest.ps1` (`-Dev` adds git, Python, .NET 8 for building mods inside).
   - The VM desktop gets a **SteamApps** shortcut to Steam's `steamapps` folder.
6. **Open the VM**: `windows\open-vm.ps1`
   - If VMConnect asks for a password in an enhanced session, use the **Enhanced Session Mode** toolbar button to switch to Basic Session and see the signed-in `tester` console.
   - Basic Session Mode does not offer Copy-Paste via Ctrl-C and Ctrl-V; click Clipboard -> Type Clipboard Text for paste functionality.
   - To obtain full Ctrl-C and Ctrl-V functionality, change the test user's password to something known via the `windows\change-guest-password.ps1` script, then switch to Enhanced Session Mode and provide the password.
   - New rigs set Basic Session to 1920 × 1080. To apply that setting to an existing rig, shut it down and run `Set-VMVideo -VMName RatsTestRig -ResolutionType Single -HorizontalResolution 1920 -VerticalResolution 1080` from the host before starting it again.
   - in the VM: start Steam, sign in, install Sea Power, subscribe to [Keel](https://steamcommunity.com/sharedfiles/filedetails/?id=3835527459).
   - run `KeelSetup.exe` from Keel's Workshop folder (Keel's [install steps](https://github.com/SEARATS/sp-rats-keel/blob/main/docs/install.md)).
   - In the game, set the resolution to 1920 × 1080 in Options. In Mod Manager, enable Keel and the mods you want to test, then choose Accept > Restart.
   - new subscriptions must be ticked in the Mod Manager: a line written into `usersettings.ini` by hand is not enough.
7. **Clean copy**: shut the VM down, preview `windows\clean-copy.ps1 -Save`, and review the paths before adding `-Yes`.

## Day to day

New rigs use the fixed `SeaPowerTestRig` switch. Windows stores its address, default route, and DNS servers inside the guest. Start it directly in Hyper-V Manager or with `Start-VM`. To move an existing Default Switch rig, run `.\hyper-v\migrate-network.ps1 Windows` after the one-time host setup. [Migration and clean baselines](hyper-v-network.md#move-an-existing-rig)

To change the guest's `tester` password, run `windows\change-guest-password.ps1` on the host as the user who built the rig, with the VM running. The script prompts for the new password, updates automatic sign-in if enabled for `tester`, and verifies PowerShell Direct with the new password before replacing the saved credential XML. Use `-Name` and `-Root` for a custom rig. A new baseline saves the matching encrypted credential. Restoring it rolls back the guest password and host credential together. A legacy disk-only save restores only the guest disk and requires the password that was valid when it was saved.

If a password change leaves an encrypted `.pending` file, run `windows\change-guest-password.ps1 -Resume` with the same host user, VM name and rig directory. It uses the password you already entered, updates automatic sign-in when enabled, and verifies a fresh guest login before replacing the saved credential.

`windows\setup.ps1` removes the new VM, its build directory and credentials if VM creation, either readiness check, GPU setup or guest software installation fails. Add `-KeepFailedVM` to keep the VM and its files for inspection or manual completion.

`windows\build-vm.ps1` supports the same switch. When run by itself it returns after starting the VM. Failures reported by a later, separately run `wait-ready.ps1` leave that VM available for inspection.

| Want | Do |
|---|---|
| Start / stop the VM | `Start-VM RatsTestRig` / `Stop-VM RatsTestRig` (it holds its RAM while it runs) |
| See its screen | `windows\open-vm.ps1` |
| Change the guest test user password | With the VM running, run `windows\change-guest-password.ps1` on the host to update the password and saved credential XML. |
| Run a command in it from your PC | `windows\vm-run.ps1 -Command "..."` |
| The same on its desktop (Steam, the game) | `windows\vm-desktop.ps1 -Command "..."` |
| Back to the clean state | Preview `windows\clean-copy.ps1 -Restore`, check the parent and working paths, then add `-Yes`. |
| A new clean state (game update) | Update the VM, shut down, and preview `windows\clean-copy.ps1 -Save` before adding `-Yes`. |
| Let it reach your home network | Build with `-AllowLan`. For an existing rig, run `.\windows\network-rules.ps1 -Name RatsTestRig -DisableAutoRefresh`, then remove the adapter ACLs with `Get-VMNetworkAdapterExtendedAcl -VMName RatsTestRig \| Remove-VMNetworkAdapterExtendedAcl`. |
| Rules back | `windows\network-rules.ps1` |
| Remove the entire rig | Shut down Windows. Preview with `windows\clean-copy.ps1 -Remove`, then repeat with `-VMId <GUID from preview> -Yes`. This unregisters the VM and deletes its working disk, saved baselines, generated answer ISO, and host credentials. |

### Disk space and recovery

**Change for scripts.** `-Yes` now asks for confirmation. For unattended execution, use `-Yes -NonInteractive` after checking the preview. Pin `-VMId` to the reviewed VM. Removal requires it. Save and retirement can delete a matching legacy disk. Review every listed path. A restore discards working changes. Close applications and shut down first because the helper can force a running VM to stop.

Run the helper as the Windows user who built the rig. Omit `-Yes` to preview the operation. New builds start on a standalone VHDX. The first save makes a read-only parent under `<Root>\clean\<VM ID>` and attaches a writable differencing disk. A reset verifies the baseline checksums and starts Windows on a fresh child. The child grows with guest writes. Keep its parent at the saved path.

Saving an updated baseline temporarily needs space for another standalone image. Once the new baseline is attached, the helper releases the previous working disk and superseded Windows baseline. Existing `clean\<Name>-clean.vhdx` saves can still serve as parents. Save and restore shut down the VM as needed, start it again and wait for PowerShell Direct.

If a disk switch is interrupted, repeat the same operation with `-Yes`. If retirement is interrupted, repeat `-Remove -VMId <GUID> -Yes` using the same name and root. Retirement also removes an exclusively attached disk that was moved outside the build folder. The source Windows ISO and unrelated build-directory files are retained.

## Steam account in the VM

- **Best: a second account in your [Steam Family](https://store.steampowered.com/families)**: it shares your copy, your main login stays out of the VM, and your PC's Steam stays signed in.
- Your main account in the VM signs your PC's Steam out, and the other way round ("This account logged in on another computer"); downloads in the VM stop each time.
- Either way, one copy plays on one machine at a time: not on your PC while the VM plays Sea Power.

## When it goes wrong

| Seen | Fix |
|---|---|
| `build-vm.ps1`: "Hyper-V is not on" | see Before you start |
| Access denied on any Hyper-V command | your user is not in "Hyper-V Administrators" yet (sign out and in after adding), or use an admin window. If not added to the group, run in admin Powershell: `Add-LocalGroupMember -SID S-1-5-32-578 -Member $env:USERNAME`, then sign out and in.|
| VM sits at "Press any key to boot from CD" | open it (`open-vm.ps1`) and press a key; then wait as normal |
| Windows reports no Internet on the fixed rig network | Check `ipconfig /all` inside Windows. Its IPv4 address should match its Hyper-V adapter name, and its gateway should be the rig subnet's `.1` address. Confirm the host can reach the configured DNS servers. [Network setup and migration](hyper-v-network.md) |
| Game shows a black or blank window | `gpu-setup.ps1 -DriverOnly`; check the card in the VM: `vm-run.ps1 -Command "Get-CimInstance Win32_VideoController \| Select Name, Status"` |
| VMConnect immediately shows “Video remoting was disconnected” in Enhanced Session | Open `vmconnect.exe localhost RatsTestRig /edit`. Close the small **Connect to RatsTestRig** display-settings dialog with its **X** to open the Basic Session console. Use **Clipboard > Type Clipboard Text** to paste text into the guest. |
| "GPU readback failed" message box | Set the game resolution to 1920 × 1080 in Options. |
| Game crashes on mission load ("code 43") | the share is too small: `gpu-setup.ps1 -Share 0.3` |
| PC freezes when the VM starts | the share is too big: `gpu-setup.ps1 -Share 0.25` or lower |
| `gpu-setup.ps1`: "no graphics card Hyper-V can share" | the card or driver has no GPU-P; the VM still runs, without 3D: not usable for the game |
