<#
.SYNOPSIS
Save or restore the Windows rig's disk and tester credential, or retire the rig.
.DESCRIPTION
Omit -Yes to preview. With -Yes, confirm once or pass -NonInteractive for
authorized automation. Removal also requires the exact -VMId from the preview.
.PARAMETER NonInteractive
Never prompt. Does not imply -Yes.
.EXAMPLE
.\windows\clean-copy.ps1 -Save -Yes -NonInteractive
.EXAMPLE
.\windows\clean-copy.ps1 -Yes
.EXAMPLE
.\windows\clean-copy.ps1 -Remove
#>
[CmdletBinding(DefaultParameterSetName='Restore')]
param(
    [string]$Name = 'RatsTestRig',
    [string]$Root = (Join-Path $HOME 'RatsTestRig'),
    [Parameter(ParameterSetName='Save')][switch]$Save,
    [Parameter(ParameterSetName='Restore')][switch]$Restore,
    [Parameter(ParameterSetName='Remove')][switch]$Remove,
    [guid]$VMId,
    [switch]$Yes,
    [switch]$NonInteractive
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\hyper-v\rig-disks.ps1"
. "$PSScriptRoot\..\hyper-v\rig-retirement.ps1"
if ([string]::IsNullOrWhiteSpace($Name) -or $Name -match '^[ .]|[ .]$|[\[\]]' -or
    $Name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { throw 'Expected one Windows VM directory name.' }
$root = Get-RigPath $Root
$dir = Get-RigPath (Join-Path $root $Name)
$cred = Get-RigPath (Join-Path $root "$Name-credential.xml")
$legacy = Get-RigPath (Join-Path $root "clean\$Name-clean.vhdx")
if (($PSBoundParameters.ContainsKey('Remove') -and !$Remove) -or ($PSBoundParameters.ContainsKey('Save') -and !$Save)) {
    throw 'Omit disabled operation switches and specify the intended operation.'
}
if ($Remove -and $Yes -and !$VMId) { throw 'Pass the VM ID shown by the removal preview.' }
$matchesVm = @(Get-VM | Where-Object Name -eq $Name)
if ($matchesVm.Count -gt 1) { throw "Multiple VMs named $Name." }
$vm = $matchesVm | Select-Object -First 1
if ($vm -and $VMId -and $vm.Id -ne $VMId) { throw "VM ID mismatch for $Name." }
if (!$vm -and !($Remove -and $VMId)) { throw "VM $Name is not registered." }
if ($vm) {
    $infoPath = Get-RigPath (Join-Path $dir 'build-info.json')
    $info = if ([IO.File]::Exists($infoPath)) { Read-RigJson $infoPath }
    if ($info.VMId) {
        if ([guid]$info.VMId -ne $vm.Id) { throw 'Build directory belongs to a different VM.' }
    } elseif ($dir -ne $vm.ConfigurationLocation -and $dir -ne [IO.Path]::GetDirectoryName((Get-RigDrive $vm).Path)) {
        throw 'Pass the original build root for this registered Windows rig.'
    } elseif (![IO.File]::Exists($cred) -and ![IO.File]::Exists((Get-RigPath (Join-Path $dir 'unattend.iso')))) {
        throw 'This older Windows rig requires its original credential file or generated answer ISO.'
    }
}
if ($Remove) {
    $id = if ($vm) { $vm.Id } else { $VMId }
    Invoke-RigRetirement -VM $vm -Id $id -Name $Name -Dir $dir -Credential $cred -GeneratedIso (Join-Path $dir 'unattend.iso') -SourceIso $info.SourceIso -LegacyDisk $legacy -Apply:$Yes -NonInteractive:$NonInteractive
    return
}
$tester = Import-Clixml -LiteralPath $cred
if ($tester -isnot [pscredential] -or $tester.GetNetworkCredential().UserName -ne 'tester') { throw "Invalid tester credential at $cred." }
$operation = if ($Save) { 'Save' } else { 'Restore' }
$argsDisk = @{VM=$vm;Dir=$dir;Credential=$cred;Operation=$operation;LegacyDisk=$legacy;LatestOnly=$true}
$shutdown = { param($machine)
    if ((Get-VM -Id $machine.Id).State -ne 'Off') { Stop-VM -VM $machine -Force }
}
$restart = { param($machine)
    Start-VM -VM $machine
    & (Join-Path $PSScriptRoot 'wait-ready.ps1') -Name $Name -Root $Root -Minutes 10 -NonInteractive -ExpectedVMId $machine.Id
    if ($LASTEXITCODE) { throw "Disk switch completed. Windows readiness check failed for $Name." }
}
Invoke-RigBaseline @argsDisk -Apply:$Yes -NonInteractive:$NonInteractive -BeforeOffline $shutdown -AfterSwitch $restart
