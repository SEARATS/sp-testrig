# GPU sharing (GPU-P) for the Test Rig VM: gives it a slice of this PC's graphics card plus the host's driver files.
#   powershell -ExecutionPolicy Bypass -File windows\gpu-setup.ps1              first time (the VM is shut down and started)
#   powershell -ExecutionPolicy Bypass -File windows\gpu-setup.ps1 -DriverOnly  after every graphics driver update on this PC
#   powershell -ExecutionPolicy Bypass -File windows\gpu-setup.ps1 -CheckOnly   check the host GPU before building a VM
# -NonInteractive skips confirmation. Both install modes force a restart. -CheckOnly never changes the VM.
# The VM must carry the SAME driver version as the host, so run -DriverOnly after each host driver update.
[CmdletBinding()]
param(
    [string]$Name = 'RatsTestRig',
    [string]$Root = (Join-Path $HOME 'RatsTestRig'),
    # Fraction of the host GPU allocated to the VM. Start at 0.25 and keep the share between 0.2 and 0.35.
    [ValidateRange(0.0, 1.0)][double]$Share = 0.25,
    # part of the card's name when the PC has more than one (e.g. 'NVIDIA', 'Radeon')
    [string]$Gpu = '',
    [switch]$DriverOnly,
    [switch]$CheckOnly,
    [switch]$NonInteractive,
    [guid]$ExpectedVMId,
    [string]$ExpectedGpu,
    [switch]$SelectOnly
)
$ErrorActionPreference = 'Stop'

. "$PSScriptRoot\..\hyper-v\interaction.ps1"
if (!$CheckOnly -and !$SelectOnly) { $vm = Get-RigTarget $Name $ExpectedVMId }
$query = Get-Command Get-VMHostPartitionableGpu, Get-VMPartitionableGpu -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $query) { throw 'This Hyper-V PowerShell module does not provide a GPU partition discovery command.' }
$hostGpus = @(& $query)
if (-not $hostGpus.Count) { throw "Hyper-V lists no partitionable GPU ($($query.Name))." }
$canSelectGpu = (Get-Command Add-VMGpuPartitionAdapter).Parameters.ContainsKey('InstancePath')
if (-not $canSelectGpu -and $hostGpus.Count -gt 1) {
    throw 'This Hyper-V module cannot select a specific GPU with -InstancePath. The rig requires a single partitionable GPU on this host.'
}

$adapter = if (!$CheckOnly -and (!$SelectOnly -or $ExpectedVMId)) { Get-VMGpuPartitionAdapter -VMName $Name }
if ($adapter -and $adapter.InstancePath) {
    $hostGpus = @($hostGpus | Where-Object Name -eq $adapter.InstancePath)
    if (-not $hostGpus.Count) { throw "The GPU already assigned to $Name is no longer listed by Hyper-V." }
} elseif ($adapter -and $hostGpus.Count -gt 1) {
    throw "Hyper-V does not report which GPU is assigned to $Name, so the matching driver cannot be selected."
}
if ($DriverOnly -and -not $adapter) { throw "No GPU partition adapter is attached to $Name. Run gpu-setup.ps1 without -DriverOnly first." }

