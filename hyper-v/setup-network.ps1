# Run once per host. -Preview checks the plan without changing Windows networking.
# Check the selected gateway and DNS before using -NonInteractive to apply the plan.
[CmdletBinding()]
param([string]$Prefix, [string[]]$DnsServers, [switch]$Preview, [switch]$NonInteractive)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\rig-network.ps1"
$name = 'SeaPowerTestRig'
$alias = "vEthernet ($name)"
. "$PSScriptRoot\interaction.ps1"
function Get-HostNetworkScope {
    $switch = Get-VMSwitch | Where-Object Name -eq $name
    $nats = @(Get-NetNat)
    if ($nats | Where-Object Name -ne $name) { throw 'WinNAT supports one internal NAT prefix per host. An existing NAT belongs to another application. Review it before provisioning a rig network.' }
    if (!$switch -and $nats) { throw 'The rig NAT name is already in use without its matching switch.' }
    $routes = @(Get-NetRoute -AddressFamily IPv4 | Where-Object { $_.DestinationPrefix -ne '0.0.0.0/0' -and (!$switch -or $_.InterfaceAlias -ne $alias) })
    $plan = $null
    if ($switch) {
        $plan = Read-RigSwitchPlan $switch
        if (($Prefix -and $Prefix -ne $plan.Prefix) -or ($DnsServers -and ($DnsServers -join ',') -ne ($plan.DnsServers -join ','))) {
            throw 'Existing rigs depend on the recorded subnet and DNS servers. The setup command preserves them.'
        }
    } else {
        if (!$DnsServers) { $DnsServers = '1.1.1.1','1.0.0.1' }
        $candidates = if ($Prefix) { $Prefix } else { '172.26.200.0/24','172.30.200.0/24','172.29.208.0/24' }
        foreach ($candidate in $candidates) {
            $candidatePlan = Get-RigNetworkPlan $candidate $DnsServers
            if (!($routes | Where-Object { Test-RigPrefixOverlap $candidate $_.DestinationPrefix })) { $plan = $candidatePlan; break }
        }
        if (!$plan) { throw 'The candidate subnet overlaps a host route. Choose an unused private /24 with -Prefix.' }
    }
    if ($routes | Where-Object { Test-RigPrefixOverlap $plan.Prefix $_.DestinationPrefix }) { throw "An existing route overlaps $($plan.Prefix)." }
    if ($nats -and $nats[0].InternalIPInterfaceAddressPrefix -ne $plan.Prefix) { throw 'The existing WinNAT prefix differs from the rig switch configuration.' }
    [ordered]@{Plan=$plan; SwitchId=[string]$switch.Id; Nat=[string]$nats[0].Name}
}
$scope = Get-HostNetworkScope
$plan = $scope.Plan
$plan | Select-Object Prefix,Gateway,DnsServers
if ($Preview) { return }
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Open administrator PowerShell for this one-time host setup.' }
Confirm-RigAction "Configure the internal $name switch, persistent and active gateway $($plan.Gateway) on $($plan.Prefix), and host WinNAT. Guest DNS: $($plan.DnsServers -join ', ')." -NonInteractive:$NonInteractive
Assert-RigUnchanged $scope (Get-HostNetworkScope) 'The switch, subnet, DNS, or NAT'
if (!$scope.SwitchId) {
    $note = $plan | Select-Object Owner,Prefix,DnsServers | ConvertTo-Json -Compress
    $null = New-VMSwitch -Name $name -SwitchType Internal -Notes $note
}
# The adapter can take a moment to appear immediately after switch creation.
$nic = $null
for ($i = 0; $i -lt 20 -and !$nic; $i++) {
    $nic = Get-NetAdapter -Name $alias -ErrorAction SilentlyContinue
    if (!$nic) { Start-Sleep -Milliseconds 250 }
}
if (!$nic) { throw "Windows has not exposed $alias. Rerun setup once the adapter is ready." }
$missing = @(foreach ($store in 'PersistentStore','ActiveStore') {
    $addresses = @(Get-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -PolicyStore $store -ErrorAction SilentlyContinue | Where-Object IPAddress -notlike '169.254.*')
    if ($addresses | Where-Object { $_.IPAddress -ne $plan.Gateway -or $_.PrefixLength -ne 24 }) { throw "The rig adapter has a different IPv4 configuration in $store." }
    if (!$addresses) { $store }
})
$gateway = @{ InterfaceIndex=$nic.ifIndex; IPAddress=$plan.Gateway; PrefixLength=24 }
if ($missing.Count -eq 2) { $null = New-NetIPAddress @gateway } # Windows populates both stores by default.
elseif ($missing.Count -eq 1) { $null = New-NetIPAddress @gateway -PolicyStore $missing[0] }
if (!$scope.Nat) { $null = New-NetNat -Name $name -InternalIPInterfaceAddressPrefix $plan.Prefix }
$null = Get-RigNetwork
