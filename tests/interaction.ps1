# Offline on Windows PowerShell 5.1 and PowerShell 7. No Hyper-V, WSL, or elevation.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$win = Join-Path $repo windows
$linux = Join-Path $repo 'linux\hyper-v'
$hv = Join-Path $repo hyper-v
$fixture = Join-Path ([IO.Path]::GetTempPath()) ("RigInteraction-" + [guid]::NewGuid())
$lab = @{ Prompts=0; Writes=0; Hashes=0; Answer=''; Plan=''; OnPrompt=$null; Registration=$null }
function Assert-Test($Condition,$Message) { if (!$Condition) { throw $Message } }
function Assert-Failure([scriptblock]$Body,$Pattern) {
    try { $null = & $Body }
    catch { if ($_ -notmatch $Pattern) { throw }; return }
    throw "Expected failure: $Pattern"
}
function Write-Host($Object) { $lab.Plan = [string]$Object }
function Read-Host($Prompt,[switch]$AsSecureString) {
    $lab.Prompts++
    if ($lab.OnPrompt) { & $lab.OnPrompt }
    if ($AsSecureString) { return (ConvertTo-SecureString 'fixture' -AsPlainText -Force) }
    $lab.Answer
}
function Get-VM { $lab.Registration }
function Get-VMSwitch {
    [pscustomobject]@{Name='SeaPowerTestRig';Id='fixture';SwitchType='Internal'
        Notes='{"Owner":"SeaPowerTestRig","Prefix":"172.26.200.0/24","DnsServers":["1.1.1.1","1.0.0.1"]}'}
}
function Get-NetRoute {}
function Get-NetIPAddress { [pscustomobject]@{IPAddress='172.26.200.1';PrefixLength=24} }
function Get-NetNat { [pscustomobject]@{Name='SeaPowerTestRig';InternalIPInterfaceAddressPrefix='172.26.200.0/24';Active=$true} }
function Get-VMNetworkAdapter { $lab.Adapter }
function Get-VMNetworkAdapterExtendedAcl {}
function Get-ScheduledTask { Get-Item -LiteralPath "$fixture\absent-task" -ErrorAction Stop }
function Unregister-ScheduledTask { throw 'Unexpected task removal' }
function Add-VMNetworkAdapterExtendedAcl { $lab.Writes++ }
function Get-VMHostPartitionableGpu { [pscustomobject]@{Name='PCI#VEN_10DE#test'} }
function Add-VMGpuPartitionAdapter($InstancePath) { throw 'Unexpected GPU change' }
function Get-VMGpuPartitionAdapter {}
function Get-CimInstance($ClassName) {
    switch ($ClassName) {
        Win32_OperatingSystem { [pscustomobject]@{Caption='Test';BuildNumber=22000} }
        Win32_PnPSignedDriver { [pscustomobject]@{DeviceID='PCI\VEN_10DE\test';DeviceName='Fixture GPU';DriverVersion='1';InfName='test.inf'} }
        default { throw 'Driver inventory reached' }
    }
}
function Get-ItemProperty { [pscustomobject]@{Active='fixture'} }
function Get-FileHash($LiteralPath) {
    $lab.Hashes++
    if ($lab.OnHash) { & $lab.OnHash }
    if ($LiteralPath -eq $mediaFile) {
        if ($lab.BadIso) { return @{Hash='invalid'} }
        return @{Hash='601e30fbf5d97759367c632e2c33630665039b7e2158fd068403da3ccf1bda1f'}
    }
    Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $LiteralPath
}
function Get-VMHardDiskDrive { $lab.Drive }
function Get-VMSnapshot {}
function Get-VMDvdDrive {}
function Get-VHD($Path) {
    [pscustomobject]@{DiskIdentifier=$lab.DiskId;VhdFormat='VHDX';ParentPath=$lab.Parents[$Path];Attached=$false}
}
function New-VHD($Path,$ParentPath,[switch]$Differencing) {
    $lab.Parents[$Path]=$ParentPath
    [IO.File]::WriteAllText($Path,'child')
}
function Set-VMHardDiskDrive($Path) { $lab.Drive.Path=$Path; $lab.Writes++ }
function New-VM { throw 'Unexpected VM creation' }
function Remove-VM { throw 'Unexpected VM removal' }
function Start-VM { throw 'Unexpected start' }
function Stop-VM { throw 'Unexpected stop' }
function Start-Sleep { throw 'Unexpected wait' }
function New-PSSession { throw 'Unexpected guest connection' }
function Invoke-Command { throw 'Unexpected remote command' }
function ssh.exe { throw 'Unexpected SSH' }
function wsl.exe { throw 'Unexpected WSL' }

