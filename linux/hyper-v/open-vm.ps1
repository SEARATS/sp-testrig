# Open the running Ubuntu rig in Basic Session with its desktop audio on Windows.
[CmdletBinding()]
param(
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}$')][string]$Name = 'RatsLinuxRig',
    [ValidateNotNullOrEmpty()][string]$Root,
    [ValidatePattern('^[^"/\\\r\n]+$')][string]$WslDistro = 'Ubuntu',
    [ValidateRange(0,100)][int]$VolumePercent = 100, [switch]$NonInteractive)
if ($NonInteractive) { throw 'VMConnect requires an interactive session. Omit -NonInteractive to open it.' }
$ErrorActionPreference = 'Stop'

# A native byte stream keeps PCM intact on Windows PowerShell 5.1.
function Start-AudioProcess([string]$Program, [string]$Arguments, [switch]$Capture) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = Get-Command $Program -CommandType Application | Select-Object -First 1 -ExpandProperty Source
    $start.Arguments = $Arguments
    $start.WorkingDirectory = $connection.Directory
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $Capture.IsPresent
    $start.RedirectStandardInput = !$Capture.IsPresent
    [Diagnostics.Process]::Start($start)
}

$vm = Get-VM -Name $Name
if ($vm.State -ne 'Running') { throw "Start $Name and let Ubuntu sign in before opening it with sound." }
if (!$PSBoundParameters.ContainsKey('Root')) { $Root = Split-Path -Parent $vm.ConfigurationLocation }

$created = $false
$lock = [Threading.Mutex]::new($false, "Local\SeaPowerTestRig-Audio-$($vm.Id)", [ref]$created)
$capture = $null
$player = $null
try {
    if (!$created) { Write-Host "Sound is already open for $Name."; return }
    $connection = & "$PSScriptRoot\guest.ps1" -Name $Name -Root $Root -ConnectionInfo
    $session = (Get-Process -Id $PID).SessionId
    $localTitle = '^{0}\s.+?\s(?:localhost|{1}|127\.0\.0\.1)(?:\s|$)' -f [regex]::Escape($Name), [regex]::Escape($env:COMPUTERNAME)
    $console = Get-Process -Name vmconnect -ErrorAction SilentlyContinue | Where-Object {
        $_.SessionId -eq $session -and $_.MainWindowTitle -match $localTitle
    } | Select-Object -First 1
    if (!$console) { $console = Start-Process vmconnect.exe -ArgumentList "localhost $Name" -PassThru }

    $volume = [int][Math]::Round(65536 * $VolumePercent / 100)
    # The Windows 10 wsl.exe can treat unnecessary quotes as part of the distro name.
    $distroArg = if ($WslDistro -match '\s') { '"{0}"' -f $WslDistro } else { $WslDistro }
    $playArgs = "-d $distroArg --exec pacat --playback --raw --format=s16le --rate=48000 --channels=2 --latency-msec=60 --volume=$volume --client-name=$Name"
    $player = Start-AudioProcess wsl.exe $playArgs
    $record = 'pw-record --raw --target auto_null --rate 48000 --channels 2 --format s16 -'
    $capture = Start-AudioProcess ssh.exe "-nT $($connection.SshArguments -join ' ') $record" -Capture
    $copy = $capture.StandardOutput.BaseStream.CopyToAsync($player.StandardInput.BaseStream, 4096)
    Write-Host "Playing $Name through Windows. Close VMConnect or press Ctrl+C here to stop sound."
    while (!$console.HasExited -and !$copy.IsCompleted -and !$player.HasExited) {
        Start-Sleep -Milliseconds 200
    }
    if (!$console.HasExited) {
        if ($player.HasExited) { throw "Audio playback stopped. Check that pacat and WSLg audio are available in the '$WslDistro' host distro." }
        $null = $copy.GetAwaiter().GetResult()
        $capture.WaitForExit()
        if ($capture.ExitCode) { throw "Guest audio stopped (SSH exit $($capture.ExitCode)). Check the Ubuntu desktop and SSH connection." }
    }
} finally {
    if ($capture) {
        if (!$capture.HasExited) { $capture.Kill() }
        $capture.Dispose()
    }
    if ($player) {
        # EOF lets pacat drain its short buffer and exit inside WSL.
        $player.StandardInput.BaseStream.Close()
        if (!$player.WaitForExit(2000)) { $player.Kill() }
        $player.Dispose()
    }
    $lock.Dispose()
}
