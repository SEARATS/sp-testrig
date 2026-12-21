# One-time provisioning helpers. Hyper-V and WinNAT retain the network after the host restarts.
function Get-RigNetworkPlan([string]$Prefix, [string[]]$DnsServers) {
    if ($Prefix -notmatch '^172\.(1[6-9]|2[0-9]|3[01])\.(0|[1-9][0-9]{0,2})\.0/24$' -or [int]$Matches[2] -gt 255) {
        throw 'Specify a /24 within 172.16.0.0/12, for example 172.26.200.0/24.'
    }
    $base = $Prefix.Substring(0, $Prefix.LastIndexOf('.'))
    if ($DnsServers.Count -notin 1,2) { throw 'Specify one or two reachable IPv4 DNS servers.' }
    foreach ($dns in $DnsServers) {
        $ip = [IPAddress]::Parse($dns)
        if ($ip.AddressFamily -ne 'InterNetwork' -or $ip.ToString() -cne $dns -or
            $ip.GetAddressBytes()[0] -in 0,127 -or $ip.GetAddressBytes()[0] -ge 224 -or $dns.StartsWith("$base.")) {
            throw "Expected an IPv4 DNS server outside the rig subnet: $dns"
        }
    }
    [pscustomobject]@{ Owner='SeaPowerTestRig'; Prefix=$Prefix; Base=$base; Gateway="$base.1"; DnsServers=@($DnsServers | Select-Object -Unique) }
}

function Read-RigSwitchPlan($Switch) {
    if ($Switch.SwitchType -ne 'Internal') { throw 'SeaPowerTestRig is already used by a different type of switch.' }
    $plan = $Switch.Notes | ConvertFrom-Json -ErrorAction Stop
    if ($plan.Owner -ne 'SeaPowerTestRig') { throw 'The existing switch has no rig network configuration.' }
    Get-RigNetworkPlan $plan.Prefix $plan.DnsServers
}

function Get-RigNetwork {
    $switch = Get-VMSwitch | Where-Object Name -eq 'SeaPowerTestRig'
    if (!$switch) { throw 'First run .\hyper-v\setup-network.ps1 once in administrator PowerShell.' }
    $plan = Read-RigSwitchPlan $switch
    foreach ($store in 'ActiveStore','PersistentStore') {
        $address = Get-NetIPAddress -InterfaceAlias 'vEthernet (SeaPowerTestRig)' -AddressFamily IPv4 -PolicyStore $store |
            Where-Object { $_.IPAddress -eq $plan.Gateway -and $_.PrefixLength -eq 24 }
        if (!$address) { throw "Rig gateway missing from $store. Run .\hyper-v\setup-network.ps1 in administrator PowerShell." }
    }
    $nat = Get-NetNat | Where-Object { $_.Name -eq 'SeaPowerTestRig' -and $_.InternalIPInterfaceAddressPrefix -eq $plan.Prefix -and $_.Active }
    if (!$nat) { throw 'Missing or inactive rig NAT. Check .\hyper-v\setup-network.ps1 in administrator PowerShell.' }
    $plan | Add-Member -NotePropertyName SwitchId -NotePropertyValue $switch.Id
    $plan
}

function Test-RigPrefixOverlap([string]$First, [string]$Second) {
    $a, $aBits = $First.Split('/')
    $b, $bBits = $Second.Split('/')
    $aBytes = [IPAddress]::Parse($a).GetAddressBytes()
    $bBytes = [IPAddress]::Parse($b).GetAddressBytes()
    $bits = [Math]::Min([int]$aBits, [int]$bBits)
    for ($i = 0; $i -lt $bits; $i++) {
        $byte = $i -shr 3
        $mask = 128 -shr ($i % 8)
        if (($aBytes[$byte] -band $mask) -ne ($bBytes[$byte] -band $mask)) { return $false }
    }
    return $true
}

# Keep each address with its registered VM adapter, including while the guest is off.
function Reserve-RigGuestAddress($Adapter, $Network, [int]$Preferred, [switch]$Preview, [string]$ExpectedAddress) {
    $lock = [Threading.Mutex]::new($false, 'Global\SeaPowerTestRig-IPv4-allocation')
    $acquired = $false
    try {
        if (!$Preview) {
            try { $acquired = $lock.WaitOne(30000) } catch [Threading.AbandonedMutexException] { $acquired = $true }
            if (!$acquired) { throw 'Timed out waiting to reserve a rig guest address.' }
        }
        $adapters = @(Get-VMNetworkAdapter -All | Where-Object { !$_.IsManagementOs })
        $peers = @($adapters | Where-Object Id -ne $Adapter.Id)
        $Adapter = $adapters | Where-Object Id -eq $Adapter.Id
        if (!$Adapter) { throw 'The rig adapter disappeared before its address could be reserved.' }
        $used = @($peers | ForEach-Object { $_.Name; $_.IPAddresses })
        if ($Adapter.Name -match ('^SeaPowerTestRig (' + [regex]::Escape($Network.Base) + '\.(\d{1,3}))$')) {
            $address = $Matches[1]
            if ([int]$Matches[2] -notin (10..254) -or $Adapter.Name -in $used -or $address -in $used) { throw "Conflicting rig reservation: $($Adapter.Name)" }
            if ($ExpectedAddress -and $ExpectedAddress -ne $address) { throw 'The reserved address changed. Review the adapter.' }
            return $address
        }
        foreach ($n in @($Preferred) + (10..254)) {
            $ip = "$($Network.Base).$n"
            $label = "SeaPowerTestRig $ip"
            if ($label -in $used -or $ip -in $used) { continue }
            if ($Preview) { return $ip }
            if ($ExpectedAddress -and $ExpectedAddress -ne $ip) { throw 'The available address changed. Review the network.' }
            Rename-VMNetworkAdapter -VMNetworkAdapter $Adapter -NewName $label -ErrorAction Stop
            return $ip
        }
        throw "No free rig address in $($Network.Prefix)."
    } finally {
        if ($acquired) { $lock.ReleaseMutex() }
        $lock.Dispose()
    }
}

function Get-RigAdapterScope($Adapter) {
    $rules = @(Get-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $Adapter |
        Sort-Object Direction, Weight | Select-Object Direction,Weight,Action,LocalIPAddress,RemoteIPAddress,Protocol,LocalPort,RemotePort,Stateful,IsolationID,IdleSessionTimeout)
    [ordered]@{Id=$Adapter.Id; Name=$Adapter.Name; Switch=$Adapter.SwitchName; SwitchId=$Adapter.SwitchId; Rules=$rules}
}
