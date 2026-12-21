# Build an Ubuntu Hyper-V rig, preview the build, or inspect an existing VM.
# Keep the options visible to PowerShell tab completion. Validate build and
# inspection settings together after handling help.
param(
    [string]$Iso,
    [string]$Name,
    [string]$Root,
    [string]$WslDistro,
    [string]$Gpu,
    $Cores,
    $MemoryGiB,
    $DiskGiB,
    [switch]$CheckOnly,
    [switch]$DryRun,
    [switch]$WaitForSteam,
    $TimeoutMinutes,
    [switch]$ShowInfo,
    [switch]$NonInteractive,
    [Alias('?')][switch]$Help
)
$ErrorActionPreference = 'Stop'

function Show-Usage {
    @'
Usage (within Powershell)
  .\linux\hyper-v\build-vm.ps1 -Iso <path> [build options]
  .\linux\hyper-v\build-vm.ps1 -Iso <path> -WaitForSteam [-TimeoutMinutes <minutes>]
  .\linux\hyper-v\build-vm.ps1 -Iso <path> -DryRun [build options]
  .\linux\hyper-v\build-vm.ps1 -Iso <path> -CheckOnly [-Gpu <name>] [-WslDistro <name>]
  .\linux\hyper-v\build-vm.ps1 -ShowInfo [-Name <name>] [-Root <directory>]
  .\linux\hyper-v\build-vm.ps1 -Help

  From Command Prompt, use powershell.exe -NoProfile -File .\linux\hyper-v\build-vm.ps1 -Help

Modes
  Build       Creates and starts a Generation 2 VM on the fixed rig NAT with a
              25% GPU partition. Prints the VM settings and paths. Ubuntu installs
              Steam, GE-Proton, GPU support and Keel prerequisites on first boot.
  -DryRun     Checks the ISO, switch, VM name and destination. Prints the planned
              settings, steps and paths. Exits before starting WSL or creating files.
              Can preview a build that includes -WaitForSteam.
  -CheckOnly  Verifies the ISO, switch, host GPU, driver libraries and WSL media
              tools. Can run while the rig already exists.
  -ShowInfo   Reads a registered VM's settings and file paths, even while powered
              off. Takes only -Name and -Root. No ISO is required.
  -Help       Prints this guide. You can also use -?, --help, /? or no arguments.

Options
  -NonInteractive      Skip build confirmation. Supply after the script path.
                       Previews, checks, and inspection never create a VM.
  -Iso <path>          Ubuntu 26.04.1 Desktop amd64 ISO. Required for Build,
                       -DryRun and -CheckOnly. May be the first positional argument.
                       Quote paths that contain spaces.
  -Name <name>         VM name. Default is RatsLinuxRig. Use 1 to 63 letters,
                       digits, hyphens or underscores, starting with a letter or digit.
  -Root <directory>    Parent of the VM's build directory. New builds default to
                       "$env:USERPROFILE\RatsLinuxRig". For -ShowInfo, the registered
                       configuration directory is used. Pass the original build root
                       if you moved the Hyper-V configuration separately.
  -WslDistro <name>    WSL2 distribution used to prepare media. Default is Ubuntu.
  -Gpu <name>          Match part of one partitionable NVIDIA or AMD adapter name.
                       Omit to auto-select a single match. Older Hyper-V modules
                       require a single partitionable adapter on the host.
  -Cores <count>       Virtual CPUs, 2 to 64. Default is 6.
  -MemoryGiB <count>   Static RAM in GiB, 8 to 128. Default is 16.
  -DiskGiB <count>     Dynamic VHDX capacity in GiB, 64 to 1024. Default is 100.
                       Supply whole numbers for CPU, RAM and disk (for example, -MemoryGiB 16).
  -WaitForSteam        After starting the VM, report progress through Ubuntu setup,
                       Steam startup/update and the visible Steam sign-in window.
  -TimeoutMinutes <n>  Maximum wait after VM start, 1 to 1440 minutes (default 120).
                       To resume monitoring an existing build, use wait-steam.ps1.

Examples
  $iso = Join-Path $env:USERPROFILE 'Downloads\ubuntu-26.04.1-desktop-amd64.iso'
  .\linux\hyper-v\build-vm.ps1 -Iso $iso -WaitForSteam
  .\linux\hyper-v\build-vm.ps1 -Iso $iso -Name UbuntuTest -DryRun
  .\linux\hyper-v\build-vm.ps1 -Iso $iso -CheckOnly -Gpu 'NVIDIA'
  .\linux\hyper-v\build-vm.ps1 $iso -Name UbuntuTest -Root "$env:USERPROFILE\VM Builds" -Cores 8 -MemoryGiB 24 -DiskGiB 150
  .\linux\hyper-v\build-vm.ps1 -ShowInfo -Name UbuntuTest

Host requirements
  Windows 10 or 11 Pro with Hyper-V and the SeaPowerTestRig switch, a partitionable
  NVIDIA or AMD GPU with matching Windows and WSL driver libraries, and an Ubuntu
  WSL2 distro with xorriso, openssl and openssh-client. Install Windows OpenSSH
  Client for guest access. Run as an administrator or a Hyper-V Administrators
  member. See docs/linux-vm.md for setup and VMConnect.
'@
}

