# The whole Windows rig in one go: checks, VM, Windows install, graphics card, Steam, then opens the VM's window.
#   powershell -ExecutionPolicy Bypass -File windows\setup.ps1 -Iso C:\path\to\Win11.iso
# Takes about an hour, most of it Windows installing itself; you can use your PC meanwhile.
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
. "$PSScriptRoot\..\hyper-v\interaction.ps1"

function Show-Usage {
    @'
Usage
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\setup.ps1 -Iso <path> [options]

Builds a Windows 11 Pro Hyper-V VM, waits for Windows, configures GPU sharing,
installs Steam and the Visual C++ runtime, then opens VMConnect. Allow about an hour.

Required
  -Iso <path>        English x64 Windows 11 ISO containing Windows 11 Pro.
                     The ISO can also be the first argument. Quote paths with spaces.

Options
  -Name <name>       VM name. Default: RatsTestRig.
  -Root <directory>  Location for the VM and its files. Default: ~\RatsTestRig.
  -Cores <count>     Virtual CPUs. Default: 6. Minimum: 2.
  -Memory <size>     VM RAM. Default: 12GB. Minimum: 8GB.
  -Disk <size>       Virtual disk capacity. Default: 150GB. Minimum: 100GB.
                     Memory and disk accept GB, MB, or a size in bytes.
  -Switch <name>     Existing Hyper-V virtual switch. Default: "SeaPowerTestRig" (fixed NAT).
  -Share <fraction>  GPU partition share, from 0 to 1. Default: 0.25.
  -Gpu <name>        Match part of a partitionable host GPU's name.
                      Defaults to the first GPU with a matching host driver.
  -Dev               Also install Git, Python, and the .NET 8 SDK in the guest.
  -PromptForPassword Ask for and confirm a password for the guest tester account.
                     By default, setup generates a random password.
  -AllowLan          Skip the default Hyper-V rules that restrict LAN access.
  -KeepFailedVM      Keep a failed VM and its files for inspection or manual setup.
                      By default, setup removes them on a provisioning failure.
  -NonInteractive    Skip confirmation and VMConnect. Cannot use -PromptForPassword.
                     Place after the script path. The host flag alone is insufficient.
  -DryRun            Validate build inputs and print the plan without changing the host
                      or creating a VM.
  -Help, -?, --help, /?
                     Show this usage without starting setup.

Examples
  .\windows\setup.ps1 -Iso "D:\ISO\Windows 11.iso"
  .\windows\setup.ps1 -Iso D:\ISO\Win11.iso -Name "Sea Power Rig" -Memory 10GB -Disk 100GB -Cores 4 -Dev
  .\windows\setup.ps1 -Iso D:\ISO\Win11.iso -Gpu NVIDIA -KeepFailedVM
  .\windows\setup.ps1 -Iso D:\ISO\Win11.iso -PromptForPassword
  .\windows\setup.ps1 -Iso D:\ISO\Win11.iso -Dev -DryRun

Host requirements
  Windows 10 or 11 Pro, Enterprise, or Education, with Hyper-V enabled and a
  partitionable GPU. Run as Administrator or as a member of Hyper-V Administrators.
'@
}

$usageArgs = @($args | Where-Object { $_ -ne '-NonInteractive' })
if ($args.Count -eq 0 -or ($usageArgs.Count -eq 1 -and $usageArgs[0] -in '-Help', '-?', '--help', '/?')) {
    Show-Usage
    exit 0
}

