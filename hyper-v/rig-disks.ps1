# Host-side disk lifecycle shared by the rig-specific entry points (Windows PowerShell 5.1).
. "$PSScriptRoot\interaction.ps1"

function Get-RigPath([string]$Path) {
    $provider = $null
    $drive = $null
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path,[ref]$provider,[ref]$drive)
    if ($provider.Name -ne 'FileSystem') { throw "Expected a filesystem path: $Path" }
    for ($p = $full; $p; $p = [IO.Path]::GetDirectoryName($p)) {
        $item = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Linked path: $p" }
    }
    $full
}

function Read-RigJson($Path) {
    Get-Content -LiteralPath (Get-RigPath $Path) -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Write-RigJson($Path,$Record) {
    $temp = Get-RigPath "$Path.tmp"
    [IO.File]::WriteAllText($temp,($Record | ConvertTo-Json -Depth 5))
    if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp,$Path,[NullString]::Value) }
    else { [IO.File]::Move($temp,$Path) }
}

function Get-RigDrive($VM) {
    $drives = @(Get-VMHardDiskDrive -VM $VM)
    if ($drives.Count -ne 1 -or !$drives[0].Path -or $drives[0].SupportPersistentReservations -or (Get-VMSnapshot -VM $VM)) {
        throw 'Expected one private VHDX and no Hyper-V checkpoints.'
    }
    $drives[0]
}

function Assert-RigOffline($VM,$Path) {
    $current = Get-VM -Id $VM.Id
    if ($current.State -ne 'Off' -or (Get-RigDrive $current).Path -ne $Path -or (Get-VHD -Path $Path).Attached) {
        throw "Shut down $($VM.Name) and verify its disk attachment before continuing."
    }
}

function Assert-RigPrivate($Id,[string[]]$Files) {
    foreach ($other in Get-VM | Where-Object Id -ne $Id) {
        $drives = @(Get-VMHardDiskDrive -VM $other)
        $dvds = @(Get-VMDvdDrive -VM $other)
        foreach ($snap in Get-VMSnapshot -VM $other) {
            $drives += @(Get-VMHardDiskDrive -VMSnapshot $snap)
            $dvds += @(Get-VMDvdDrive -VMSnapshot $snap)
        }
        foreach ($drive in $drives) {
            for ($p = $drive.Path; $p; $p = (Get-VHD -Path $p).ParentPath) {
                if ($Files -contains (Get-RigPath $p)) { throw "$p is also used by $($other.Name)." }
            }
        }
        foreach ($dvd in $dvds) {
            if ($dvd.Path -and $Files -contains (Get-RigPath $dvd.Path)) { throw "$($other.Name) uses $($dvd.Path)." }
        }
    }
}

function Get-RigGenerations($Vault) {
    if (Test-Path -LiteralPath $Vault) {
        Get-ChildItem -LiteralPath $Vault -Directory | Where-Object {
            $_.Name -match '^\d{8}T\d{13}Z$' -and [IO.File]::Exists((Get-RigPath (Join-Path $_.FullName 'manifest.json')))
        } | Sort-Object Name -Descending
    }
}

# Snapshot the selection before prompting. Never rediscover a broader cleanup set after a long copy.
function Get-RigBaselineScope($VM,$Dir,$Credential,$Vault,$LegacyDisk) {
    $disk = Get-RigPath (Get-RigDrive $VM).Path
    $vhd = Get-VHD -Path $disk
    $generations = @(Get-RigGenerations $Vault | ForEach-Object FullName)
    $legacyId = if ($LegacyDisk -and [IO.File]::Exists((Get-RigPath $LegacyDisk))) {
        [string](Get-VHD -Path $LegacyDisk).DiskIdentifier
    }
    $metadata = @($Credential,"$Credential.pending","$Dir\build-info.json","$Dir\working-disk.json","$Dir\disk-switch.json",$LegacyDisk)
    foreach ($generation in $generations) {
        $metadata += "$generation\manifest.json","$generation\disk.vhdx","$generation\tester.xml"
    }
    [ordered]@{
        Id=[string]$VM.Id; Name=$VM.Name; State=[string]$VM.State; Directory=$VM.ConfigurationLocation
        Disk=$disk; DiskId=[string]$vhd.DiskIdentifier; Parent=$vhd.ParentPath
        LegacyId=$legacyId; Generations=$generations; Files=@(Get-RigFileState $metadata)
    }
}

