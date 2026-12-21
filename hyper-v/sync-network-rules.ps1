# Apply the selected rig's network policy during provisioning or an explicit migration.
[CmdletBinding()]
param(
    [guid]$VMId,
    [guid]$AdapterId,
    [switch]$AllowHostSsh,
    [switch]$Configure, [switch]$NonInteractive
)
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\interaction.ps1"
. "$PSScriptRoot\rig-network.ps1"
if (!$VMId -or !$AdapterId) { throw 'Supply both -VMId and -AdapterId.' }
$vm = Get-VM -Id $VMId
$nic = Get-VMNetworkAdapter -VM $vm | Where-Object Id -eq "Microsoft:$VMId\$AdapterId"
if (!$nic) {
    if ($Configure) { throw "The selected adapter no longer exists on $($vm.Name)." }
    return
}
$scope = Get-RigAdapterScope $nic
$mode = if ($Configure) { 'Configure private-network isolation and replace stale exceptions' } else { 'Refresh existing isolation exceptions' }
$ssh = if ($AllowHostSsh) { 'Allow SSH from the host gateway.' } elseif ($Configure) { 'Remove any rig SSH exception.' } else { 'Leave SSH unchanged.' }
Confirm-RigAction "$mode for $($vm.Name) ($VMId), adapter $AdapterId on $($nic.SwitchName). $ssh" -NonInteractive:$NonInteractive