$modeCount = $PSBoundParameters.Count - [int]$PSBoundParameters.ContainsKey('NonInteractive')
if ($Help -or ($args.Count -eq 0 -and ($PSBoundParameters.Count -eq 0 -or
    ($modeCount -eq 1 -and $Iso -in '--help','/?')))) {
    Show-Usage
    exit 0
}

if ($WaitForSteam) { $buildTimer = [Diagnostics.Stopwatch]::StartNew() }
try {
    if (@($PSBoundParameters.BoundPositionally | Where-Object { $_ -ne 'Iso' }).Count) {
        throw 'Only the ISO path can be positional. Use named options for the other settings.'
    }
    # Bind in script scope so the validated values are available to the build.
    . {
        [CmdletBinding(DefaultParameterSetName = 'Build', PositionalBinding = $false)]
        param(
            [Parameter(Position=0, ParameterSetName='Build')][string]$Iso,
            [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}$')][string]$Name = 'RatsLinuxRig',
            [ValidateNotNullOrEmpty()][string]$Root = (Join-Path $env:USERPROFILE 'RatsLinuxRig'),
            [Parameter(ParameterSetName='Build')][ValidateNotNullOrEmpty()][string]$WslDistro = 'Ubuntu',
            [Parameter(ParameterSetName='Build')][string]$Gpu,
            [Parameter(ParameterSetName='Build')][ValidateRange(2,64)][int]$Cores = 6,
            [Parameter(ParameterSetName='Build')][ValidateRange(8,128)][int]$MemoryGiB = 16,
            [Parameter(ParameterSetName='Build')][ValidateRange(64,1024)][int]$DiskGiB = 100,
            [Parameter(ParameterSetName='Build')][switch]$CheckOnly,
            [Parameter(ParameterSetName='Build')][switch]$DryRun,
            [Parameter(ParameterSetName='Build')][switch]$WaitForSteam,
            [Parameter(ParameterSetName='Build')][ValidateRange(1,1440)][int]$TimeoutMinutes = 120,
            [switch]$NonInteractive,
            [Parameter(ParameterSetName='Inspect')][switch]$ShowInfo
        )
        $hasExplicitRoot = $PSBoundParameters.ContainsKey('Root')
        if (!$ShowInfo -and [string]::IsNullOrWhiteSpace($Iso)) {
            throw 'Specify the Ubuntu ISO with -Iso, or use -ShowInfo for an existing VM.'
        }
        if ($DryRun -and $CheckOnly) { throw 'Choose either -DryRun or -CheckOnly.' }
        if ($WaitForSteam -and $CheckOnly) { throw '-CheckOnly checks host prerequisites before a build. Use -WaitForSteam with a build or -DryRun.' }
        if ($PSBoundParameters.ContainsKey('TimeoutMinutes') -and !$WaitForSteam) { throw '-TimeoutMinutes requires -WaitForSteam.' }
        if ($WaitForSteam -and !$DryRun) { $null = Get-Command ssh.exe -CommandType Application -ErrorAction Stop }
    } @PSBoundParameters @args
    if (!$ShowInfo -or $hasExplicitRoot) {
        $provider = $null
        $driveInfo = $null
        $Root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Root, [ref]$provider, [ref]$driveInfo)
        if ($provider.Name -ne 'FileSystem') { throw 'The build root must be a Windows filesystem directory.' }
        $dir = Join-Path $Root $Name
    }
    if (!$ShowInfo) {
        $media = Get-Item -LiteralPath $Iso
        if ($media -isnot [IO.FileInfo]) { throw "Expected an Ubuntu ISO file at $Iso." }
        $isoPath = $media.FullName
    }
} catch {
    Write-Error "Invalid build input. $($_.Exception.Message)" -ErrorAction Continue
    Show-Usage
    exit 1
}

