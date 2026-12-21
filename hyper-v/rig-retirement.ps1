# Remove only inventoried files, after verifying their absolute paths and other VM registrations.
# Keep the receipt outside the build folder so an interrupted retirement can be retried by ID.
function Get-RigRetirementPlan($VM,[guid]$Id,$Name,$Dir,$Credential,$GeneratedIso,[string]$SourceIso,[string]$LegacyDisk) {
    $root = Get-RigPath (Split-Path $Dir -Parent)
    $vault = Get-RigPath (Join-Path $root "clean\$Id")
    $receipt = Get-RigPath (Join-Path $root ".retire-$Id.json")
    $hasReceipt = [IO.File]::Exists($receipt)
    if ($VM -and ($VM.Id -ne $Id -or $VM.Name -ne $Name)) { throw 'VM identity mismatch.' }
    if (!$VM -and !$hasReceipt) { throw "No retirement receipt for $Name ($Id) in $root." }
    if ($hasReceipt) {
        $plan = Read-RigJson $receipt
        if ($plan.VMId -ne [string]$Id -or $plan.Name -ne $Name -or $plan.Dir -ne $Dir) { throw 'Retirement receipt mismatch.' }
    } else {
        $drive = Get-RigDrive $VM
        $disk = Get-RigPath $drive.Path
        $vhd = Get-VHD -Path $disk
        $statePath = Get-RigPath (Join-Path $Dir 'working-disk.json')
        $state = if ([IO.File]::Exists($statePath)) { Read-RigJson $statePath }
        $switchPath = Get-RigPath (Join-Path $Dir 'disk-switch.json')
        $job = if ([IO.File]::Exists($switchPath)) { Read-RigJson $switchPath }
        $switchChild = if ($job) {
            if ($job.VMId -ne [string]$Id) { throw 'Interrupted operation belongs to another VM.' }
            Join-Path $Dir ("working-" + [guid]::Parse($job.Token) + '.vhdx')
        }
        if ($vhd.ParentPath) {
            if ($disk -eq $switchChild) {
                $expected = if ($job.Generation -eq 'legacy') { $LegacyDisk } elseif ($job.Generation -match '^\d{8}T\d{13}Z$') { Join-Path $vault "$($job.Generation)\disk.vhdx" }
                if ($expected -ne $vhd.ParentPath) { throw 'Unexpected parent during interrupted switch.' }
            } else {
                if ($state.VMId -ne [string]$Id -or $disk -ne $state.Child -or $state.Parent -ne $vhd.ParentPath) { throw 'Unrecognized differencing disk.' }
            }
        }
        $keep = @($SourceIso)
        $keep += @(Get-VMDvdDrive -VM $VM | Where-Object { $_.Path -and $_.Path -ne $GeneratedIso } | ForEach-Object Path)
        $lineage = if ($job) { $job.Lineage } elseif ($state) { $state.Lineage } else { [string]$vhd.DiskIdentifier }
        $plan = [ordered]@{Name=$Name; VMId=[string]$Id; Dir=$Dir; Disk=$disk; DiskId=[string]$vhd.DiskIdentifier; Keep=$keep; Lineage=$lineage
            PreviousDisk=$job.Old; PreviousId=$job.OldDiskId; SwitchToken=$job.Token; Configuration=$VM.ConfigurationLocation}
    }
    $files = [Collections.Generic.List[string]]::new()
    $directories = [Collections.Generic.List[string]]::new()
    # Walk only the two dedicated directories, checking each component before descending.
    function Add-RigTree($Path) {
        $path = Get-RigPath $Path
        if (![IO.Directory]::Exists($path)) { return }
        foreach ($item in Get-ChildItem -Force -LiteralPath $path) {
            $entry = Get-RigPath $item.FullName
            if ($plan.Keep -contains $entry) { continue }
            if ($item.PSIsContainer) { Add-RigTree $entry }
            elseif ($entry -ne "$Credential.lock") { $files.Add($entry) }
        }
        $directories.Add($path)
    }
    # The build directory may contain user data or even the host's shared "clean" directory.
    # Hyper-V unregisters its own configuration files. Inventory the rig's remaining files by name.
    $owned = @('build-info.json','working-disk.json','working-disk.json.tmp','disk-switch.json','disk-switch.json.tmp')
    if (!$LegacyDisk) { $owned += 'tester_key','tester_key.pub','known_hosts' }
    if ([IO.Directory]::Exists($Dir)) {
        foreach ($leaf in $owned) {
            $entry = Get-RigPath (Join-Path $Dir $leaf)
            if ([IO.File]::Exists($entry)) { $files.Add($entry) }
        }
        foreach ($leaf in 'Snapshots','Virtual Machines') { $directories.Add((Get-RigPath (Join-Path $Dir $leaf))) }
        $directories.Add($Dir)
    }
    Add-RigTree $vault
    if ($plan.Configuration -and $plan.Configuration -ne $Dir -and [IO.Path]::GetFileName($plan.Configuration) -eq $Name) {
        $configuration = Get-RigPath $plan.Configuration
        foreach ($leaf in 'Virtual Machines','Snapshots') { $directories.Add((Get-RigPath (Join-Path $configuration $leaf))) }
        $directories.Add($configuration)
    }
    $external = Get-RigPath $plan.Disk
    if ([IO.File]::Exists($external)) {
        if ([IO.Path]::GetExtension($external) -ne '.vhdx' -or [string](Get-VHD -Path $external).DiskIdentifier -ne $plan.DiskId) { throw 'Retirement disk identity mismatch.' }
        if (!$files.Contains($external)) { $files.Add($external) }
    }
    if ($plan.PreviousDisk -and [IO.File]::Exists((Get-RigPath $plan.PreviousDisk))) {
        if ([IO.Path]::GetExtension($plan.PreviousDisk) -ne '.vhdx' -or [string](Get-VHD -Path $plan.PreviousDisk).DiskIdentifier -ne $plan.PreviousId) { throw 'Previous disk identity mismatch.' }
        if (!$files.Contains($plan.PreviousDisk)) { $files.Add($plan.PreviousDisk) }
    }
    if ($plan.SwitchToken) {
        $switchChild = Get-RigPath (Join-Path $Dir ("working-" + [guid]::Parse($plan.SwitchToken) + '.vhdx'))
        if ([IO.File]::Exists($switchChild) -and !$files.Contains($switchChild)) { $files.Add($switchChild) }
    }
    if ($LegacyDisk -and [IO.File]::Exists((Get-RigPath $LegacyDisk)) -and [string](Get-VHD -Path $LegacyDisk).DiskIdentifier -eq $plan.Lineage) {
        $files.Add($LegacyDisk)
    }
    foreach ($p in @($GeneratedIso,$Credential,"$Credential.pending","$Credential.disk-restore")) {
        if ($p -and [IO.File]::Exists((Get-RigPath $p)) -and !$files.Contains($p)) { $files.Add($p) }
    }
    if ($plan.Keep | Where-Object { $_ -and $files -contains $_ }) { throw 'Removal includes source media.' }
    [ordered]@{
        Plan=$plan; ActualConfiguration=$VM.ConfigurationLocation; Files=$files.ToArray(); Directories=$directories.ToArray(); Vault=$vault
        Receipt=$receipt; HasReceipt=$hasReceipt; SwitchChild=$switchChild
        Registered=[bool]$VM; State=[string]$VM.State; Metadata=@(Get-RigFileState ($files.ToArray() + $receipt))
    }
}

