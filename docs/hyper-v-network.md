# Hyper-V rig network

The Windows and Ubuntu rigs share an internal Hyper-V switch named `SeaPowerTestRig`. Windows' built-in NAT provides outbound Internet access. Each guest stores a static IPv4 address, gateway, and DNS configuration. Hyper-V retains the adapter and its isolation rules, so starting a VM in Hyper-V Manager works after a host or guest restart. The installer creates no recurring host task.

## Set up a host once

From the extracted repository, preview the network in PowerShell. Then run setup in **administrator PowerShell**. Both VM builders reuse this network.

```powershell
.\hyper-v\setup-network.ps1 -Preview
.\hyper-v\setup-network.ps1
```

Review the switch, subnet, gateway, and DNS servers before accepting. The default response cancels. For authorized automation, repeat the reviewed command without `-Preview` and add `-NonInteractive`. Keeping `-Preview` always leaves the host unchanged. A changed plan requires a new review.

Setup checks the host routes and tries `172.26.200.0/24`, `172.30.200.0/24`, and `172.29.208.0/24` in order. Connect any VPN you normally use before previewing. To choose another unused /24 in `172.16.0.0/12`, pass `-Prefix`. The gateway uses `.1`. Windows guests prefer `.10`, Ubuntu guests prefer `.11`, and additional VMs reserve free addresses from the same pool. The reservation is visible in the Hyper-V adapter name. Keep this switch dedicated to the rigs.

The default DNS servers are `1.1.1.1` and `1.0.0.1`. To use your network's resolvers, pass `-DnsServers` with one or two IPv4 addresses during initial setup. The restricted policy permits DNS to those addresses and allows inbound Ubuntu SSH only from the fixed host gateway. Normal guest Internet access still depends on the host's upstream connection and a reachable resolver.

Windows supports one internal WinNAT prefix per host. Setup stops if another application already owns a WinNAT instance. It leaves that NAT, the Windows-managed Default Switch, and WSL networking in place. [Microsoft's Hyper-V NAT documentation](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/setup-nat-network)

## Move an existing rig

After host setup, close applications in the guest. Run the applicable command from the updated checkout as the Windows user who built the rig. For a custom build, pass `-Name` and `-Root`. Migration uses the existing tester credential, configures the guest, shuts it down cleanly, moves its existing adapter, and returns it to its original power state.

```powershell
.\hyper-v\migrate-network.ps1 Windows
.\hyper-v\migrate-network.ps1 Ubuntu
```

Migration and `windows\network-rules.ps1` also accept `-NonInteractive`. Verify the VM, adapter, power state, and isolation settings first. A migration preserves unrestricted LAN access on an unrestricted adapter. The ACL worker requires both VM and adapter IDs. Nested operations use the outer decision.

The migration removes the selected VM's v1.0.1 network task. If its original enrollment requires administrator rights, run the migration with those rights as the same user. To stop a v1.0.1 task before migration, run `.\windows\network-rules.ps1 -Name <VM name> -DisableAutoRefresh`. If migration stops after configuring the guest, rerun the same command to finish moving the adapter.

Guest network configuration is part of the guest disk. After verifying a migrated VM, save a clean baseline with the new network settings if you use the reset feature. Restoring a pre-migration baseline also restores its old DHCP settings. If you need to use that baseline, shut down the restored guest, connect its existing adapter to the Default Switch in Hyper-V Manager, and run the migration for that guest again.
