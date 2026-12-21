# Apply the selected rig's adapter rules once, and remove its legacy v1.0.1 refresh task.
# -NonInteractive applies only the requested policy. -DisableAutoRefresh removes the old task alone.
[CmdletBinding()]
param([string]$Name = 'RatsTestRig', [switch]$AllowHostSsh, [switch]$DisableAutoRefresh,
      [switch]$NonInteractive, [guid]$ExpectedVMId, [string]$ExpectedAdapterId)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\hyper-v\network-task.ps1"
. "$PSScriptRoot\..\hyper-v\interaction.ps1"
. "$PSScriptRoot\..\hyper-v\rig-network.ps1"
$vm = Get-RigTarget $Name $ExpectedVMId
$plan = "Remove the legacy network refresh task for $Name ($($vm.Id))."
if (!$DisableAutoRefresh) {
    $adapters = @(Get-VMNetworkAdapter -VM $vm)
    if ($adapters.Count -ne 1) { throw "Expected one network adapter on $Name." }
    $nic = $adapters[0]
    if ($ExpectedAdapterId -and $ExpectedAdapterId -ne $nic.Id) { throw 'The migration adapter changed. Review the VM.' }
    $scope = Get-RigAdapterScope $nic
    $ssh = if ($AllowHostSsh) { 'Allow SSH from the host gateway.' } else { 'Remove any rig SSH exception.' }
    $plan += " Restrict private traffic on $($nic.Name) ($($nic.SwitchName)) and update DNS and DHCP exceptions. $ssh"
}
Confirm-RigAction $plan -NonInteractive:$NonInteractive
$vm = Get-RigTarget $Name $vm.Id
if (!$DisableAutoRefresh) {
    Assert-RigUnchanged $scope (Get-RigAdapterScope (Get-VMNetworkAdapter -VM $vm)) 'The network adapter or rules'
}
Unregister-RigNetworkTask $vm.Id
if ($DisableAutoRefresh) { return }
$target = @{ VMId=$vm.Id; AdapterId=[guid]($nic.Id.Split('\')[-1]); AllowHostSsh=$AllowHostSsh }
& "$PSScriptRoot\..\hyper-v\sync-network-rules.ps1" @target -Configure -NonInteractive
Get-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $nic | Sort-Object Weight |
    Format-Table Direction, Action, RemoteIPAddress, Protocol, RemotePort, LocalPort, Weight -AutoSize
