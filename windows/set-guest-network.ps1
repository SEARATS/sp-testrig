# Run inside a newly provisioned or migrating single-adapter Windows rig.
[CmdletBinding()]
param([ipaddress]$Address, [ipaddress]$Gateway, [string]$Dns, [switch]$NonInteractive)
$ErrorActionPreference = 'Stop'
if (!$Address -or !$Gateway -or [string]::IsNullOrWhiteSpace($Dns)) { throw 'Supply -Address, -Gateway, and -Dns.' }
$ConfirmPreference = 'None'
$nics = @(Get-NetAdapter | Where-Object HardwareInterface)
if ($nics.Count -ne 1) { throw 'Expected one hardware network adapter inside the Windows guest.' }
$index = $nics[0].ifIndex
$servers = @($Dns.Split(',') | ForEach-Object { ([ipaddress]::Parse($_)).IPAddressToString })
# This file also runs by itself from the answer DVD and over PowerShell Direct.
if (!$NonInteractive) {
    Write-Host "Replace DHCP, IPv4 addresses, default routes, and DNS on $env:COMPUTERNAME adapter $index with $Address/24, $Gateway, and $Dns."
    if ((Read-Host 'Proceed? [y/N]') -notin 'y','yes') { throw 'Cancelled. No changes made.' }
    $current = @(Get-NetAdapter | Where-Object HardwareInterface)
    if ($current.Count -ne 1 -or $current[0].InterfaceGuid -ne $nics[0].InterfaceGuid -or $current[0].ifIndex -ne $index) {
        throw 'The network adapter changed. Review the guest.'
    }
}
Set-NetIPInterface -InterfaceIndex $index -AddressFamily IPv4 -Dhcp Disabled
Get-NetRoute -InterfaceIndex $index -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
    Where-Object NextHop -ne $Gateway.IPAddressToString | Remove-NetRoute -Confirm:$false
Get-NetIPAddress -InterfaceIndex $index -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -ne $Address.IPAddressToString -or $_.PrefixLength -ne 24 } | Remove-NetIPAddress -Confirm:$false
if (!(Get-NetIPAddress -InterfaceIndex $index -IPAddress $Address.IPAddressToString -ErrorAction SilentlyContinue)) {
    $null = New-NetIPAddress -InterfaceIndex $index -IPAddress $Address.IPAddressToString -PrefixLength 24
}
if (!(Get-NetRoute -InterfaceIndex $index -DestinationPrefix '0.0.0.0/0' -NextHop $Gateway.IPAddressToString -ErrorAction SilentlyContinue)) {
    $null = New-NetRoute -InterfaceIndex $index -DestinationPrefix '0.0.0.0/0' -NextHop $Gateway.IPAddressToString
}
Set-DnsClientServerAddress -InterfaceIndex $index -ServerAddresses $servers