# Keep argument binding inside try/catch so invalid input reaches the usage handler.
$options = @{
    Iso = $null
    Name = 'RatsTestRig'
    Root = Join-Path $HOME 'RatsTestRig'
    Cores = 6
    Memory = '12GB'
    Disk = '150GB'
    Switch = 'SeaPowerTestRig'
    Share = 0.25
    Gpu = ''
    Dev = $false
    PromptForPassword = $false
    AllowLan = $false
    KeepFailedVM = $false
    NonInteractive = $false
    DryRun = $false
}
$switchOptions = 'Dev', 'PromptForPassword', 'AllowLan', 'KeepFailedVM', 'DryRun', 'NonInteractive'
$bound = @{}
$positionalIso = $null
try {
    for ($i = 0; $i -lt $args.Count; $i++) {
        $argument = $args[$i]
        if ($argument -notmatch '^-(?<name>[^-:][^:]*)(?::(?<value>.*))?$' -or $argument -match '^-[\d.]') {
            if ($argument -like '--*' -or $argument -eq '/?') { throw "Unknown option '$argument'." }
            if ($i -ne 0) { throw "Unexpected argument '$argument'. Use named options after the ISO path." }
            $positionalIso = $argument
            continue
        }
        $optionName = $Matches.name
        if ($optionName -eq 'N') { $optionName = 'Name' } # Preserve the original abbreviation.
        $inlineValue = $Matches.value
        $hasColon = $Matches.ContainsKey('value')
        $matchingOptions = @($options.Keys | Where-Object { $_ -eq $optionName })
        if (-not $matchingOptions.Count) {
            $matchingOptions = @($options.Keys | Where-Object { $_.StartsWith($optionName, [StringComparison]::OrdinalIgnoreCase) })
        }
        if ($matchingOptions.Count -eq 0) { throw "Unknown option '-$optionName'." }
        if ($matchingOptions.Count -gt 1) { throw "Ambiguous option '-$optionName'." }
        $key = $matchingOptions[0]
        if ($bound.ContainsKey($key)) { throw "Option '-$key' was specified more than once." }

        if ($key -in $switchOptions) {
            $value = $true
            if ($hasColon -or ($i + 1 -lt $args.Count -and [string]$args[$i + 1] -match '^\$?(true|false)$')) {
                if ($inlineValue) { $value = $inlineValue } else { $i++; $value = $args[$i] }
                if ([string]$value -notmatch '^\$?(true|false)$') { throw "Option '-$key' expects True or False." }
                $value = [string]$value -match '^\$?true$'
            }
        } else {
            $value = $inlineValue
            if (-not $value) {
                if ($i + 1 -ge $args.Count -or [string]$args[$i + 1] -match '^-(?:[a-z?]|-)' -or $args[$i + 1] -eq '/?') {
                    throw "Option '-$key' requires a value."
                }
                $i++
                $value = $args[$i]
            }
        }
        $bound[$key] = $value
    }

    if ($null -ne $positionalIso) {
        if ($bound.ContainsKey('Iso')) { throw 'The ISO was specified more than once.' }
        $bound.Iso = $positionalIso
    }
    foreach ($key in $bound.Keys) { $options[$key] = $bound[$key] }

    if ($options.NonInteractive -and $options.PromptForPassword) { throw '-NonInteractive cannot be used with -PromptForPassword.' }
    if ([string]::IsNullOrWhiteSpace($options.Iso)) { throw 'Specify the Windows 11 installation ISO with -Iso.' }
    if ([string]::IsNullOrWhiteSpace($options.Root) -or [string]::IsNullOrWhiteSpace($options.Switch)) {
        throw 'The -Root and -Switch values cannot be blank.'
    }
    $cores = 0
    if (-not [int]::TryParse([string]$options.Cores, [ref]$cores) -or $cores -lt 2) {
        throw 'The -Cores value must be a whole number of at least 2.'
    }
    if ([string]::IsNullOrWhiteSpace($options.Share)) { throw 'The -Share value must be between 0 and 1.' }
    $share = [double]$options.Share
    if ([double]::IsNaN($share) -or $share -lt 0 -or $share -gt 1) { throw 'The -Share value must be between 0 and 1.' }

    $buildArgs = @{
        Iso = $options.Iso
        Name = $options.Name
        Root = $options.Root
        Cores = $cores
        Memory = $options.Memory
        Disk = $options.Disk
        Switch = $options.Switch
        AllowLan = $options.AllowLan
        KeepFailedVM = $options.KeepFailedVM
    }
    $buildArgs.NonInteractive = $true
    $buildScope = & "$here\build-vm.ps1" @buildArgs -ValidateOnly -PassThru
} catch {
    Write-Host "Invalid setup input: $($_.Exception.Message)" -ForegroundColor Red
    Show-Usage
    exit 1
}