$null = New-Item -ItemType Directory -Path $fixture
try {
    $mediaFile = Join-Path $fixture 'fixture media.iso'
    [IO.File]::WriteAllText($mediaFile,'fixture')
    $build = @{Iso=$mediaFile;Root=$fixture;Name='Test'}
    $network = & "$hv\setup-network.ps1" -Preview -NonInteractive
    Assert-Test ($network.Gateway -eq '172.26.200.1') 'Network preview changed'
    Assert-Failure { & "$hv\setup-network.ps1" -Preview -Prefix '172.26.201.0/24' -NonInteractive } 'recorded subnet'
    & "$win\build-vm.ps1" @build -NonInteractive -ValidateOnly
    $preview = & "$win\setup.ps1" -Iso $mediaFile -Root $fixture -Name Test -DryRun -NonInteractive
    Assert-Test ($LASTEXITCODE -eq 0 -and $preview -match 'Dry run' -and $preview -match 'Force off and remove') 'Windows preview or failure default'
    $preview = & "$linux\build-vm.ps1" @build -NonInteractive -DryRun
    Assert-Test ($preview -match 'Dry run' -and $lab.Hashes -eq 1) 'Ubuntu dry run skipped validation'
    Assert-Test (!$lab.Prompts -and !$lab.Writes) 'Preview asked or mutated'
    Assert-Failure { & "$linux\build-vm.ps1" @build } 'Cancelled'
    Assert-Test ($lab.Prompts -eq 1 -and $lab.Hashes -eq 1 -and $lab.Plan -match 'Secure Boot off') 'Ubuntu prompted too late'
    $lab.BadIso=$true
    Assert-Failure { & "$linux\build-vm.ps1" @build -NonInteractive } 'SHA256SUMS'
    Assert-Test ($lab.Prompts -eq 1 -and $lab.Hashes -eq 2) 'Unattended Ubuntu build skipped validation or prompted'
    Assert-Failure { & "$win\build-vm.ps1" @build } 'Cancelled'
    Assert-Test ($lab.Plan -match 'Force off' -and $lab.Plan -match 'Restrict LAN') 'Missing consequential defaults'
    Assert-Failure { & "$win\build-vm.ps1" @build -KeepFailedVM -AllowLan } 'Cancelled'
    Assert-Test ($lab.Plan -match 'Keep a failed build' -and $lab.Plan -match 'Allow LAN') 'Explicit choices missing'
    Assert-Test (!(Test-Path -LiteralPath "$fixture\Test")) 'Cancelled build created files'
    'PASS network, dry runs, explicit options, defaults, cancellation before hashing, and unattended ISO rejection'

    # In the combined setup, the only approval is before password entry and driver enumeration.
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
        $principal.IsInRole([Security.Principal.SecurityIdentifier]'S-1-5-32-578')) {
        $count = $lab.Prompts
        Assert-Failure { & "$win\setup.ps1" -Iso $mediaFile -Root $fixture -N Test -PromptForPassword } 'Cancelled'
        Assert-Test ($lab.Prompts -eq $count+1) 'Unexpected password prompt on cancellation'
        $lab.Answer = 'yes'
        Assert-Failure { & "$win\setup.ps1" -Iso $mediaFile -Root $fixture -Name Test -PromptForPassword } 'Driver inventory reached'
        Assert-Test ($lab.Prompts -eq $count+4) 'Expected one approval and two secure inputs'
        Assert-Failure { & "$win\setup.ps1" -Iso $mediaFile -Root $fixture -Name Test -NonInteractive } 'Driver inventory reached'
        Assert-Test ($lab.Prompts -eq $count+4) 'Unattended setup prompted'
        'PASS Windows setup input timing'
        $lab.Answer = 'no'
    }

    $lab.Registration = [pscustomobject]@{Name='Test';Id=[guid]::NewGuid();State='Running';ConfigurationLocation="$fixture\Test"}
    $lab.Adapter = [pscustomobject]@{Id="Microsoft:$($lab.Registration.Id)\$([guid]::NewGuid())";Name='SeaPowerTestRig 172.26.200.11';SwitchName='SeaPowerTestRig'}
    $rig = @{Name='Test';Root=$fixture}
    $null = New-Item -ItemType Directory -Path "$fixture\Test"
    $cred = [pscredential]::new('tester',(ConvertTo-SecureString 'offline' -AsPlainText -Force))
    foreach ($path in "$fixture\Test-credential.xml","$fixture\Test\tester.xml") { $cred | Export-Clixml -LiteralPath $path }
    Assert-Failure { & "$win\gpu-setup.ps1" @rig } 'Cancelled'
    Assert-Test ($lab.Plan -match 'force a restart') 'GPU restart not disclosed'
    Assert-Failure { & "$win\install-guest.ps1" @rig -Dev } 'Cancelled'
    Assert-Test ($lab.Plan -match 'Git, Python') 'Missing optional software'
    Assert-Failure { & "$hv\migrate-network.ps1" Ubuntu @rig } 'Cancelled'
    Assert-Test ($lab.Plan -match 'unrestricted LAN' -and $lab.Plan -match '172.26.200.11') 'Migration scope missing'
    foreach ($platform in $win,$linux) {
        Assert-Failure { & "$platform\change-guest-password.ps1" @rig } 'Cancelled'
        $count = $lab.Prompts
        Assert-Failure { & "$platform\change-guest-password.ps1" @rig -NonInteractive } 'NewPassword'
        Assert-Test ($lab.Prompts -eq $count) 'Unattended password change asked for input'
    }
    $lab.Answer = 'yes'
    $count = $lab.Prompts
    Assert-Failure { & "$win\change-guest-password.ps1" @rig } 'Unexpected guest connection'
    Assert-Test ($lab.Prompts -eq $count+3 -and !(Test-Path -LiteralPath "$fixture\Test-credential.xml.pending")) 'Password prompt sequence or cleanup'
    $lab.OnPrompt = { if (Get-ChildItem -LiteralPath $fixture -Recurse | Where-Object Extension -eq '.lock') { throw 'Locked before password entry' } }
    Assert-Failure { & "$linux\change-guest-password.ps1" @rig } 'Unexpected SSH'
    $lab.OnPrompt = $null
    $count = $lab.Prompts
    & "$win\network-rules.ps1" -Name Test -AllowHostSsh | Out-Null
    Assert-Test ($lab.Prompts -eq $count+1 -and $lab.Writes -eq 19) 'Expected one approval for the nested ACL worker'
    & "$win\network-rules.ps1" -Name Test -NonInteractive | Out-Null
    Assert-Test ($lab.Prompts -eq $count+1 -and $lab.Writes -eq 37) 'Nested unattended ACL worker prompted or skipped work'
    'PASS GPU, installation, password, migration, and nested network choices'

    $lab.Registration.State='Off'
    $lab.DiskId=[guid]::NewGuid()
    $lab.Parents=@{}
    $lab.Drive=[pscustomobject]@{Path="$fixture\Test\working.vhdx"}
    [IO.File]::WriteAllText($lab.Drive.Path,'disk')
    [IO.File]::WriteAllText("$fixture\Test\tester_key",'fixture')
    $lab.Answer = 'no'
    $count = $lab.Prompts
    foreach ($platform in $win,$linux) {
        $copy = "$platform\clean-copy.ps1"
        $preview = & $copy @rig -NonInteractive -Save
        Assert-Test ($preview -match 'working.vhdx') 'Save preview lost working path'
        $preview = & $copy @rig -NonInteractive -Remove
        Assert-Test ($preview -match 'Preview only') 'Removal preview executed'
        Assert-Failure { & $copy @rig -Remove -Yes -NonInteractive } 'VM ID'
        Assert-Failure { & $copy @rig -Yes -VMId ([guid]::NewGuid()) -NonInteractive } 'VM ID mismatch'
        Assert-Failure { & $copy @rig -Save -Yes } 'Cancelled'
        if ($platform -eq $win) {
            Assert-Test ($lab.Plan -match 'matching legacy disk' -and $lab.Plan -match 'forced to stop') 'Windows risks missing'
        }
        Assert-Failure { & $copy @rig -Remove -VMId $lab.Registration.Id -Yes } 'Cancelled'
    }
    Assert-Test ($lab.Prompts -eq $count+4 -and $lab.Writes -eq 37) 'Preview or rejection changed state'
    Assert-Test (!(Get-ChildItem -LiteralPath $fixture -Recurse | Where-Object Extension -in '.lock','.pending','.json')) 'Cancelled operation left state'
    $lab.Answer='y'
    $lab.OnPrompt = { $lab.Drive.Path="$fixture\Test\different.vhdx" }
    Assert-Failure { & $copy @rig -Save -Yes } 'changed'
    $lab.Drive.Path="$fixture\Test\working.vhdx"
    $lab.OnPrompt = { [IO.File]::WriteAllText("$fixture\Test\known_hosts",'appeared') }
    Assert-Failure { & $copy @rig -Remove -VMId $lab.Registration.Id -Yes } 'inventory changed'
    $lab.OnPrompt = $null
    $count = $lab.Prompts
    & $copy @rig -Save -Yes | Out-Null
    $child = $lab.Drive.Path
    $otherSave = "$fixture\clean\$($lab.Registration.Id)\20990101T0000000000000Z"
    $lab.OnHash = {
        $lab.OnHash = $null
        $null = New-Item -ItemType Directory -Path $otherSave
        [IO.File]::WriteAllText("$otherSave\manifest.json",'{}')
    }
    Assert-Failure { & $copy @rig -Restore -Yes -NonInteractive } 'selected baselines changed'
    Assert-Test ($lab.Drive.Path -eq $child) 'Restore switched after a new save appeared'
    [IO.File]::Delete("$otherSave\manifest.json")
    [IO.Directory]::Delete($otherSave)
    & $copy @rig -Restore -NonInteractive | Out-Null
    Assert-Test ($lab.Drive.Path -eq $child) 'Restore preview changed disk'
    & $copy @rig -Restore -Yes -NonInteractive | Out-Null
    Assert-Test ($lab.Prompts -eq $count+1 -and $lab.Writes -eq 39 -and $lab.Drive.Path -ne $child) 'Save or restore interaction failed'
    & {
        function Remove-VM { $lab.Registration = $null }
        $id = $lab.Registration.Id
        & $copy @rig -Remove -VMId $id -Yes -NonInteractive | Out-Null
        Assert-Test (!$lab.Registration -and !(Test-Path -LiteralPath "$fixture\Test") -and
            !(Test-Path -LiteralPath "$fixture\.retire-$id.json")) 'Simulated retirement failed'
    }
    'PASS both disk previews, rejection, VM IDs, scope changes, and simulated save and restore'
} finally {
    $owned = Get-Item -LiteralPath $fixture
    if ($owned.FullName -ne $fixture -or ($owned.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected fixture path' }
    Remove-Item -LiteralPath $owned.FullName -Recurse -Force
    if (Test-Path -LiteralPath $fixture) { throw 'Fixture cleanup failed' }
}