# Hyper-V reports a device interface path; Win32_PnPSignedDriver uses the corresponding PnP instance ID.
$displayDrivers = @(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'")
foreach ($candidate in $hostGpus) {
    $deviceId = (($candidate.Name -replace '^\\\\\?\\', '') -split '#', 4)[0..2] -join '\'
    $gpuDrv = $displayDrivers | Where-Object { $_.DeviceID -eq $deviceId -and $_.DeviceName -like "*$Gpu*" } | Select-Object -First 1
    if ($gpuDrv) { break }
}
if (-not $gpuDrv) { throw 'No signed display driver matches the Hyper-V GPU and the optional -Gpu filter.' }
$selection = "$($candidate.Name)|$($gpuDrv.DriverVersion)"
if ($ExpectedGpu -and $selection -ne $ExpectedGpu) { throw 'The selected GPU or driver changed. Review GPU setup.' }
if ($SelectOnly) { return [pscustomobject]@{Name=$gpuDrv.DeviceName; Version=$gpuDrv.DriverVersion; Selection=$selection} }
if (!$CheckOnly) {
    $action = if ($DriverOnly) { 'Keep the current partition.' } else { "Force a stop if needed, set the GPU share to $Share, and start the VM." }
    $adapterId = [string]$adapter.Id
    Confirm-RigAction "Configure $Name ($($vm.Id)) with $($gpuDrv.DeviceName) $($gpuDrv.DriverVersion). $action Copy host driver files and force a restart. Unsaved work may be lost." -NonInteractive:$NonInteractive
}
"Host driver: $($gpuDrv.DeviceName) $($gpuDrv.DriverVersion) ($($query.Name))"

# DriverStore packages are copied as a unit. The guest manages its own published INF and WSL driver files.
$files = @(Get-CimInstance Win32_PnPSignedDriverCIMDataFile |
    Where-Object { $_.Antecedent.DeviceID -eq $gpuDrv.DeviceID } | ForEach-Object { $_.Dependent.Name })
$repo = "$env:windir\System32\DriverStore\FileRepository\"
$folders = @($files | Where-Object { $_ -like "$repo*" } |
    ForEach-Object { ($_.Substring($repo.Length) -split '\\')[0] } | Sort-Object -Unique)
if (-not $folders.Count) { throw "The DriverStore package for $($gpuDrv.DeviceName) could not be found." }
if ($CheckOnly) { return }
$loose = @($files | Where-Object {
    $_ -like "$env:windir\System32\*" -or $_ -like "$env:windir\SysWOW64\*"
} | Where-Object { $_ -notlike "$repo*" -and $_ -notlike "$env:windir\System32\lxss\*" })
$cred = Import-Clixml -LiteralPath (Join-Path $Root "$Name-credential.xml")
$vm = Get-RigTarget $Name $vm.Id
Assert-RigUnchanged $adapterId ([string](Get-VMGpuPartitionAdapter -VMName $Name).Id) 'The GPU adapter'
$null = & $PSCommandPath -SelectOnly -Gpu $Gpu -Name $Name -ExpectedGpu $selection -NonInteractive -ExpectedVMId $vm.Id

if (-not $DriverOnly) {
    if ($vm.State -ne 'Off') { Stop-VM -VM $vm -Force }
    if (-not $adapter) {
        $adapterParams = @{ VMName = $Name }
        if ($canSelectGpu) { $adapterParams.InstancePath = $candidate.Name }
        Add-VMGpuPartitionAdapter @adapterParams
    }
    # each value as a part of what the card offers, so the same share works on any card
    $p = @{}
    foreach ($k in 'VRAM', 'Encode', 'Decode', 'Compute') {
        # Some drivers report "no limit" as UInt64 max. Cap it at the normal partition scale before multiplying.
        $max = [math]::Min([double]$candidate."MaxPartition$k", 1000000000)
        $p["MaxPartition$k"] = [uint64]($max * $Share)
        $p["OptimalPartition$k"] = [uint64]($max * $Share)
        $p["MinPartition$k"] = [uint64]($max * $Share * 0.8)
    }
    Set-VMGpuPartitionAdapter -VMName $Name @p
    Set-VM -Name $Name -GuestControlledCacheTypes $true -LowMemoryMappedIoSpace 1GB -HighMemoryMappedIoSpace 32GB
    Start-VM -VM (Get-RigTarget $Name $vm.Id)
}

$s = $null
foreach ($i in 1..40) {
    try {
        $s = New-PSSession -VMId $vm.Id -Credential $cred
        break
    } catch {
        $lastError = $_.Exception.Message
        Start-Sleep -Seconds 5
    }
}
if (-not $s) { throw "PowerShell Direct could not connect to $Name. $lastError" }

try {
    $guestWindows = Invoke-Command -Session $s { $env:windir }
    $guestRepo = [IO.Path]::Combine($guestWindows, 'System32\HostDriverStore\FileRepository')
    Invoke-Command -Session $s { param($path) New-Item -ItemType Directory -Force $path | Out-Null } -ArgumentList $guestRepo
    foreach ($f in $folders) {
        "Copy driver folder $f"
        Copy-Item -ToSession $s -LiteralPath (Join-Path $repo $f) -Destination $guestRepo -Recurse -Force
    }
    foreach ($f in $loose) {
        $destination = [IO.Path]::Combine($guestWindows, $f.Substring($env:windir.Length + 1))
        Invoke-Command -Session $s { param($dir) New-Item -ItemType Directory -Force $dir | Out-Null } -ArgumentList ([IO.Path]::GetDirectoryName($destination))
        Copy-Item -ToSession $s -LiteralPath $f -Destination $destination -Force
    }
    "Copied $($folders.Count) driver folder(s) and $($loose.Count) other file(s)"
} finally {
    Remove-PSSession $s
}
Restart-VM -VM (Get-RigTarget $Name $vm.Id) -Force
"VM restarted. Check: powershell -File windows\vm-run.ps1 -Command 'Get-CimInstance Win32_VideoController | Select Name, Status'"
