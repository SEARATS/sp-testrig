# Run a command as tester in the installed rig, or open its interactive SSH shell.
# -NonInteractive requires -Command or -ConnectionInfo. SSH reads only an explicit password pipeline.
[CmdletBinding(DefaultParameterSetName = 'Shell')]
param(
    [Parameter(Position=0)][string]$Name = 'RatsLinuxRig',
    [Parameter(Position=1)][string]$Root = (Join-Path $HOME 'RatsLinuxRig'),
    [Parameter(Position=2, ParameterSetName='Shell')][string]$Command,
    [Parameter(Position=3, ParameterSetName='Shell')][securestring[]]$PasswordInput,
    [Parameter(ParameterSetName='Connection')][switch]$ConnectionInfo,
    [switch]$NonInteractive,
    [guid]$ExpectedVMId
)
$ErrorActionPreference = 'Stop'
if (!$ConnectionInfo -and [string]::IsNullOrWhiteSpace($Command) -and ($NonInteractive -or $PasswordInput)) {
    throw 'Supply -Command or -ConnectionInfo. An interactive SSH shell requires a terminal.'
}
if ($ExpectedVMId) {
    . "$PSScriptRoot\..\..\hyper-v\interaction.ps1"
    $nic = Get-VMNetworkAdapter -VM (Get-RigTarget $Name $ExpectedVMId)
} else { $nic = Get-VMNetworkAdapter -VMName $Name }
if ($nic.SwitchName -eq 'SeaPowerTestRig') {
    if ($nic.Name -notmatch '^SeaPowerTestRig (172\.(?:1[6-9]|2[0-9]|3[01])\.\d{1,3}\.\d{1,3})$') { throw "Missing reserved rig IPv4 address for $Name." }
    $ip = [ipaddress]::Parse($Matches[1]).IPAddressToString
} else { $ip = $nic.IPAddresses | Where-Object { $_ -match '^\d+\.' } | Select-Object -First 1 }
if (!$ip) {
    $mac = $nic.MacAddress -replace '(..)(?!$)','$1-'
    $neighbors = @(Get-NetNeighbor -InterfaceAlias "vEthernet ($($nic.SwitchName))" -AddressFamily IPv4 |
        Where-Object { $_.LinkLayerAddress -eq $mac -and $_.State -in 'Reachable','Stale','Delay','Probe','Permanent' })
    $addresses = @($neighbors | Select-Object -ExpandProperty IPAddress -Unique)
    if ($addresses.Count -gt 1 -and $nic.SwitchName -eq 'Default Switch') {
        # ICS can retain several permanent neighbors for one MAC after failed DHCP attempts.
        # Match its current entry for the autoinstall hostname to this VM's adapter.
        $leaseFile = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts.ics'
        $leases = @(Select-String -LiteralPath $leaseFile -Pattern '^\s*([\d.]+)\s+rats-linux\.mshome\.net(?=\s|$)' -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Matches[0].Groups[1].Value } | Where-Object { $_ -in $addresses } | Select-Object -Unique)
        if ($leases.Count -eq 1) { $addresses = $leases }
    }
    if ($addresses.Count -gt 1) {
        $addresses = @($neighbors | Where-Object State -eq 'Reachable' | Select-Object -ExpandProperty IPAddress -Unique)
        if ($addresses.Count -ne 1) { throw "Multiple possible addresses for $Name. Check its DHCP lease in VMConnect." }
    }
    if ($addresses.Count -eq 1) { $ip = $addresses[0] }
}
if (!$ip) { throw "No guest IPv4 address yet. Check the VMConnect console for $Name." }
$dir = (Get-Item -LiteralPath (Join-Path $Root $Name)).FullName
$argsSsh = @('-i', './tester_key', '-o', 'IdentitiesOnly=yes', '-o', 'BatchMode=yes',
    '-o','ConnectTimeout=8','-o','StrictHostKeyChecking=accept-new','-o',"HostKeyAlias=$Name",
    '-o','UserKnownHostsFile=./known_hosts', "tester@$ip")
if ($ConnectionInfo) {
    return [pscustomobject]@{ Directory = $dir; SshArguments = $argsSsh }
}
if ($Command) { $argsSsh += $Command }
# Relative SSH options keep a build path containing spaces intact on both
# Windows PowerShell 5.1 and PowerShell 7.
Push-Location -LiteralPath $dir
try {
    if ($PSBoundParameters.ContainsKey('PasswordInput')) {
        if (!$Command) { throw 'PasswordInput requires a guest command.' }
        $OutputEncoding = [Text.UTF8Encoding]::new($false, $true)
        $PasswordInput | ForEach-Object { [Net.NetworkCredential]::new('', $_).Password } | & ssh.exe -T @argsSsh
    } elseif ($NonInteractive) {
        & ssh.exe -nT @argsSsh
    } else {
        & ssh.exe @argsSsh
    }
    if ($LASTEXITCODE) { throw "Guest SSH exited with code $LASTEXITCODE." }
} finally { Pop-Location }