function Invoke-RigBaseline($VM,$Dir,$Credential,$Operation,[switch]$Apply,[string]$LegacyDisk,[switch]$LatestOnly,
                            [switch]$NonInteractive,[scriptblock]$BeforeOffline,[scriptblock]$AfterSwitch) {
    $id = $VM.Id
    $root = Split-Path $Dir -Parent
    $vault = Get-RigPath (Join-Path $root "clean\$id")
    $journal = Get-RigPath (Join-Path $Dir 'disk-switch.json')
    $statePath = Get-RigPath (Join-Path $Dir 'working-disk.json')
    $drive = Get-RigDrive $VM
    $disk = Get-RigPath $drive.Path
    $scope = Get-RigBaselineScope $VM $Dir $Credential $vault $LegacyDisk
    if ($scope.Disk -ne $disk) { throw 'The working disk changed. Preview again.' }
    $pending = if ([IO.File]::Exists($journal)) { Read-RigJson $journal }
    $generation = $pending.Generation
    $plan = @("$Operation on $($VM.Name) ($id), $($VM.State). Attached disk: $disk")
    if ($pending) {
        $plan += "Interrupted disk switch: resume $($pending.Operation) generation $generation. Previous disk: $($pending.Old)"
        if ($pending.Operation -ne $Operation -or $pending.VMId -ne [string]$id) {
            if (!$Apply) { $plan; return }
            throw "Resume the pending $($pending.Operation) for VM $($pending.VMId) first."
        }
    }
    if ($Operation -eq 'Save') {
        $plan += "Save a standalone baseline and $Credential in $vault and attach a fresh child."
        if ($LatestOnly) {
            $plan += 'Delete superseded Windows baselines and credentials, including any matching legacy disk.'
            $plan += @($scope.Generations | Where-Object { (Split-Path $_ -Leaf) -ne $generation })
            if ($scope.LegacyId) { $plan += "Legacy disk if its identity matches: $LegacyDisk" }
        } else { $plan += 'Keep previous Ubuntu saves.' }
    } else {
        if (!$pending) {
            if ($scope.Generations.Count) { $generation = Split-Path $scope.Generations[0] -Leaf }
            elseif ($scope.LegacyId) { $generation = 'legacy' }
            else { throw "No saved baseline for $($VM.Name)." }
        }
        if ($generation -eq 'legacy') { $plan += "Restore legacy disk $LegacyDisk without a saved credential." }
        else { $plan += "Discard changes, attach a fresh child of $vault\$generation\disk.vhdx, and replace $Credential with its saved copy." }
    }
    $previousDisk = if ($pending) { $pending.Old } else { $disk }
    $plan += "Delete the previous working disk after verification: $previousDisk"
    if ($BeforeOffline) { $plan += 'Windows can be forced to stop. Unsaved work may be lost. Start Windows after the switch.' }
    else { $plan += 'The VM must be off and will stay off.' }
    if (!$Apply) { $plan; return }
    Confirm-RigAction ($plan -join [Environment]::NewLine) -NonInteractive:$NonInteractive
    $lock = [IO.FileStream]::new((Get-RigPath "$Credential.lock"),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
    try {
        $current = Get-RigTarget $VM.Name $id
        Assert-RigUnchanged $scope (Get-RigBaselineScope $current $Dir $Credential $vault $LegacyDisk) 'The disk operation'
        if (Test-Path -LiteralPath (Get-RigPath "$Credential.pending")) { throw 'Finish the pending password change with change-guest-password.ps1 -Resume.' }
        if ($BeforeOffline) { & $BeforeOffline $VM }
        Assert-RigOffline $VM $disk
        $vhd = Get-VHD -Path $disk
        if ($vhd.VhdFormat -ne 'VHDX') { throw 'Expected a VHDX disk.' }
        if ($disk.StartsWith("$vault\",[StringComparison]::OrdinalIgnoreCase) -or $disk -eq $LegacyDisk) {
            throw 'A saved baseline is attached directly. Restore the working-disk attachment before continuing.'
        }
        $state = if ([IO.File]::Exists($statePath)) { Read-RigJson $statePath }
        $lineage = [string]$vhd.DiskIdentifier
        if ($state) {
            if ($state.VMId -ne [string]$id) { throw 'Working disk record belongs to another VM.' }
            $lineage = $state.Lineage
        }
        $resuming = [IO.File]::Exists($journal)
        if ($resuming) {
            $job = Read-RigJson $journal
            if ($job.VMId -ne [string]$id -or $job.Operation -ne $Operation) { throw "Resume the pending $($job.Operation) for VM $($job.VMId) first." }
        } else {
            if ($state) {
                if ($disk -ne $state.Child -or $vhd.ParentPath -ne $state.Parent) { throw 'Working disk or parent differs from the registered baseline.' }
            } elseif ($vhd.ParentPath) { throw 'Unrecognized differencing disk. Expected the original standalone VHDX.' }
            $gen = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffffffZ')
            if ($Operation -eq 'Restore') { $gen = $generation }
            $job = [ordered]@{VMId=[string]$id; Operation=$Operation; Generation=$gen; Token=[guid]::NewGuid().ToString()
                Old=$disk; OldDiskId=[string]$vhd.DiskIdentifier; Lineage=$lineage}
            Write-RigJson $journal $job
        }
        if ($job.Generation -notmatch '^\d{8}T\d{13}Z$' -and !($job.Generation -eq 'legacy' -and $LegacyDisk -and $Operation -eq 'Restore')) { throw 'Invalid baseline generation.' }
        $token = [guid]::Parse($job.Token)
        $child = Get-RigPath (Join-Path $Dir "working-$token.vhdx")
        $old = Get-RigPath $job.Old
        if ($disk -ne $old -and $disk -ne $child) { throw 'VM attachment changed during the disk switch.' }
        $folder = Get-RigPath (Join-Path $vault $job.Generation)
        $parent = Get-RigPath (Join-Path $folder 'disk.vhdx')
        $savedCred = Get-RigPath (Join-Path $folder 'tester.xml')
        $manifest = Get-RigPath (Join-Path $folder 'manifest.json')
        if ($job.Generation -eq 'legacy') { $parent = Get-RigPath $LegacyDisk }
        Assert-RigPrivate $id @($old,$child)
        if ($old -eq $parent) { throw 'The writable attachment and the selected clean parent must be separate files.' }
        if ($Operation -eq 'Save' -and ![IO.File]::Exists($manifest)) {
            if ($disk -ne $old) { throw 'Incomplete baseline after attachment switch.' }
            $null = [IO.Directory]::CreateDirectory($folder)
            # A failed conversion may leave a partial output. Only this journal owns the unpublished generation.
            [IO.File]::Delete($parent)
            if ($vhd.ParentPath) { Convert-VHD -Path $disk -DestinationPath $parent -VHDType Dynamic }
            else {
                $reader = [IO.File]::Open($disk,'Open','Read','Read')
                try { [IO.File]::Copy($disk,$parent) } finally { $reader.Dispose() }
            }
            [IO.File]::Copy($Credential,$savedCred,$true)
            Write-RigJson $manifest ([ordered]@{Version=2;VMId=[string]$id;DiskId=$job.Lineage
                DiskSHA256=(Get-FileHash -LiteralPath $parent).Hash;CredentialSHA256=(Get-FileHash -LiteralPath $savedCred).Hash})
        }
        if ($job.Generation -ne 'legacy') {
            $record = Read-RigJson $manifest
            if ($record.VMId -ne [string]$id -or $record.DiskId -ne $job.Lineage -or
                (Get-FileHash -LiteralPath $savedCred).Hash -ne $record.CredentialSHA256) { throw 'Baseline identity or credential checksum mismatch.' }
            if (($Operation -eq 'Restore' -or $resuming) -and (Get-FileHash -LiteralPath $parent).Hash -ne $record.DiskSHA256) { throw 'Baseline disk checksum mismatch.' }
        } elseif ([string](Get-VHD -Path $parent).DiskIdentifier -ne $job.Lineage) { throw 'Legacy clean disk identifier mismatch.' }
        # Recheck after copying or hashing. Only our own new generation may have appeared.
        $reviewed = @($scope.Generations)
        if ($Operation -eq 'Save' -and $folder -notin $reviewed) { $reviewed = @($folder) + $reviewed }
        $found = @(Get-RigGenerations $vault | ForEach-Object FullName)
        Assert-RigUnchanged @($reviewed | Sort-Object) @($found | Sort-Object) 'The selected baselines'
        $current = Get-RigTarget $scope.Name $id
        Assert-RigOffline $current $disk
        Assert-RigPrivate $id @($old,$child)
        if ($disk -eq $old) {
            if ([string]$vhd.DiskIdentifier -ne $job.OldDiskId) { throw 'Original disk identity changed.' }
            (Get-Item -LiteralPath $parent).IsReadOnly = $true
            if ([IO.File]::Exists($child)) { [IO.File]::Delete($child) }
            New-VHD -Path $child -ParentPath $parent -Differencing | Out-Null
            Assert-RigOffline $VM $old
            Set-VMHardDiskDrive -VMHardDiskDrive $drive -Path $child
        }
        Assert-RigOffline $VM $child
        if ((Get-VHD -Path $child).ParentPath -ne $parent) { throw 'New child has an unexpected parent.' }
        if ($Operation -eq 'Restore' -and $job.Generation -ne 'legacy') {
            $tempCred = Get-RigPath "$Credential.disk-restore"
            [IO.File]::Copy($savedCred,$tempCred,$true)
            [IO.File]::Replace($tempCred,$Credential,[NullString]::Value)
        }
        Write-RigJson $statePath @{VMId=[string]$id;Lineage=$job.Lineage;Child=$child;Parent=$parent}
        if ([IO.File]::Exists($old)) {
            if ($old -eq $parent -or [IO.Path]::GetExtension($old) -ne '.vhdx' -or
                [string](Get-VHD -Path $old).DiskIdentifier -ne $job.OldDiskId) { throw 'Refusing to remove an unexpected old disk.' }
            [IO.File]::Delete($old)
        }
        if ($LatestOnly -and $Operation -eq 'Save') {
            $expected = @($scope.Generations | Where-Object { $_ -ne $folder })
            $actual = @(Get-RigGenerations $vault | Where-Object FullName -ne $folder | ForEach-Object FullName)
            Assert-RigUnchanged $expected $actual 'The baseline cleanup list'
            $currentLegacy = if ($LegacyDisk -and [IO.File]::Exists((Get-RigPath $LegacyDisk))) { [string](Get-VHD -Path $LegacyDisk).DiskIdentifier }
            Assert-RigUnchanged $scope.LegacyId $currentLegacy 'The legacy disk'
            if ($currentLegacy -and $currentLegacy -eq $job.Lineage) {
                Assert-RigPrivate $id @($LegacyDisk)
                (Get-Item -LiteralPath $LegacyDisk).IsReadOnly = $false
                [IO.File]::Delete($LegacyDisk)
            }
            foreach ($previous in $expected) {
                $oldManifest = Read-RigJson (Join-Path $previous 'manifest.json')
                if ($oldManifest.VMId -ne [string]$id) { throw 'Unexpected VM in baseline directory.' }
                $oldParent = Get-RigPath (Join-Path $previous 'disk.vhdx')
                Assert-RigPrivate $id @($oldParent)
                if ([IO.File]::Exists($oldParent)) { (Get-Item -LiteralPath $oldParent).IsReadOnly = $false }
                foreach ($leaf in 'disk.vhdx','tester.xml','manifest.json') { [IO.File]::Delete((Get-RigPath (Join-Path $previous $leaf))) }
                [IO.Directory]::Delete($previous)
            }
        }
        [IO.File]::Delete($journal)
        "$Operation complete. Baseline: $parent. Working disk: $child"
        if ($AfterSwitch) { & $AfterSwitch $VM }
    } catch {
        # Before the switch, a rejected restore (e.g. a bad checksum) leaves the original disk usable.
        # After the switch, keep the journal and the old disk until the matching credential is installed.
        if ($Operation -eq 'Restore' -and $old -and $child -and [IO.File]::Exists($journal) -and
            (Get-RigDrive (Get-VM -Id $id)).Path -eq $old) {
            Assert-RigPrivate $id @($child)
            [IO.File]::Delete($child)
            [IO.File]::Delete($journal)
        }
        throw
    } finally { $lock.Dispose() }
}