function Write-RigPaths($Paths, [switch]$CheckFiles) {
    foreach ($entry in $Paths.GetEnumerator()) {
        $status = if ($CheckFiles -and !(Test-Path -LiteralPath $entry.Value)) { ' (missing)' }
        '{0}: {1}{2}' -f $entry.Key, $entry.Value, $status
    }
    'Ubuntu provisioning directory: /opt/rats'
    'Ubuntu Steam directory: /home/tester/.steam/debian-installation'
    'Default Sea Power directory: /home/tester/.steam/debian-installation/steamapps/common/Sea Power'
    'Default Workshop directory: /home/tester/.steam/debian-installation/steamapps/workshop/content/1286220'
    'Keel installation log: /home/tester/.local/share/rats/keel-install.log'
}

function Write-RigSummary($VM, $Paths) {
    "VM: $($VM.Name) ($($VM.Id))"
    "State: $($VM.State)"
    Write-RigPaths $Paths -CheckFiles
    $copyRoot = Join-Path $Paths['Build root (-Root)'] "clean\$($VM.Id)"
    "Clean copies for this VM: $copyRoot"
    $pending = $Paths['Guest credentials'] + '.pending'
    if (Test-Path -LiteralPath $pending) { "Pending password change: $pending" }
    if (Test-Path -LiteralPath $Paths['Build information'] -PathType Leaf) {
        try {
            $info = Get-Content -LiteralPath $Paths['Build information'] -Raw -Encoding UTF8 | ConvertFrom-Json
            "Source Ubuntu ISO: $($info.SourceIso)"
            "Build WSL distribution: $($info.WslDistro)"
            "GPU at build time: $($info.Gpu), driver $($info.DriverVersion)"
            "WSL driver directory at build time: $($info.WslDriverDirectory)"
        } catch { Write-Warning "Could not read build information: $_" }
    } else { 'Source ISO and build-time GPU details were not recorded in this directory.' }
    "Generation: $($VM.Generation)"
    "Virtual CPUs: $($VM.ProcessorCount)"
    "Startup RAM: $($VM.MemoryStartup / 1GB) GiB (dynamic memory: $($VM.DynamicMemoryEnabled))"
    "VM configuration directory: $($VM.ConfigurationLocation)"
    $config = Join-Path $VM.ConfigurationLocation "Virtual Machines\$($VM.Id).vmcx"
    if (Test-Path -LiteralPath $config) { "VM configuration file: $config" }
    "Checkpoint directory: $($VM.SnapshotFileLocation)"
    "Smart paging directory: $($VM.SmartPagingFilePath)"
    foreach ($drive in Get-VMHardDiskDrive -VM $VM) {
        "Attached hard disk: $($drive.Path)"
        if ($drive.Path) {
            try {
                $vhd = Get-VHD -Path $drive.Path
                if ($vhd.ParentPath) { "Clean baseline: $($vhd.ParentPath)" }
                "Disk capacity: $($vhd.Size / 1GB) GiB ($($vhd.VhdType))"
            } catch { Write-Warning "Could not read disk capacity for $($drive.Path): $_" }
        }
    }
    foreach ($dvd in Get-VMDvdDrive -VM $VM) {
        if ($dvd.Path) { "Attached DVD: $($dvd.Path)" } else { 'DVD drive: empty' }
    }
    "Secure Boot: $((Get-VMFirmware -VM $VM).SecureBoot)"
    $video = Get-VMVideo -VM $VM
    "Basic Session video: $($video.HorizontalResolution) x $($video.VerticalResolution) ($($video.ResolutionType))"
    foreach ($nic in Get-VMNetworkAdapter -VM $VM) {
        $acls = @(Get-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $nic)
        "Network adapter: $($nic.Name), switch '$($nic.SwitchName)', $($acls.Count) extended ACL rules"
    }
    $adapters = @(Get-VMGpuPartitionAdapter -VMName $VM.Name)
    "GPU partition adapters: $($adapters.Count)"
    foreach ($adapter in $adapters) {
        "Partition VRAM limits (Hyper-V units): min $($adapter.MinPartitionVRAM), optimal $($adapter.OptimalPartitionVRAM), max $($adapter.MaxPartitionVRAM)"
        if ($adapter.InstancePath) { "GPU instance path: $($adapter.InstancePath)" }
    }
}

