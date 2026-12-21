# Run in Windows PowerShell on a Hyper-V host. Only the new, diskless VM is modified.
$ErrorActionPreference = 'Stop'
$name = 'RigNetworkTest-' + [guid]::NewGuid().ToString('N')
$worker = Join-Path $PSScriptRoot '..\hyper-v\sync-network-rules.ps1'
$setup = Join-Path $PSScriptRoot '..\windows\network-rules.ps1'
. "$PSScriptRoot\..\hyper-v\network-task.ps1"
. "$PSScriptRoot\..\hyper-v\rig-network.ps1"
$fixed = Get-RigNetwork
& {
    function Get-NetIPAddress($InterfaceAlias,$AddressFamily,$PolicyStore) {
        if ($PolicyStore -eq 'ActiveStore') { [pscustomobject]@{ IPAddress=$fixed.Gateway; PrefixLength=24 } }
    }
    try { Get-RigNetwork; throw 'Accepted a gateway that would disappear on reboot.' }
    catch { if ($_ -notmatch 'gateway missing from PersistentStore') { throw } }
}
foreach ($overlap in '172.26.200.0/24','172.26.0.0/16','172.26.200.42/32') {
    if (!(Test-RigPrefixOverlap '172.26.200.0/24' $overlap)) { throw "Missed an overlapping route: $overlap" }
}
if (Test-RigPrefixOverlap '172.30.200.0/24' '172.30.96.0/20') { throw 'Rejected a disjoint range.' }
function Register-ScheduledTask { throw 'Rig networking tried to create a scheduled task.' }
$vm = New-VM -Name $name -Generation 2 -NoVHD -SwitchName 'Default Switch'
try {
    $nic = Get-VMNetworkAdapter -VM $vm
    $target = @{ VMId=$vm.Id; AdapterId=[guid]($nic.Id.Split('\')[-1]) }
    $current = '192.0.2.1'
    function Get-NetIPAddress($InterfaceAlias,$AddressFamily,$PolicyStore) {
        if ($InterfaceAlias -eq 'vEthernet (Default Switch)') { [pscustomobject]@{ AddressState='Preferred'; IPAddress=$current } }
        else { NetTCPIP\Get-NetIPAddress @PSBoundParameters }
    }
    function Get-Rules { Get-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $nic }
    function Assert-Policy([int]$Count) {
        $rules = @(Get-Rules)
        $exceptions = @($rules | Where-Object Action -eq Allow)
        if ($rules.Count -ne (15 + $Count) -or $exceptions.Count -ne $Count -or
            @($exceptions | Where-Object RemoteIPAddress -ne $current).Count -or
            !($rules | Where-Object { $_.Weight -eq 300 -and $_.RemoteIPAddress -eq '203.0.113.2' })) {
            throw "Unexpected ACLs after refresh to $current."
        }
    }
    Add-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $nic -Action Deny -Direction Outbound -Weight 300 -RemoteIPAddress '203.0.113.2'
    & $worker -NonInteractive @target -Configure
    Assert-Policy 4
    $current = '198.51.100.1'
    & $worker -NonInteractive @target
    Assert-Policy 4
    & $worker -NonInteractive @target -Configure -AllowHostSsh
    Assert-Policy 5

    # A healthy refresh must perform zero writes. Multiple preferred gateways must also leave ACLs intact.
    & {
        function Add-VMNetworkAdapterExtendedAcl { throw 'Unexpected add.' }
        function Remove-VMNetworkAdapterExtendedAcl { throw 'Unexpected removal.' }
        & $worker -NonInteractive @target -AllowHostSsh
        function Get-NetIPAddress {
            foreach ($ip in '192.0.2.1','198.51.100.1') { [pscustomobject]@{ AddressState='Preferred'; IPAddress=$ip } }
        }
        try { & $worker -NonInteractive @target -AllowHostSsh; throw 'Accepted an ambiguous gateway.' }
        catch { if ($_ -notmatch 'one preferred Default Switch gateway') { throw } }
    }

    $current = '203.0.113.1'
    & {
        function Add-VMNetworkAdapterExtendedAcl { throw 'Simulated interruption after revocation.' }
        try { & $worker -NonInteractive @target -AllowHostSsh; throw 'Expected interruption.' }
        catch { if ($_ -notmatch 'Simulated interruption') { throw } }
    }
    if (@(Get-Rules | Where-Object Action -eq Allow).Count) { throw 'Stale exceptions survived revocation.' }
    & $worker -NonInteractive @target -AllowHostSsh
    Assert-Policy 5

    # An administrator's different rule at a reserved weight must survive setup and polling.
    Get-Rules | Where-Object Weight -eq 101 | Remove-VMNetworkAdapterExtendedAcl
    Add-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $nic -Direction Outbound -Weight 101 -Action Deny -RemoteIPAddress '192.0.2.99'
    foreach ($configure in $true,$false) {
        try { & $worker -NonInteractive @target -AllowHostSsh -Configure:$configure; throw 'Overwrote a custom rule.' }
        catch { if ($_ -notmatch 'in use by another rule') { throw } }
    }
    if (!(Get-Rules | Where-Object { $_.Weight -eq 101 -and $_.Action -eq 'Deny' })) { throw 'Lost the custom rule.' }

    Get-Rules | Remove-VMNetworkAdapterExtendedAcl
    & $worker -NonInteractive @target -AllowHostSsh
    if (Get-Rules) { throw 'Restored a deliberately cleared policy.' }
    & $worker -NonInteractive @target -Configure
    $current = '192.0.2.100'
    & $worker -NonInteractive -VMId $vm.Id -AdapterId ([guid]::NewGuid())
    Disconnect-VMNetworkAdapter -VMNetworkAdapter $nic
    & $worker -NonInteractive @target
    if (Get-Rules | Where-Object RemoteIPAddress -eq $current) { throw 'Changed rules on an unenrolled adapter or switch.' }
    Connect-VMNetworkAdapter -VMNetworkAdapter $nic -SwitchName 'Default Switch'
    & $setup -NonInteractive -Name $name | Out-Null
    $taskName = "SeaPowerTestRig-Network-$($vm.Id)"
    $address = Reserve-RigGuestAddress $nic $fixed 20
    if ((Reserve-RigGuestAddress $nic $fixed 20) -ne $address) { throw 'Retry changed the guest address.' }
    # Interrupt the one-time migration after guest configuration, then resume on the legacy switch.
    $scratch = Join-Path ([IO.Path]::GetTempPath()) $name
    $build = [IO.Directory]::CreateDirectory((Join-Path $scratch $name)).FullName
    $migrate = Join-Path $PSScriptRoot '..\hyper-v\migrate-network.ps1'
    try {
        & {
            function Import-Clixml { [pscredential]::new('tester',[securestring]::new()) }
            function Start-VM {}
            function Invoke-Command {}
            function Connect-VMNetworkAdapter { throw 'Simulated interruption before reconnecting the adapter.' }
            try { & $migrate Windows -NonInteractive -Name $name -Root $scratch; throw 'Expected interrupted migration.' }
            catch { if ($_ -notmatch 'Simulated interruption before reconnecting') { throw } }
        }
        # The disposable VM has no boot disk or usable guest credential.
        & $migrate Windows -NonInteractive -Name $name -Root $scratch | Out-Null
        $nic = Get-VMNetworkAdapter -VM $vm
        if ($nic.SwitchName -ne 'SeaPowerTestRig' -or $nic.Name -ne "SeaPowerTestRig $address" -or
            (Get-VM -Id $vm.Id).State -ne 'Off' -or (Test-Path -LiteralPath (Join-Path $build 'network-migration.json'))) {
            throw 'Migration retry did not finish the recorded move.'
        }
    } finally {
        [IO.File]::Delete((Join-Path $build 'network-migration.json'))
        [IO.Directory]::Delete($build)
        [IO.Directory]::Delete($scratch)
    }
    foreach ($ssh in $true,$false) {
        & $setup -NonInteractive -Name $name -AllowHostSsh:$ssh | Out-Null
        $rules = @(Get-Rules)
        if (@($rules | Where-Object Action -eq 'Deny').Count -ne 14) { throw 'Lost private-network isolation.' }
        if ($rules | Where-Object Weight -in 102,103) { throw 'Left obsolete DHCP exceptions.' }
        $dns = @($rules | Where-Object { $_.Action -eq 'Allow' -and $_.Direction -eq 'Outbound' })
        if ($dns.Count -ne (2 * $fixed.DnsServers.Count) -or
            ($dns | Where-Object { $_.RemoteIPAddress -notin $fixed.DnsServers -or $_.RemotePort -ne 53 })) { throw 'Incorrect DNS exceptions.' }
        $inbound = @($rules | Where-Object { $_.Direction -eq 'Inbound' -and $_.Action -eq 'Allow' })
        if ($inbound.Count -ne [int]$ssh -or ($inbound | Where-Object { $_.RemoteIPAddress -ne $fixed.Gateway -or $_.LocalPort -ne 22 })) { throw 'Incorrect host SSH policy.' }
        if (Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue) { throw 'Found a recurring rig task.' }
    }
    'PASS fixed guest addressing, DNS, host-only SSH, private isolation, task-free configuration, and legacy repair.'
} finally {
    Unregister-RigNetworkTask $vm.Id
    Remove-VM -VM $vm -Force
}