function Invoke-RigRetirement($VM,[guid]$Id,$Name,$Dir,$Credential,$GeneratedIso,[string]$SourceIso,[string]$LegacyDisk,
                              [switch]$Apply,[switch]$NonInteractive) {
    $target = @{Id=$Id;Name=$Name;Dir=$Dir;Credential=$Credential;GeneratedIso=$GeneratedIso;SourceIso=$SourceIso;LegacyDisk=$LegacyDisk}
    $scope = Get-RigRetirementPlan -VM $VM @target
    $plan = $scope.Plan
    $vault = $scope.Vault
    $external = $plan.Disk
    $receipt = $scope.Receipt
    $files = $scope.Files
    $summary = @("Retire $Name ($Id). Unregister the VM and its legacy network task. Delete the working disk, baselines, credentials, generated media, and any inventoried keys.",
        "Dedicated directories: $Dir and $vault. Keep source media. Delete these files permanently:")
    if ($LegacyDisk) { $summary += "Full retirement includes a matching legacy disk at $LegacyDisk." }
    $summary += $files
    if (!$Apply) { $summary; "Preview only. Shut down the VM and repeat with -VMId $Id -Yes."; return }
    Confirm-RigAction ($summary -join [Environment]::NewLine) -NonInteractive:$NonInteractive
    # Also protect configuration trees of other VMs registered under either dedicated directory.
    foreach ($other in Get-VM | Where-Object Id -ne $Id) {
        foreach ($p in $other.ConfigurationLocation,$other.SnapshotFileLocation,$other.SmartPagingFilePath) {
            if (!$p) { continue }
            $p = Get-RigPath $p
            foreach ($tree in $Dir,$vault) {
                if ($p -eq $tree -or $p.StartsWith("$tree\",[StringComparison]::OrdinalIgnoreCase)) { throw "Directory in use by $($other.Name): $p" }
            }
        }
    }
    Assert-RigPrivate $Id $files
    if ($VM) { Assert-RigOffline $VM $external }
    $lock = $null
    try {
        if ([IO.Directory]::Exists((Split-Path $Credential -Parent))) {
            $lock = [IO.FileStream]::new((Get-RigPath "$Credential.lock"),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
        }
        $registered = @(Get-VM | Where-Object { $_.Name -eq $Name -or $_.Id -eq $Id })
        if ($registered.Count -ne [int]$scope.Registered) { throw 'The registration changed. Preview retirement again.' }
        $current = Get-RigRetirementPlan -VM $registered[0] @target
        Assert-RigUnchanged $scope $current 'The retirement inventory'
        if ($VM) {
            Assert-RigOffline $VM $external
            if (!$scope.HasReceipt) { Write-RigJson $receipt $plan }
            Remove-VM -VM $VM -Force
        }
        . "$PSScriptRoot\network-task.ps1"
        Unregister-RigNetworkTask $Id
        # If retirement is interrupted, a surviving child still needs its parent to validate its identity on retry.
        $orderedFiles = @($external,$scope.SwitchChild,$plan.PreviousDisk) + $files
        foreach ($file in ($orderedFiles | Where-Object { $_ -and $files -contains $_ } | Select-Object -Unique)) {
            if ([IO.File]::Exists((Get-RigPath $file))) {
                if ([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReadOnly) {
                    [IO.File]::SetAttributes($file,([IO.File]::GetAttributes($file) -band (-bnot [IO.FileAttributes]::ReadOnly)))
                }
                [IO.File]::Delete($file)
            }
        }
    } finally { if ($lock) { $lock.Dispose() } }
    foreach ($p in $scope.Directories) {
        if ([IO.Directory]::Exists((Get-RigPath $p)) -and !(Get-ChildItem -Force -LiteralPath $p)) { [IO.Directory]::Delete($p) }
    }
    $cleanRoot = Get-RigPath (Split-Path $vault -Parent)
    if ([IO.Directory]::Exists($cleanRoot) -and !(Get-ChildItem -LiteralPath $cleanRoot -Force)) { [IO.Directory]::Delete($cleanRoot) }
    [IO.File]::Delete($receipt)
    "Retired $Name ($Id)."
}
