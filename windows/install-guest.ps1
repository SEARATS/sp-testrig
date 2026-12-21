# Sends guest-setup.ps1 into the Test Rig VM and runs it there: Steam and the Visual C++ runtime (-Dev: git, Python, .NET 8).
#   powershell -ExecutionPolicy Bypass -File windows\install-guest.ps1 [-Dev]
[CmdletBinding()]
param([string]$Name = 'RatsTestRig', [string]$Root = (Join-Path $HOME 'RatsTestRig'), [switch]$Dev,
      [switch]$NonInteractive, [guid]$ExpectedVMId)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\hyper-v\interaction.ps1"
$vm = Get-RigTarget $Name $ExpectedVMId
$path = Join-Path $Root "$Name-credential.xml"
$cred = Import-Clixml -LiteralPath $path
$software = if ($Dev) { 'Steam, Visual C++, Git, Python, and .NET 8' } else { 'Steam and Visual C++' }
Confirm-RigAction "Install $software on $Name ($($vm.Id)), create a public shortcut, set RemoteSigned machine policy, and remove guest C:\rig-run\dl." -NonInteractive:$NonInteractive
$vm = Get-RigTarget $Name $vm.Id
$s = $null
foreach ($attempt in 1..12) {
    try {
        $s = New-PSSession -VMId $vm.Id -Credential $cred
        break
    } catch {
        if ($attempt -eq 12) { throw }
        Start-Sleep -Seconds 5
    }
}
try {
    Invoke-Command -Session $s { New-Item -ItemType Directory -Force C:\rig-run | Out-Null }
    Copy-Item -ToSession $s -Path (Join-Path $PSScriptRoot 'guest-setup.ps1') -Destination 'C:\rig-run\guest-setup.ps1' -Force
    Invoke-Command -Session $s -ArgumentList $Dev.IsPresent {
        param($dev)
        $guestArgs = @('-NonInteractive')
        if ($dev) { $guestArgs += '-Dev' }
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File C:\rig-run\guest-setup.ps1 @guestArgs
        if ($LASTEXITCODE -ne 0) { throw "Guest setup exited with code $LASTEXITCODE." }
    }
} finally { Remove-PSSession $s }

# Next: VM window open (windows\open-vm.ps1), sign in to Steam there, install Sea Power, then Keel (docs/windows.md).