function Get-SetupPlan {
    $isoPath = (Get-Item -LiteralPath $options.Iso).FullName
    $rootPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($options.Root)
    $vmPath = Join-Path $rootPath $options.Name
    $diskPath = Join-Path $vmPath "$($options.Name).vhdx"
    $answerPath = Join-Path $vmPath 'unattend.iso'
    $credentialPath = Join-Path $rootPath "$($options.Name)-credential.xml"
    $title = if ($options.DryRun) { "Dry run for $($options.Name)" } else { "Provision Windows on $($options.Name)" }
    $console = if ($options.NonInteractive) { 'Skip VMConnect.' } else { 'Open the VM in VMConnect.' }
    $gpu = if ($selection) { "$($selection.Name) $($selection.Version)" } elseif ($options.Gpu) { "A partitionable GPU matching '$($options.Gpu)'" } else { 'The first partitionable GPU with a matching host driver' }
    $network = if ($options.AllowLan) { 'Skip the default LAN restrictions (-AllowLan).' } else { 'Apply the default LAN restrictions.' }
    $software = if ($options.Dev) { 'Steam, Visual C++ runtime, Git, Python, and the .NET 8 SDK' } else { 'Steam and the Visual C++ runtime' }
    $failure = if ($options.KeepFailedVM) { 'Keep the VM and its files for inspection.' } else { 'Force off and remove the new VM, its build directory, and its credentials.' }
    $passwordSource = if ($options.PromptForPassword) { 'Prompt for and confirm a password.' } else { 'Generate a random password.' }

    @"
$title
Build inputs validated. The answer ISO contains the initial password.

1. Check host permissions and GPU partition support.
2. Create a Generation 2 VM with Secure Boot and vTPM.
   Basic Session resolution: 1920 x 1080 (fixed)
   VM Name: $($options.Name)
   Virtual CPUs: $cores
   RAM: $($options.Memory)
   Disk capacity: $($options.Disk)
   Virtual switch: $($options.Switch)
   $network
   Installation ISO: $isoPath
   VM directory: $vmPath
   Virtual disk: $diskPath
   Answer-file ISO: $answerPath
   Guest credentials: $credentialPath
   Tester password: $passwordSource
3. Boot into Windows Setup and wait up to 60 minutes for the guest.
4. Configure GPU sharing. $gpu, share $share.
   Force a stop, start the VM, copy the matching driver, force a restart, and wait up to 5 minutes.
5. Install $software, create a public shortcut, set RemoteSigned, and remove guest C:\rig-run\dl.
6. $console

On provisioning failure: $failure
"@
}
$selection = $null
if ($options.DryRun) {
    Get-SetupPlan
    exit 0
}

function Step([string]$title) { ''; "== $title ==" }

Step 'Checks'
$hostOS = Get-CimInstance Win32_OperatingSystem
if ($hostOS.Caption -match 'Home') { throw "$($hostOS.Caption) has no Hyper-V: the rig needs Pro, Enterprise or Education" }
if (-not (Get-Command New-VM -ErrorAction SilentlyContinue)) {
    throw "Hyper-V is off. In a PowerShell window opened as administrator:`n  Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All`nthen restart and run this again."
}
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
$admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
# by the group's SID: its name is translated on German, French ... Windows
$hvAdmin = $principal.IsInRole([Security.Principal.SecurityIdentifier]'S-1-5-32-578')
if (-not ($admin -or $hvAdmin)) {
    throw "Your user may not run Hyper-V. In a PowerShell window opened as administrator:`n  Add-LocalGroupMember -SID S-1-5-32-578 -Member `$env:USERNAME`nthen sign out and in, and run this again."
}
if ([int]$hostOS.BuildNumber -lt 22000) {
    Write-Warning 'GPU partitioning from Windows 10 to a Windows 11 guest depends on the host GPU driver and guest build. A successful host check does not verify guest 3D.'
}
$selection = & "$here\gpu-setup.ps1" -SelectOnly -Gpu $options.Gpu -NonInteractive
Confirm-RigAction (Get-SetupPlan) -NonInteractive:$options.NonInteractive
if ($options.PromptForPassword) { $buildArgs.TesterPassword = Read-RigPassword }
$buildArgs.ExpectedPlan = $buildScope
& "$here\gpu-setup.ps1" -CheckOnly -Gpu $options.Gpu -Share $share -ExpectedGpu $selection.Selection -NonInteractive
'Hyper-V, rights, and graphics card: ok'

