# Builds the R.A.T.S. Test Rig VM: a Hyper-V Windows 11 VM for testing Sea Power mods away from your own game.
#   powershell -ExecutionPolicy Bypass -File windows\build-vm.ps1 -Iso <Windows 11 ISO>
# Use -ValidateOnly to check inputs. Add -NonInteractive only for an authorized build.
# Needs Windows Pro/Enterprise/Education with Hyper-V on, and your user in "Hyper-V Administrators" (or an admin window).
# Makes: <Root>\<Name> (VM + disk), an answer-file DVD, the VM account's password (encrypted for your Windows user only),
# the network rules. Starts the unattended Windows install and returns; wait-ready.ps1 tells when Windows is up.
[CmdletBinding()]
param(
    [string]$Iso,
    [string]$Name = 'RatsTestRig',
    [string]$Root = (Join-Path $HOME 'RatsTestRig'),
    [int]$Cores = 6,
    # strings: "-File" hands "10GB" over as text, which a [long] parameter refuses
    [string]$Memory = '12GB',
    [string]$Disk = '150GB',
    [string]$Switch = 'SeaPowerTestRig',
    # off by default: the VM reaches the internet only, not your home network or this PC
    [switch]$AllowLan,
    [switch]$KeepFailedVM,
    [securestring]$TesterPassword,
    # Lets setup.ps1 report invalid build inputs before it starts provisioning.
    [switch]$ValidateOnly,
    # setup.ps1 runs its remaining provisioning inside the same cleanup scope.
    [scriptblock]$AfterBuild,
    [switch]$NonInteractive,
    [switch]$PassThru,
    $ExpectedPlan
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\hyper-v\interaction.ps1"
if ([string]::IsNullOrWhiteSpace($Iso)) { throw 'Specify the Windows installation -Iso.' }
if ($PSBoundParameters.ContainsKey('TesterPassword') -and !$TesterPassword.Length) { throw 'The tester password cannot be empty.' }
function ConvertTo-Bytes([string]$size) {
    if ($size -notmatch '^\s*(\d+)\s*(GB|MB)?\s*$') { throw "size not understood: $size (write it like 12GB)" }
    $n = [long]$Matches[1]
    if ($Matches[2] -eq 'MB') { $n * 1MB } elseif ($Matches[2] -eq 'GB') { $n * 1GB } else { $n }
}
# new names: the [string] parameters would turn the numbers back into text
$memBytes = ConvertTo-Bytes $Memory; $diskBytes = ConvertTo-Bytes $Disk
if (-not (Get-Command New-VM -ErrorAction SilentlyContinue)) {
    throw "Hyper-V is not on. In an admin PowerShell: Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All, then restart."
}
$media = Get-Item -LiteralPath $Iso
if ($media -isnot [IO.FileInfo] -or $media.Extension -ne '.iso') { throw "Expected a Windows 11 ISO file at $Iso." }
$Iso = $media.FullName
$Root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Root)
if (Test-Path -LiteralPath $Root -PathType Leaf) { throw "The VM root must be a directory. Found a file at $Root." }
if ($Cores -lt 2 -or $memBytes -lt 8GB -or $diskBytes -lt 100GB) {
    throw 'Windows 11 VM + Sea Power game minimum requirements are at least 2 virtual CPUs, 8 GB RAM and a 100 GB disk.'
}
. "$PSScriptRoot\..\hyper-v\rig-network.ps1"
function Get-BuildNetwork {
    if ($Switch -eq 'SeaPowerTestRig') { return Get-RigNetwork }
    $target = @(Get-VMSwitch -Name ([WildcardPattern]::Escape($Switch)) | Where-Object Name -eq $Switch)
    if ($target.Count -ne 1) { throw "Expected one virtual switch named $Switch." }
    [pscustomobject]@{ SwitchId=$target[0].Id }
}
$network = Get-BuildNetwork
$fixedNetwork = if ($Switch -eq 'SeaPowerTestRig') { $network }
if ([string]::IsNullOrWhiteSpace($Name) -or $Name -match '^[ .]|[ .]$|[\[\]]' -or
    $Name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) {
    throw 'Use a single Windows directory name without wildcard characters or leading or trailing spaces or dots.'
}
if (Get-VM | Where-Object Name -eq $Name) { throw "VM $Name already exists" }

