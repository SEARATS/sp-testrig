# Monitor a new, signed-out Linux rig. Safe to rerun after interrupting the build.
[CmdletBinding()]
param(
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}$')][string]$Name = 'RatsLinuxRig',
    [string]$Root = (Join-Path $env:USERPROFILE 'RatsLinuxRig'),
    [ValidateRange(1,1440)][int]$TimeoutMinutes = 120,
    [switch]$NonInteractive, [guid]$ExpectedVMId
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\..\hyper-v\interaction.ps1"
$vm = Get-RigTarget $Name $ExpectedVMId
$dir = Join-Path $Root $Name
if (!(Test-Path -LiteralPath (Join-Path $dir 'tester_key') -PathType Leaf)) { throw "Missing SSH key in $dir." }
$null = Get-Command ssh.exe -CommandType Application
$probe = [IO.File]::ReadAllText("$PSScriptRoot\steam-readiness.sh").Replace("`r",'')
$payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($probe))
$command = "printf %s $payload | base64 -d | timeout 12s bash"
$timer = [Diagnostics.Stopwatch]::StartNew()
$phases = @{
    installation = 'Waiting for the installed Ubuntu guest to accept SSH'
    provisioning = 'Ubuntu is installed. First-boot provisioning is in progress'
    desktop = 'Provisioning completed. Waiting for the tester desktop and Steam autostart'
    steam = 'Steam is starting or updating. Waiting for its sign-in window'
    ready = 'Steam sign-in window is visible'
}
$last = ''
$phase = 'installation'
$detail = ''
while ($timer.Elapsed.TotalMinutes -lt $TimeoutMinutes) {
    $registered = Get-VM -Id $vm.Id
    if ($registered.Name -ne $Name) { throw "VM $($vm.Id) was renamed during the wait." }
    if ($registered.State -eq 'Running') {
        try {
            $connection = & "$PSScriptRoot\guest.ps1" -Name $Name -Root $Root -ConnectionInfo -NonInteractive -ExpectedVMId $vm.Id
            Push-Location -LiteralPath $connection.Directory
            try {
                $sshArgs = $connection.SshArguments
                # Bound a dead connection, including a disconnect during the first-boot reboot.
                # In Windows PowerShell, native stderr becomes an ErrorRecord.
                # Read it as a diagnostic without treating an SSH warning as a failed probe.
                $ErrorActionPreference = 'Continue'
                $reply = @(& ssh.exe -nT -o LogLevel=ERROR -o ServerAliveInterval=4 -o ServerAliveCountMax=2 @sshArgs $command 2>&1)
                $code = $LASTEXITCODE
            } finally { $ErrorActionPreference = 'Stop'; Pop-Location }
            $result = $reply | Where-Object { $_ -is [string] } | Select-Object -Last 1
            if ($code -eq 0 -and ($result -eq 'failed' -or $phases.ContainsKey([string]$result))) {
                $phase = $result
                $detail = ''
            } else { $detail = "SSH probe returned code $code. $($reply | Select-Object -Last 1)" }
        } catch { $detail = $_.Exception.Message }
    } else { $detail = "Hyper-V state is $($registered.State)." }
    if ($phase -eq 'failed') { throw "Provisioning failed on $Name. Check journalctl -u rats-firstboot in Ubuntu." }
    if ($phase -ne $last) {
        '[{0:hh\:mm\:ss}] {1}' -f $timer.Elapsed, $phases[$phase]
        $last = $phase
    }
    if ($phase -eq 'ready') { return }
    Start-Sleep -Seconds 5
}
throw "Timed out waiting for Steam on $Name. Last stage: $($phases[$last]). $detail Open vmconnect.exe localhost $Name and inspect journalctl -u rats-firstboot in Ubuntu. Run wait-steam.ps1 to resume."
