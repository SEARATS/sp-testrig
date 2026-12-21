# Elevated integration tests for disk-only legacy saves and Windows baseline retention.
# The guest boot/readiness wrapper is exercised separately on a provisioned Windows rig.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\hyper-v\rig-disks.ps1"
$name = 'Rig Windows QA ' + [guid]::NewGuid().ToString('N')
$root = Join-Path $env:TEMP $name
$dir = Join-Path $root $name
if (Test-Path -LiteralPath $root) { throw "Test path already in use: $root" }
$helper = Join-Path $PSScriptRoot '..\windows\clean-copy.ps1'
$rig = @{NonInteractive=$true;Name=$name;Root=$root}
$null = New-Item -ItemType Directory -Path $dir
$vm = $null
try {
    $disk = Join-Path $root "$name-moved.vhdx"
    $vm = New-VM -Name $name -Generation 2 -Path $root -NewVHDPath $disk -NewVHDSizeBytes 64MB
    Set-VM -VM $vm -AutomaticCheckpointsEnabled $false -CheckpointType Disabled
    $cred = Join-Path $root "$name-credential.xml"
    $tester = [pscredential]::new('tester',(ConvertTo-SecureString ([guid]::NewGuid().ToString()) -AsPlainText -Force))
    $tester | Export-Clixml -LiteralPath $cred
    $hash = (Get-FileHash -LiteralPath $cred).Hash
    $legacy = Join-Path $root "clean\$name-clean.vhdx"
    $null = New-Item -ItemType Directory -Path (Split-Path $legacy)
    Copy-Item -LiteralPath $disk -Destination $legacy
    $legacyFixture = Join-Path $root 'legacy-retirement-fixture.vhdx'
    Copy-Item -LiteralPath $legacy -Destination $legacyFixture
    $argsDisk = @{VM=$vm;Dir=$dir;Credential=$cred;LegacyDisk=$legacy;LatestOnly=$true;Apply=$true;NonInteractive=$true}
    & $helper @rig
    if ((Get-RigDrive $vm).Path -ne $disk) { throw 'Preview changed the attachment.' }
    Invoke-RigBaseline @argsDisk -Operation Restore
    if ((Get-VHD -Path (Get-RigDrive $vm).Path).ParentPath -ne $legacy -or [IO.File]::Exists($disk) -or (Get-FileHash -LiteralPath $cred).Hash -ne $hash) { throw 'Legacy restore failed.' }
    Invoke-RigBaseline @argsDisk -Operation Save
    $parent = (Get-VHD -Path (Get-RigDrive $vm).Path).ParentPath
    if ($parent -eq $legacy -or [IO.File]::Exists($legacy)) { throw 'Legacy promotion or cleanup failed.' }
    $updated = [pscredential]::new('tester',(ConvertTo-SecureString ([guid]::NewGuid().ToString()) -AsPlainText -Force))
    $updated | Export-Clixml -LiteralPath $cred
    $oldChild = (Get-RigDrive $vm).Path
    function Set-VMHardDiskDrive {
        param($VMHardDiskDrive,$Path)
        Hyper-V\Set-VMHardDiskDrive -VMHardDiskDrive $VMHardDiskDrive -Path $Path
        throw 'Interrupted disk switch'
    }
    try { Invoke-RigBaseline @argsDisk -Operation Restore; throw 'Expected interruption' } catch { if ($_ -notmatch 'Interrupted disk switch') { throw } }
    finally { Remove-Item -LiteralPath Function:\Set-VMHardDiskDrive }
    $attached = (Get-RigDrive $vm).Path
    if ($attached -eq $oldChild -or ![IO.File]::Exists($oldChild)) { throw 'Unexpected disk after interruption.' }
    Invoke-RigBaseline @argsDisk -Operation Restore
    if ([IO.File]::Exists($oldChild) -or $attached -ne (Get-RigDrive $vm).Path -or (Get-FileHash -LiteralPath $cred).Hash -ne $hash) { throw 'Reset failed to recover the matching disk and credential.' }
    Invoke-RigBaseline @argsDisk -Operation Save
    if ([IO.File]::Exists($parent) -or @(Get-RigGenerations (Join-Path $root "clean\$($vm.Id)")).Count -ne 1) { throw 'Superseded baseline survived promotion.' }
    $source = Join-Path $root 'source.iso'
    [IO.File]::WriteAllText($source,'borrowed')
    @{VMId=$vm.Id;SourceIso=$source} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'build-info.json')
    [IO.File]::WriteAllText((Join-Path $dir 'unattend.iso'),'generated')
    Copy-Item -LiteralPath $cred -Destination "$cred.pending"
    # Older rigs can have a legacy backup alongside their newer generation.
    [IO.File]::Move($legacyFixture,$legacy)
    & $helper @rig -Remove
    & $helper @rig -Remove -VMId $vm.Id -Yes
    $remaining = @(Get-ChildItem -LiteralPath $root -Force | Where-Object FullName -ne $source)
    if ($remaining -or ![IO.File]::Exists($source) -or (Get-VM | Where-Object Id -eq $vm.Id)) { throw "Incomplete Windows retirement: $($remaining.FullName)" }
    'PASS Windows legacy migration, credential recovery, single-baseline retention and full retirement'
} finally {
    if ($vm) {
        $owned = Get-VM | Where-Object Id -eq $vm.Id
        if ($owned) { Hyper-V\Remove-VM -VM $owned -Force }
    }
    $expected = [IO.Path]::GetFullPath((Join-Path $env:TEMP $name))
    if ((Get-Item -LiteralPath $root).FullName -eq $expected -and $name -match '^Rig Windows QA [a-f0-9]{32}$') {
        Remove-Item -LiteralPath $expected -Recurse -Force
    }
}