$vmDir = Join-Path $Root $Name
$credentialPath = Join-Path $Root "$Name-credential.xml"
if ((Test-Path -LiteralPath $vmDir) -or (Test-Path -LiteralPath $credentialPath)) {
    throw "Build files already exist at $vmDir or $credentialPath. Choose a new VM name or move the existing files."
}
function Get-BuildScope($Network) {
    [ordered]@{Name=$Name; Directory=$vmDir; Credential=$credentialPath; Media=Get-RigFileState $Iso; Network=$Network}
}
$scope = Get-BuildScope $network
if ($ValidateOnly) {
    if ($PassThru) { return $scope }
    return
}
if ($ExpectedPlan) { Assert-RigUnchanged $ExpectedPlan $scope 'The Windows build target' }
$lan = if ($AllowLan) { 'Allow LAN access without the default restrictions.' } else { 'Restrict LAN access.' }
$failure = if ($KeepFailedVM) { 'Keep a failed build.' } else { 'On failure, force off and remove the new VM, its directory, and its credential.' }
$passwordMode = if ($TesterPassword) { 'Use the supplied password.' } else { 'Generate a random password.' }
Confirm-RigAction "Create and start Windows VM $Name in $vmDir from $Iso. CPUs: $Cores. Memory: $Memory. Disk: $Disk. Switch: $Switch. $lan $passwordMode Save $credentialPath and an answer ISO containing the initial password. $failure" -NonInteractive:$NonInteractive
Assert-RigUnchanged $scope (Get-BuildScope (Get-BuildNetwork)) 'The Windows build target'
if ((Get-VM | Where-Object Name -eq $Name) -or (Test-Path -LiteralPath $credentialPath)) { throw 'The VM or credential already exists. Review the destination.' }