Step 'Building the VM'
& "$here\build-vm.ps1" @buildArgs -AfterBuild {
    param($vmName, $vmRoot, $id)
    $target = @{Name=$vmName; Root=$vmRoot; ExpectedVMId=$id; NonInteractive=$true}

    Step 'Windows installs itself (15-45 min)'
    & "$here\wait-ready.ps1" @target -Minutes 60
    if ($LASTEXITCODE -ne 0) { throw 'Windows did not finish. Use -KeepFailedVM on a setup run to keep a failed VM for inspection.' }

    Step 'Graphics card'
    & "$here\gpu-setup.ps1" @target -Share $share -Gpu $options.Gpu -ExpectedGpu $selection.Selection
    & "$here\wait-ready.ps1" @target -Minutes 5
    if ($LASTEXITCODE -ne 0) { throw 'The VM did not become ready after the graphics restart.' }

    Step 'Steam'
    & "$here\install-guest.ps1" @target -Dev:$options.Dev
}

Step 'Setup summary'
'Windows readiness, GPU driver copy and restart, and guest software setup completed.'
$software = if ($options.Dev) { 'Steam, Visual C++ runtime, Git, Python, and the .NET 8 SDK' } else { 'Steam and the Visual C++ runtime' }
"Guest software checked by setup: $software"

try {
    $vm = Get-VM -Name $options.Name
    "VM: $($vm.Name) ($($vm.Id))"
    "State: $($vm.State)"
    "Generation: $($vm.Generation)"
    "Virtual CPUs: $($vm.ProcessorCount)"
    "Startup RAM: $($vm.MemoryStartup / 1GB) GB"
    "Dynamic memory enabled: $($vm.DynamicMemoryEnabled)"
    "Secure Boot: $((Get-VMFirmware -VM $vm).SecureBoot)"
    "vTPM enabled: $((Get-VMSecurity -VM $vm).TpmEnabled)"
    $video = Get-VMVideo -VM $vm
    "Basic Session video settings: $($video.HorizontalResolution) x $($video.VerticalResolution) ($($video.ResolutionType))"

    $adapters = @(Get-VMNetworkAdapter -VM $vm)
    foreach ($adapter in $adapters) {
        $aclCount = @(Get-VMNetworkAdapterExtendedAcl -VMNetworkAdapter $adapter).Count
        "Network adapter '$($adapter.Name)': switch '$($adapter.SwitchName)', $aclCount extended ACL rules"
    }
    $gpuAdapters = @(Get-VMGpuPartitionAdapter -VM $vm)
    "GPU partition adapters: $($gpuAdapters.Count)"
    foreach ($adapter in $gpuAdapters) {
        "  Partition VRAM limits (Hyper-V units): minimum $($adapter.MinPartitionVRAM), optimal $($adapter.OptimalPartitionVRAM), maximum $($adapter.MaxPartitionVRAM)"
        if ($adapter.InstancePath) { "  GPU instance path: $($adapter.InstancePath)" }
    }

    "VM directory: $($vm.Path)"
    "VM configuration directory: $($vm.ConfigurationLocation)"
    $credentialPath = Join-Path $options.Root "$($vm.Name)-credential.xml"
    "Guest credentials: $((Get-Item -LiteralPath $credentialPath).FullName)"
    foreach ($drive in Get-VMHardDiskDrive -VM $vm) {
        "Virtual disk: $($drive.Path)"
        try {
            $disk = Get-VHD -Path $drive.Path
            if ($disk.ParentPath) { "Clean baseline: $($disk.ParentPath)" }
            "  Capacity: $([math]::Round($disk.Size / 1GB, 2)) GB ($($disk.VhdType))"
        } catch {
            Write-Warning "Could not read the virtual disk capacity. $($_.Exception.Message)"
        }
    }
    foreach ($dvd in Get-VMDvdDrive -VM $vm) {
        if ($dvd.Path) { "Attached DVD image: $($dvd.Path)" }
    }
} catch {
    Write-Warning "Setup completed, but some VM details could not be read. $($_.Exception.Message)"
}

Step 'Done'
if (!$options.NonInteractive) {
    & "$here\open-vm.ps1" -Name $options.Name
    'VMConnect launched. If it prompts for a password, use the Enhanced Session Mode toolbar button to switch to Basic Session Mode and see the tester console.'
    'See windows.md file for copy-paste limitations in Basic Session Mode.'
}
'Next steps in the guest:'
'  1. Steam: sign in (best a second account in your Steam Family), install Sea Power'
'  2. Subscribe to R.A.T.S. Keel on the Workshop, run KeelSetup.exe from its folder'
'  3. Start the game: resolution 1920x1080, Mod Manager > tick Keel > Accept > Restart'
'  4. Shut down and preview windows\clean-copy.ps1 -Save. Review paths before adding -Yes.'
'The VM is now ready for testing.'