# Serialize configuration, including with an in-flight legacy v1.0.1 task.
$lock = [Threading.Mutex]::new($false, "Global\SeaPowerTestRig-Network-$VMId")
$acquired = $false
try {
    try { $acquired = $lock.WaitOne(30000) }
    catch [Threading.AbandonedMutexException] { $acquired = $true }
    if (!$acquired) { throw 'Timed out waiting for the rig network configuration.' }

    $vm = Get-VM -Id $VMId
    $nic = Get-VMNetworkAdapter -VM $vm | Where-Object Id -eq "Microsoft:$VMId\$AdapterId"
    if (!$nic) { throw 'The reviewed adapter disappeared. Review the VM.' }
    Assert-RigUnchanged $scope (Get-RigAdapterScope $nic) 'The adapter or rules'
    $gateway = '172.16.0.0/12' # Original DNS and DHCP exception for custom switches.
    $fixed = $null
    if ($nic.SwitchName -eq 'SeaPowerTestRig') {
        $fixed = Get-RigNetwork
        $gateway = $fixed.Gateway
    } elseif ($nic.SwitchName -eq 'Default Switch') {
        $addresses = @(Get-NetIPAddress -InterfaceAlias "vEthernet ($($nic.SwitchName))" -AddressFamily IPv4 |
            Where-Object { $_.AddressState -eq 'Preferred' -and $_.IPAddress -notlike '169.254.*' })
        if ($addresses.Count -ne 1) { throw 'Could not identify one preferred Default Switch gateway. Retry after the switch is ready.' }
        $gateway = $addresses[0].IPAddress
    } elseif (!$Configure) { return }
    elseif (!$nic.SwitchName) { throw 'Connect the rig adapter to its switch before configuring rules.' }
    elseif ($AllowHostSsh) { throw 'Host SSH requires the dedicated rig switch or the legacy Default Switch.' }

    $rules = @(Get-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $nic)
    $add = @()
    $remove = @()
    $private = [ordered]@{
        10 = '10.0.0.0/8'; 11 = '172.16.0.0/12'; 12 = '192.168.0.0/16'
        13 = '169.254.0.0/16'; 14 = '100.64.0.0/10'; 20 = 'fc00::/7'; 21 = 'fe80::/10'
    }
    foreach ($entry in $private.GetEnumerator()) {
        foreach ($direction in 'Inbound','Outbound') {
            $rule = $rules | Where-Object { $_.Weight -eq $entry.Key -and $_.Direction -eq $direction }
            if ($rule -and $rule.Action -eq 'Deny' -and $rule.RemoteIPAddress -eq $entry.Value -and
                $rule.LocalIPAddress -eq 'ANY' -and $rule.Protocol -eq 'ANY' -and $rule.IsolationID -eq 0 -and
                $rule.LocalPort -eq 'ANY' -and $rule.RemotePort -eq 'ANY' -and !$rule.Stateful) { continue }
            # A repair leaves a cleared or customized isolation policy alone.
            if (!$Configure) { return }
            if ($rule) { throw "ACL weight $($entry.Key) ($direction) is in use by another rule." }
            $add += @{ Action='Deny'; Direction=$direction; RemoteIPAddress=$entry.Value; Weight=$entry.Key }
        }
    }

    $exceptions = @(
        @{ Weight=100; Direction='Outbound'; Protocol='UDP'; RemotePort='53'; Stateful=$true }
        @{ Weight=101; Direction='Outbound'; Protocol='TCP'; RemotePort='53'; Stateful=$true }
        @{ Weight=102; Direction='Outbound'; Protocol='UDP'; LocalPort='68'; RemotePort='67' }
        @{ Weight=103; Direction='Inbound';  Protocol='UDP'; LocalPort='68'; RemotePort='67' }
    )
    if ($AllowHostSsh -or $Configure) {
        $exceptions += @{ Weight=110; Direction='Inbound'; Protocol='TCP'; LocalPort='22'; Stateful=$true }
    }
    if ($fixed -and $fixed.DnsServers.Count -gt 1) {
        $exceptions += @{ Weight=104; Direction='Outbound'; Protocol='UDP'; RemotePort='53'; Stateful=$true }
        $exceptions += @{ Weight=105; Direction='Outbound'; Protocol='TCP'; RemotePort='53'; Stateful=$true }
    }
    foreach ($spec in $exceptions) {
        $rule = $rules | Where-Object { $_.Weight -eq $spec.Weight -and $_.Direction -eq $spec.Direction }
        $want = $spec.Weight -ne 110 -or $AllowHostSsh
        $remote = $gateway
        if ($fixed) {
            if ($spec.Weight -in 100,101) { $remote = $fixed.DnsServers[0] }
            if ($spec.Weight -in 104,105) { $remote = $fixed.DnsServers[1] }
            if ($spec.Weight -in 102,103) { $want = $false } # Static guests have no DHCP server.
        }
        if ($rule) {
            $localPort = if ($spec.LocalPort) { $spec.LocalPort } else { 'ANY' }
            $remotePort = if ($spec.RemotePort) { $spec.RemotePort } else { 'ANY' }
            $hostAddress = $rule.RemoteIPAddress -match '^\d+\.\d+\.\d+\.\d+(/32)?$'
            $legacyRange = $Configure -and $spec.Weight -ne 110 -and $rule.RemoteIPAddress -eq '172.16.0.0/12'
            $timeout = if ($spec.Stateful) { 255 } else { 0 }
            if ($rule.Action -ne 'Allow' -or $rule.LocalIPAddress -ne 'ANY' -or $rule.IsolationID -ne 0 -or
                $rule.Protocol -ne $spec.Protocol -or $rule.Stateful -ne [bool]$spec.Stateful -or
                $rule.IdleSessionTimeout -ne $timeout -or
                $rule.LocalPort -ne $localPort -or $rule.RemotePort -ne $remotePort -or !($hostAddress -or $legacyRange)) {
                if (!$want) { continue }
                throw "ACL weight $($spec.Weight) ($($spec.Direction)) is in use by another rule."
            }
            if ($want -and ($rule.RemoteIPAddress -replace '/32$','') -eq $remote) { continue }
            $remove += $rule
        }
        if ($want) {
            $add += $spec + @{ Action='Allow'; RemoteIPAddress=$remote }
        }
    }
    # Hyper-V keys ACLs by direction and weight. Revoke stale access before granting the new gateway.
    # If interrupted between operations, the next pass fills any missing slots.
    foreach ($rule in $remove) { Remove-VMNetworkAdapterExtendedAcl -InputObject $rule }
    foreach ($spec in $add) { Add-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $nic @spec }
} finally {
    if ($acquired) { $lock.ReleaseMutex() }
    $lock.Dispose()
}
