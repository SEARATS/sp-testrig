<#
.SYNOPSIS
Save an offline Ubuntu baseline, reset the working disk and password, or remove the entire rig.
.DESCRIPTION
Omit -Yes to preview. With -Yes, confirm once or pass -NonInteractive for
authorized automation. Removal also requires the exact -VMId from the preview.
.PARAMETER NonInteractive
Never prompt. Does not imply -Yes.
.EXAMPLE
.\linux\hyper-v\clean-copy.ps1 -Save -Yes -NonInteractive
.EXAMPLE
.\linux\hyper-v\clean-copy.ps1 -Restore -Yes
.EXAMPLE
.\linux\hyper-v\clean-copy.ps1 -Remove
#>
[CmdletBinding(DefaultParameterSetName='Restore')]
param(
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}$')][string]$Name = 'RatsLinuxRig',
    [string]$Root,
    [Parameter(ParameterSetName='Save')][switch]$Save,
    [Parameter(ParameterSetName='Restore')][switch]$Restore,
    [Parameter(ParameterSetName='Remove')][switch]$Remove,
    [guid]$VMId,
    [switch]$Yes,
    [switch]$NonInteractive
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\..\hyper-v\rig-disks.ps1"
. "$PSScriptRoot\..\..\hyper-v\rig-retirement.ps1"
if (($PSBoundParameters.ContainsKey('Remove') -and !$Remove) -or ($PSBoundParameters.ContainsKey('Save') -and !$Save)) {
    throw 'Omit disabled operation switches and specify the intended operation.'
}
if ($Remove -and $Yes -and !$VMId) { throw 'Pass the VM ID shown by the removal preview.' }
$matchesVm = @(Get-VM | Where-Object Name -eq $Name)
if ($matchesVm.Count -gt 1) { throw "Multiple VMs named $Name." }
$vm = $matchesVm | Select-Object -First 1
if ($vm -and $VMId -and $VMId -ne $vm.Id) { throw "VM ID mismatch for $Name." }
if (!$vm -and !($Remove -and $VMId)) { throw "VM $Name is not registered." }
if (!$Root) { $Root = if ($vm) { Split-Path $vm.ConfigurationLocation -Parent } else { Join-Path $HOME 'RatsLinuxRig' } }
$dir = Get-RigPath (Join-Path $Root $Name)
if ($vm -and !$PSBoundParameters.ContainsKey('Root')) { $dir = Get-RigPath $vm.ConfigurationLocation }
if ([IO.Path]::GetFileName($dir) -ne $Name) { throw 'Pass the original build root with -Root.' }
$cred = Get-RigPath (Join-Path $dir 'tester.xml')
if ($vm) {
    $infoPath = Get-RigPath (Join-Path $dir 'build-info.json')
    $info = if ([IO.File]::Exists($infoPath)) { Read-RigJson $infoPath }
    if ($info.VMId) {
        if ([guid]$info.VMId -ne $vm.Id) { throw 'Build directory belongs to another VM.' }
    } elseif ($dir -ne $vm.ConfigurationLocation -or ![IO.File]::Exists((Get-RigPath (Join-Path $dir 'tester_key')))) {
        throw 'This older build requires its original configuration directory and tester key.'
    }
}
if ($Remove) {
    $id = if ($vm) { $vm.Id } else { $VMId }
    Invoke-RigRetirement -VM $vm -Id $id -Name $Name -Dir $dir -Credential $cred -GeneratedIso (Join-Path $dir 'installer.iso') -SourceIso $info.SourceIso -Apply:$Yes -NonInteractive:$NonInteractive
    return
}
$tester = Import-Clixml -LiteralPath $cred
if ($tester -isnot [pscredential] -or $tester.UserName -cne 'tester') { throw "Invalid tester credential at $cred." }
$operation = if ($Save) { 'Save' } else { 'Restore' }
Invoke-RigBaseline -VM $vm -Dir $dir -Credential $cred -Operation $operation -Apply:$Yes -NonInteractive:$NonInteractive