if ($ShowInfo) {
    $vm = Get-VM -Name $Name
    if (@($vm).Count -ne 1) { throw "Expected exactly one registered VM named '$Name'." }
    if (!$hasExplicitRoot) {
        $dir = $vm.ConfigurationLocation
        $Root = Split-Path -Parent $dir
    }
}
$paths = [ordered]@{
    'Build root (-Root)' = $Root
    'Build directory' = $dir
    'Build information' = Join-Path $dir 'build-info.json'
    'Build virtual disk' = Join-Path $dir 'system.vhdx'
    'Generated installer ISO' = Join-Path $dir 'installer.iso'
    'Guest credentials' = Join-Path $dir 'tester.xml'
    'SSH private key' = Join-Path $dir 'tester_key'
    'SSH public key' = Join-Path $dir 'tester_key.pub'
    'SSH known hosts' = Join-Path $dir 'known_hosts'
}
if ($ShowInfo) {
    Write-RigSummary $vm $paths
    return
}

. "$PSScriptRoot\..\..\hyper-v\interaction.ps1"
function Assert-UbuntuMedia {
    if ((Get-FileHash -LiteralPath $isoPath).Hash -ne '601e30fbf5d97759367c632e2c33630665039b7e2158fd068403da3ccf1bda1f') {
        throw 'Expected the Canonical Ubuntu 26.04.1 Desktop amd64 ISO. Check the release SHA256SUMS.'
    }
}
$mediaState = Get-RigFileState $isoPath
$switchName = 'SeaPowerTestRig'
. "$PSScriptRoot\..\..\hyper-v\rig-network.ps1"
$network = Get-RigNetwork
$share = 0.25
if (!$CheckOnly) {
    if (Test-Path -LiteralPath $Root -PathType Leaf) { throw "The build root must be a directory: $Root" }
    if ((Get-VM | Where-Object Name -eq $Name) -or (Test-Path -LiteralPath $dir)) {
        throw "VM or build directory already exists: $Name, $dir. Choose a new name for a build. To inspect a registered rig, run .\linux\hyper-v\build-vm.ps1 -ShowInfo -Name $Name."
    }
    if ($DryRun) { Assert-UbuntuMedia }
    if ($DryRun) { "Dry run for $Name" } else { "Build plan for $Name" }
    "Guest: Ubuntu 26.04.1 Desktop amd64, Generation 2, Secure Boot off, Basic Session 1920 x 1080"
    "Virtual CPUs: $Cores"
    "Static RAM: $MemoryGiB GiB"
    "Dynamic VHDX capacity: $DiskGiB GiB"
    "Virtual switch: $switchName (private LAN restricted, SSH from the host gateway)"
    $selection = if ($Gpu) { "matching '$Gpu'" } else { 'selected automatically' }
    "GPU: partitionable NVIDIA or AMD adapter $selection, $($share * 100)% share"
    "WSL distribution for media preparation: $WslDistro"
    "Source Ubuntu ISO: $isoPath"
    'Build steps: check the GPU and WSL tools, generate tester credentials and installation media, create the VM, and start Ubuntu installation.'
    'On first boot, Ubuntu installs Steam, GE-Proton, the GPU drivers and the Keel prerequisites, then reboots.'
    if ($DryRun) {
        if ($WaitForSteam) { "Would monitor Ubuntu and Steam for up to $TimeoutMinutes minutes after starting the VM." }
        Write-RigPaths $paths
        return
    }
    "Build directory: $dir"
}
if ($CheckOnly) { Assert-UbuntuMedia }
$query = Get-Command Get-VMHostPartitionableGpu,Get-VMPartitionableGpu -ErrorAction SilentlyContinue | Select-Object -First 1
if (!$query) { throw 'Hyper-V GPU partition discovery is unavailable.' }
$cards = @(& $query)
$canSelect = (Get-Command Add-VMGpuPartitionAdapter).Parameters.ContainsKey('InstancePath')
if (!$canSelect -and $cards.Count -gt 1) { throw 'This host cannot select among multiple partitionable GPUs.' }
$drivers = Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'"
$matchesGpu = @(foreach ($card in $cards) {
    $id = (($card.Name -replace '^\\\\\?\\','') -split '#',4)[0..2] -join '\'
    foreach ($d in $drivers | Where-Object { $_.DeviceID -eq $id -and $_.DeviceName -like "*$Gpu*" }) {
        if ($id -match 'VEN_(10DE|1002)') {
            [pscustomobject]@{ Card=$card; Driver=$d; Vendor=$(if ($Matches[1] -eq '10DE') {'NVIDIA'} else {'AMD'}) }
        }
    }
})
if ($matchesGpu.Count -ne 1) { throw 'Select one partitionable NVIDIA or AMD display adapter with -Gpu.' }
$selected = $matchesGpu[0]
$infKey = "HKLM:\DRIVERS\DriverDatabase\DriverInfFiles\$($selected.Driver.InfName)"
$folder = (Get-ItemProperty -LiteralPath $infKey -Name Active).Active
if (!$folder -or $folder -ne [IO.Path]::GetFileName($folder)) { throw 'Invalid active DriverStore package name.' }
if (!$CheckOnly) {
    $waitPlan = if ($WaitForSteam) { "Monitor Steam for up to $TimeoutMinutes minutes." } else { 'Return after starting installation.' }
    Confirm-RigAction "Create and start $Name in $dir from $isoPath with Secure Boot off. Allocate $Cores CPUs, $MemoryGiB GiB RAM, a $DiskGiB GiB disk, and 25% of $($selected.Driver.DeviceName). Use $switchName with LAN restrictions and host SSH. Generate installer media, password, and SSH keys using $WslDistro. Install Steam, GE-Proton, GPU support, and Keel prerequisites. Reboot automatically. Failed builds can leave files and a VM. $waitPlan" -NonInteractive:$NonInteractive
    Assert-UbuntuMedia
}
& wsl.exe -d $WslDistro --exec xorriso -version | Out-Null
if ($LASTEXITCODE) { throw "Install xorriso in the $WslDistro WSL distro." }
$umd = if ($selected.Vendor -eq 'NVIDIA') {'libnvwgf2umx.so'} else {'amdxc64.so'}
foreach ($file in "/usr/lib/wsl/drivers/$folder/$umd",'/usr/lib/wsl/lib/libdxcore.so','/usr/lib/wsl/lib/libd3d12.so','/usr/lib/wsl/lib/libd3d12core.so') {
    & wsl.exe -d $WslDistro --exec test -r $file
    if ($LASTEXITCODE) { throw "Missing host graphics library $file. Check the selected Windows driver and WSL version." }
}
"Verified ISO and selected $($selected.Driver.DeviceName), driver $($selected.Driver.DriverVersion), $folder"
if ($CheckOnly) { return }
Assert-RigUnchanged $mediaState (Get-RigFileState $isoPath) 'The Ubuntu ISO'
Assert-RigUnchanged $network (Get-RigNetwork) 'The build network'
$currentGpu = @(& $query | Where-Object Name -eq $selected.Card.Name)
if ($currentGpu.Count -ne 1 -or (Get-ItemProperty -LiteralPath $infKey -Name Active).Active -ne $folder) {
    throw 'The selected GPU or driver changed. Review the build settings.'
}
if ((Get-VM | Where-Object Name -eq $Name) -or (Test-Path -LiteralPath $dir)) {
    throw 'The VM or build directory appeared during validation. Review the destination.'
}
[IO.Directory]::CreateDirectory($Root) | Out-Null
$null = New-Item -ItemType Directory -Path $dir
$buildInfo = [ordered]@{
    SourceIso = $isoPath
    WslDistro = $WslDistro
    Gpu = $selected.Driver.DeviceName
    DriverVersion = $selected.Driver.DriverVersion
    WslDriverDirectory = "/usr/lib/wsl/drivers/$folder"
}
$buildInfo | ConvertTo-Json | Set-Content -LiteralPath $paths['Build information'] -Encoding UTF8
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$bytes = New-Object byte[] 24
try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
$password = [Convert]::ToBase64String($bytes)
$credential = [pscredential]::new('tester',(ConvertTo-SecureString $password -AsPlainText -Force))
$credential | Export-Clixml -LiteralPath $paths['Guest credentials']
$scriptPath = (& wsl.exe -d $WslDistro --exec wslpath -u "$PSScriptRoot\prepare-media.sh").Trim()
if ($LASTEXITCODE) { throw 'Could not translate media builder path for WSL.' }
$vm = New-VM -Name $Name -Generation 2 -MemoryStartupBytes ($MemoryGiB * 1GB) -Path $Root -NewVHDPath $paths['Build virtual disk'] -NewVHDSizeBytes ($DiskGiB * 1GB) -SwitchName $switchName
$buildInfo['VMId'] = $vm.Id.ToString()
$buildInfo | ConvertTo-Json | Set-Content -LiteralPath $paths['Build information'] -Encoding UTF8
$address = Reserve-RigGuestAddress (Get-VMNetworkAdapter -VM $vm) $network 11
$password | & wsl.exe -d $WslDistro --exec bash $scriptPath $isoPath $dir $folder $selected.Vendor $address $network.Gateway ($network.DnsServers -join ',')
$password = $null
if ($LASTEXITCODE) { throw "Media preparation failed. Inspect $dir before retrying." }
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
& icacls.exe $paths['SSH private key'] /inheritance:r /grant:r "*${sid}:(F)" | Out-Null
if ($LASTEXITCODE) { throw 'Could not restrict the SSH private key to the build user.' }
Set-VM -VM $vm -ProcessorCount $Cores -StaticMemory -AutomaticCheckpointsEnabled $false -CheckpointType Disabled -AutomaticStartAction Nothing -AutomaticStopAction ShutDown -GuestControlledCacheTypes $true -LowMemoryMappedIoSpace 1GB -HighMemoryMappedIoSpace 32GB
$dvd = Add-VMDvdDrive -VM $vm -Path $paths['Generated installer ISO'] -Passthru
$disk = Get-VMHardDiskDrive -VM $vm
# The empty disk falls through to the DVD. After install, EFI boots the disk.
Set-VMFirmware -VM $vm -EnableSecureBoot Off -BootOrder $disk,$dvd
Set-VMVideo -VM $vm -ResolutionType Single -HorizontalResolution 1920 -VerticalResolution 1080
$null = Get-RigTarget $Name $vm.Id
$gpuArgs = @{VMName=$Name}
if ($canSelect) { $gpuArgs.InstancePath = $selected.Card.Name }
Add-VMGpuPartitionAdapter @gpuArgs
$limits = @{}
foreach ($resource in 'VRAM','Compute','Decode','Encode') {
    $limit = [uint64]([Math]::Min([double]$selected.Card."MaxPartition$resource",1000000000) * $share)
    $limits["MaxPartition$resource"] = $limit
    $limits["OptimalPartition$resource"] = $limit
    $limits["MinPartition$resource"] = [uint64]($limit * 0.8)
}
Set-VMGpuPartitionAdapter -VMName $Name @limits
& "$PSScriptRoot\..\..\windows\network-rules.ps1" -Name $Name -AllowHostSsh -NonInteractive -ExpectedVMId $vm.Id | Out-Null
Start-VM -VM $vm
"Setup summary for $Name"
try { Write-RigSummary (Get-VM -Id $vm.Id) $paths }
catch { Write-Warning "Ubuntu installation started, but some VM settings could not be read. $($_.Exception.Message)" }
"Ubuntu installation started. Open vmconnect.exe localhost $Name to watch. See docs/linux-vm.md for readiness checks."
"Show settings and paths later: .\linux\hyper-v\build-vm.ps1 -ShowInfo -Name $Name"
if ($WaitForSteam) {
    'Host build took {0:hh\:mm\:ss}. Monitoring Ubuntu and Steam from VM startup.' -f $buildTimer.Elapsed
    & "$PSScriptRoot\wait-steam.ps1" -Name $Name -Root $Root -TimeoutMinutes $TimeoutMinutes -NonInteractive -ExpectedVMId $vm.Id
    'Total build time through Steam sign-in: {0:hh\:mm\:ss}' -f $buildTimer.Elapsed
}
