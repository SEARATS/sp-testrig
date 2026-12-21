# Real script binding, with an open input pipe and no host -NonInteractive.
# Every case must stop on missing or incompatible inputs before host discovery.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$exe = (Get-Process -Id $PID).Path
function Test-Unattended($Arguments,$Pattern,[int]$Code=1) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $exe
    $start.WorkingDirectory = $repo
    $start.Arguments = "-NoProfile -ExecutionPolicy Bypass -File $Arguments -NonInteractive"
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $child = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        if (!$child.WaitForExit(15000)) { throw "Waiting for input: $Arguments" }
        $reply = $stdout.Result + $stderr.Result
        if ($child.ExitCode -ne $Code -or $reply -notmatch $Pattern) {
            throw "Unexpected status $($child.ExitCode) or output from $Arguments -NonInteractive. $reply"
        }
    } finally {
        if (!$child.HasExited) { $child.Kill(); $child.WaitForExit() }
        $child.Dispose()
    }
}
Test-Unattended 'windows\setup.ps1 -Help' 'Usage' 0
Test-Unattended 'windows\setup.ps1 -PromptForPassword' 'cannot be used with'
Test-Unattended 'windows\setup.ps1' 'Specify the Windows'
Test-Unattended 'windows\build-vm.ps1' 'installation -Iso'
Test-Unattended 'windows\build-vm.ps1 -DryRun' 'DryRun'
Test-Unattended 'linux\hyper-v\build-vm.ps1 -Help' 'Usage' 0
Test-Unattended 'linux\hyper-v\build-vm.ps1' 'Specify the Ubuntu'
Test-Unattended 'linux\hyper-v\build-vm.ps1 -DryRun -CheckOnly -Iso bad' 'Choose either'
foreach ($platform in 'windows','linux\hyper-v') {
    Test-Unattended "$platform\change-guest-password.ps1" 'NewPassword'
    Test-Unattended "$platform\clean-copy.ps1 -Remove -Yes" 'VM ID'
    Test-Unattended "$platform\open-vm.ps1" 'interactive session'
}
Test-Unattended 'linux\hyper-v\guest.ps1' 'ConnectionInfo'
Test-Unattended 'windows\vm-run.ps1' 'guest -Command'
Test-Unattended 'windows\vm-desktop.ps1' 'guest -Command'
Test-Unattended 'windows\driver\g.ps1' 'Supply a screenshot'
Test-Unattended 'windows\driver\game.ps1' 'Supply a game'
Test-Unattended 'windows\set-guest-network.ps1' 'Supply -Address'
Test-Unattended 'hyper-v\migrate-network.ps1' 'Specify -Guest'
Test-Unattended 'hyper-v\sync-network-rules.ps1' 'Supply both'
"PASS PowerShell $($PSVersionTable.PSVersion) unattended script binding, diagnostics, and exit status"
