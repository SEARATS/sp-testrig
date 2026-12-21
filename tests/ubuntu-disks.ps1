# Run on a Hyper-V host as an administrator. Uses only a newly created, disposable VM.
$ErrorActionPreference = 'Stop'
$name = 'RigDiskTest-' + [guid]::NewGuid().ToString('N')
$root = Join-Path $env:TEMP $name
$dir = Join-Path $root $name
if (Test-Path -LiteralPath $root) { throw "Test directory exists: $root" }
$helper = Join-Path $PSScriptRoot '..\linux\hyper-v\clean-copy.ps1'
$rig = @{NonInteractive=$true;Name=$name;Root=$root}
$disk = Join-Path $dir 'system.vhdx'
$null = New-Item -ItemType Directory -Path $dir
$vm = $null
try {
    $vm = New-VM -Name $name -Generation 2 -Path $root -NewVHDPath $disk -NewVHDSizeBytes 64MB
    Set-VM -VM $vm -AutomaticCheckpointsEnabled $false -CheckpointType Disabled
    $cred = Join-Path $dir 'tester.xml'
    [pscredential]::new('tester',(ConvertTo-SecureString ([guid]::NewGuid().ToString()) -AsPlainText -Force)) | Export-Clixml -LiteralPath $cred
    $null = New-Item -ItemType File -Path (Join-Path $dir 'tester_key')
    $source = Join-Path $dir 'source.iso'
    [IO.File]::WriteAllText($source,'borrowed')
    @{VMId=$vm.Id;SourceIso=$source} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'build-info.json')

    # The previous Linux helper saved these exact filenames and identity fields.
    $vault = Join-Path $root "clean\$($vm.Id)"
    $generation = Join-Path $vault '20260101T0000000000000Z'
    $null = New-Item -ItemType Directory -Path $generation
    $parent = Join-Path $generation 'disk.vhdx'
    Copy-Item -LiteralPath $disk -Destination $parent
    Copy-Item -LiteralPath $cred -Destination $generation
    $manifest = @{VMId=[string]$vm.Id;DiskId=[string](Get-VHD -Path $disk).DiskIdentifier
        DiskSHA256=(Get-FileHash -LiteralPath $parent).Hash;CredentialSHA256=(Get-FileHash -LiteralPath $cred).Hash}
    $manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $generation 'manifest.json')
    & $helper @rig -Restore
    if ((Get-VMHardDiskDrive -VM $vm).Path -ne $disk -or (Test-Path -LiteralPath (Join-Path $dir 'disk-switch.json'))) { throw 'Preview changed VM state.' }
    [IO.File]::AppendAllText((Join-Path $generation 'tester.xml'),' ')
    try { & $helper @rig -Restore -Yes; throw 'Accepted corrupt save' } catch { if ($_ -notmatch 'checksum mismatch') { throw } }
    if ((Get-VMHardDiskDrive -VM $vm).Path -ne $disk -or (Test-Path -LiteralPath (Join-Path $dir 'disk-switch.json'))) { throw 'Failed restore changed the attachment or left a pending switch.' }
    Copy-Item -LiteralPath $cred -Destination (Join-Path $generation 'tester.xml') -Force
    & $helper @rig -Restore -Yes
    $child = (Get-VMHardDiskDrive -VM $vm).Path
    if ((Get-VHD -Path $child).ParentPath -ne $parent -or [IO.File]::Exists($disk)) { throw 'Legacy migration failed.' }
    $newHash = (Get-FileHash -LiteralPath $parent).Hash
    if ($newHash -ne $manifest.DiskSHA256) { throw 'Parent changed.' }
    [pscredential]::new('tester',(ConvertTo-SecureString ([guid]::NewGuid().ToString()) -AsPlainText -Force)) | Export-Clixml -LiteralPath $cred
    function Set-VMHardDiskDrive {
        param($VMHardDiskDrive,$Path)
        Hyper-V\Set-VMHardDiskDrive -VMHardDiskDrive $VMHardDiskDrive -Path $Path
        throw 'Interrupted disk switch'
    }
    try { & $helper @rig -Restore -Yes; throw 'Expected interruption' } catch { if ($_ -notmatch 'Interrupted disk switch') { throw } }
    finally { Remove-Item -LiteralPath Function:\Set-VMHardDiskDrive }
    $switched = (Get-VMHardDiskDrive -VM $vm).Path
    if ($switched -eq $child -or ![IO.File]::Exists($child)) { throw 'Prior disk lost during switch.' }
    & $helper @rig -Restore -Yes
    if ((Get-VMHardDiskDrive -VM $vm).Path -ne $switched -or [IO.File]::Exists($child) -or (Get-FileHash -LiteralPath $cred).Hash -ne $manifest.CredentialSHA256) { throw 'Disk or credential recovery failed.' }
    & $helper @rig -Save -Yes
    $promoted = (Get-VHD -Path (Get-VMHardDiskDrive -VM $vm).Path).ParentPath
    if ($promoted -eq $parent -or ![IO.File]::Exists($parent)) { throw 'Expected an independent second generation.' }
    $borrower = $null
    try {
        $borrowed = Join-Path $root 'borrowed.vhdx'
        New-VHD -Path $borrowed -Differencing -ParentPath $parent | Out-Null
        $borrower = New-VM -Name "$name-other" -Path $root -Generation 2 -VHDPath $borrowed
        try { & $helper @rig -Remove -VMId $vm.Id -Yes; throw 'Deleted shared parent' } catch { if ($_ -notmatch 'also used by') { throw } }
        if (!(Test-Path -LiteralPath $parent) -or !(Get-VM -Id $vm.Id)) { throw 'Shared-media rejection changed the VM.' }
    } finally {
        if ($borrower) { Remove-VM -VM $borrower -Force }
        [IO.File]::Delete($borrowed)
    }
    $media = Join-Path $dir 'installer.iso'
    [IO.File]::WriteAllText($media,'generated')
    try { & $helper @rig -Remove -VMId ([guid]::NewGuid()) -Yes; throw 'Accepted wrong ID' } catch { if ($_ -notmatch 'VM ID mismatch') { throw } }
    & $helper @rig -Remove
    # Interrupt after Hyper-V has deleted the registration. A second invocation must finish from the receipt.
    function Remove-VM { param($VM,[switch]$Force); Hyper-V\Remove-VM -VM $VM -Force; throw 'Interrupted retirement' }
    try { & $helper @rig -Remove -VMId $vm.Id -Yes; throw 'Expected interruption' } catch { if ($_ -notmatch 'Interrupted retirement') { throw } }
    finally { Remove-Item -LiteralPath Function:\Remove-VM }
    & $helper @rig -Remove -VMId $vm.Id -Yes
    $remaining = @(Get-ChildItem -LiteralPath $dir -Force -Recurse | Where-Object FullName -ne $source)
    if ((Get-VM | Where-Object Id -eq $vm.Id) -or (Test-Path -LiteralPath $vault) -or $remaining) { throw "Retirement left rig files behind: $($remaining.FullName -join ', ')" }
    if (![IO.File]::Exists($source)) { throw 'Retirement deleted borrowed media.' }
    'PASS legacy restore, preview, promotion, identity check and full retirement'
} finally {
    if ($vm) {
        $owned = Get-VM | Where-Object Id -eq $vm.Id
        if ($owned) { Hyper-V\Remove-VM -VM $owned -Force }
    }
    $expected = [IO.Path]::GetFullPath((Join-Path $env:TEMP $name))
    if ((Get-Item -LiteralPath $root).FullName -eq $expected -and $name -match '^RigDiskTest-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $expected -Recurse -Force
    }
}