# Reserve the directory without -Force so concurrent builds cannot claim the same paths.
[IO.Directory]::CreateDirectory($Root) | Out-Null
$vmDirectory = New-Item -ItemType Directory -Path $vmDir
$createdVm = $null
$creationStarted = $false
$credentialStarted = $false
try {

    # The VM's own account uses a supplied or random password. DPAPI keeps the saved credential readable for this Windows user only;
    # the other scripts use it for PowerShell Direct, which needs no network path into the VM.
    if (-not $PSBoundParameters.ContainsKey('TesterPassword')) {
        $chars = [char[]]'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
        $bytes = New-Object byte[] 24
        [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
        $pw = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
        $TesterPassword = ConvertTo-SecureString $pw -AsPlainText -Force
    }
    if (-not $TesterPassword -or $TesterPassword.Length -eq 0) { throw 'The tester password cannot be empty.' }
    $credential = [pscredential]::new('tester', $TesterPassword)
    $pw = $credential.GetNetworkCredential().Password
    if ($pw -match '[\r\n]') { throw 'The tester password cannot contain line breaks.' }
    try { $null = [System.Xml.XmlConvert]::VerifyXmlChars($pw) }
    catch { throw 'The tester password contains characters Windows Setup cannot read from the answer file.' }
    $credential | Export-Clixml -LiteralPath $credentialPath -NoClobber
    $credentialStarted = $true

    $vhd = Join-Path $vmDir "$Name.vhdx"
    $creationStarted = $true
    $createdVm = New-VM -Name $Name -Generation 2 -MemoryStartupBytes $memBytes -Path $Root -NewVHDPath $vhd -NewVHDSizeBytes $diskBytes -SwitchName $Switch
    $networkSetup = ''
    if ($fixedNetwork) {
        $address = Reserve-RigGuestAddress (Get-VMNetworkAdapter -VM $createdVm) $fixedNetwork 10
        $networkSetup = @"
<RunSynchronousCommand wcm:action="add">
  <Order>2</Order>
  <Path>powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "&amp; ([string](Get-Volume -FileSystemLabel UNATTEND).DriveLetter + ':\set-guest-network.ps1') '$address' '$($fixedNetwork.Gateway)' '$($fixedNetwork.DnsServers -join ',')' -NonInteractive"</Path>
</RunSynchronousCommand>
"@
    }
    # Answer file with this PC's time zone and keyboard, so the VM feels like the host
    $inputLocale = $null
    try {
        $inputLocale = (Get-WinUserLanguageList | Select-Object -First 1).InputMethodTips | Select-Object -First 1
    } catch {
        Write-Verbose "Could not read the keyboard layout. Using the current culture. $($_.Exception.Message)"
    }
    if (-not $inputLocale) { $inputLocale = (Get-Culture).Name }
    $xml = (Get-Content (Join-Path $PSScriptRoot 'autounattend.xml') -Raw).
        Replace('@@TIMEZONE@@', (Get-TimeZone).Id).
        Replace('@@INPUTLOCALE@@', $inputLocale).
        Replace('@@PASSWORD@@', [Security.SecurityElement]::Escape($pw)).
        Replace('<!-- RIG_NETWORK -->', $networkSetup)
    $pw = $null
    $stage = Join-Path $env:TEMP ("rig-unattend-" + [guid]::NewGuid().ToString('N'))
    # Answer-file DVD through Windows' own IMAPI2, so no extra tool is needed
    $answerIso = Join-Path $vmDir 'unattend.iso'
    Add-Type -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices; using System.Runtime.InteropServices.ComTypes;
public static class IsoWriter {
    public static void Write(object comStream, string path) {
        IStream s = (IStream)comStream; byte[] buf = new byte[1 << 20]; IntPtr read = Marshal.AllocHGlobal(4);
        try { using (FileStream f = File.Create(path)) { while (true) { s.Read(buf, buf.Length, read); int n = Marshal.ReadInt32(read); if (n == 0) break; f.Write(buf, 0, n); } } }
        finally { Marshal.FreeHGlobal(read); }
    }
}
'@
    New-Item -ItemType Directory $stage | Out-Null
    try {
        Set-Content (Join-Path $stage 'autounattend.xml') $xml -Encoding UTF8
        if ($fixedNetwork) { Copy-Item -LiteralPath "$PSScriptRoot\set-guest-network.ps1" -Destination $stage }
        $xml = $null
        $fsi = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
        $fsi.FileSystemsToCreate = 3   # ISO9660 + Joliet
        $fsi.VolumeName = 'UNATTEND'
        $fsi.Root.AddTree($stage, $false)
        [IsoWriter]::Write($fsi.CreateResultImage().ImageStream, $answerIso)
    } finally {
        Remove-Item -LiteralPath (Join-Path $stage 'autounattend.xml') -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $stage 'set-guest-network.ps1') -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stage -Force
    }

    @{VMId=$createdVm.Id.ToString(); SourceIso=$Iso} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $vmDir 'build-info.json') -Encoding UTF8
    # Checkpoints off: GPU sharing does not allow them; clean-copy.ps1 keeps a clean disk instead
    Set-VM -Name $Name -ProcessorCount $Cores -StaticMemory -AutomaticCheckpointsEnabled $false -CheckpointType Disabled `
        -AutomaticStartAction Nothing -AutomaticStopAction ShutDown -Notes 'R.A.T.S. Test Rig: Sea Power test VM. Keep no secrets in it.'
    Set-VMKeyProtector -VMName $Name -NewLocalKeyProtector
    Enable-VMTPM -VMName $Name                                    # Windows 11 wants a TPM
    # copying files in goes through PowerShell Direct; the guest service stays off so nothing of the host is shared by itself
    $guestService = Get-VMIntegrationService -VMName $Name | Where-Object { $_.Id -like '*6C09BB55-D683-4DA0-8931-C9BF705F6480' }
    if ($guestService.Enabled) { $guestService | Disable-VMIntegrationService }
    $dvd = Add-VMDvdDrive -VMName $Name -Path $Iso -Passthru
    Add-VMDvdDrive -VMName $Name -Path $answerIso | Out-Null
    $bootDisk = Get-VMHardDiskDrive -VMName $Name
    Set-VMFirmware -VMName $Name -BootOrder $dvd, $bootDisk -EnableSecureBoot On
    # Basic Session uses the synthetic display. Advertise one resolution to keep it at 1080p.
    Set-VMVideo -VM $createdVm -ResolutionType Single -HorizontalResolution 1920 -VerticalResolution 1080

    if (-not $AllowLan) { & (Join-Path $PSScriptRoot 'network-rules.ps1') -Name $Name -ExpectedVMId $createdVm.Id -NonInteractive | Out-Null }

    Start-VM -Name $Name
    # The Windows DVD waits for "Press any key to boot from CD or DVD": press Enter through Hyper-V for the first seconds
    try {
        $vmId = $createdVm.Id
        $keySent = $false
        foreach ($attempt in 1..16) {
            $kbd = Get-CimInstance -Namespace root\virtualization\v2 -ClassName Msvm_Keyboard -Filter "SystemName='$vmId'"
            if ($kbd) {
                $result = Invoke-CimMethod -InputObject $kbd -MethodName TypeKey -Arguments @{ KeyCode = [uint32]13 }
                if ($result.ReturnValue -eq 0) { $keySent = $true }
            }
            Start-Sleep -Milliseconds 500
        }
        if (-not $keySent) { throw "The Hyper-V keyboard did not accept Enter (last result $($result.ReturnValue))." }
    } catch {
        Write-Warning "Could not press Enter automatically. Open the VM and watch for the DVD boot prompt. $($_.Exception.Message)"
    }
    "VM $Name created and started. Windows installs by itself (15-45 min, restarts on its own)."
    "Next: powershell -ExecutionPolicy Bypass -File windows\wait-ready.ps1 -Minutes 60"
    if ($AfterBuild) { & $AfterBuild $Name $Root $createdVm.Id }
} catch {
    if ($KeepFailedVM) {
        Write-Warning "Keeping the failed build for inspection. VM: $Name. Build directory: $vmDir." -WarningAction Continue
    } else {
        try {
            if ($creationStarted) {
                if ($createdVm) {
                    $ownedVm = Get-VM | Where-Object Id -eq $createdVm.Id
                } else {
                    # New-VM can leave a registration even if it throws before returning an object.
                    $ownedVm = Get-VM | Where-Object { $_.Name -eq $Name -and $_.Path -eq $vmDirectory.FullName }
                }
                if ($ownedVm) {
                    if ($ownedVm.State -ne 'Off') { Stop-VM -VM $ownedVm -TurnOff -Force }
                    Remove-VM -VM $ownedVm -Force
                }
            }

            if (Test-Path -LiteralPath $vmDir) {
                $directory = Get-Item -LiteralPath $vmDir -Force
                if ($directory.FullName -ne $vmDirectory.FullName -or
                    $directory.Parent.FullName -ne (Get-Item -LiteralPath $Root).FullName -or
                    ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw "Unexpected build directory at $vmDir."
                }
                Remove-Item -LiteralPath $directory.FullName -Recurse -Force
            }
            if ($credentialStarted -and (Test-Path -LiteralPath $credentialPath)) {
                Remove-Item -LiteralPath $credentialPath -Force
            }
            Write-Warning "Removed the failed build for $Name." -WarningAction Continue
        } catch {
            Write-Warning "Cleanup for $Name was incomplete. Check Hyper-V, $vmDir and $credentialPath. $($_.Exception.Message)" -WarningAction Continue
        }
    }
    throw
}
