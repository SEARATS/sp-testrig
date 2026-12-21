# Runs a command on the Test Rig VM's signed-in desktop (a scheduled task in the interactive session), waits and prints
# what it wrote. For things that need the desktop: Steam, the game.
#   powershell -ExecutionPolicy Bypass -File windows\vm-desktop.ps1 -Command "whoami" [-TimeoutMin 20]
[CmdletBinding()]
param([string]$Command, [string]$Name = 'RatsTestRig', [string]$Root = (Join-Path $HOME 'RatsTestRig'), [int]$TimeoutMin = 20, [switch]$NonInteractive)
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Command)) { throw 'Supply a guest -Command.' }
if ($NonInteractive) { $ConfirmPreference = 'None' }
$cred = Import-Clixml -LiteralPath (Join-Path $Root "$Name-credential.xml")
Invoke-Command -VMName $Name -Credential $cred -ArgumentList $Command, $TimeoutMin, $NonInteractive.IsPresent -ScriptBlock {
    param($Command, $TimeoutMin, $unattended)
    $null = [scriptblock]::Create($Command)
    $dir = 'C:\rig-run'; New-Item -ItemType Directory -Force $dir | Out-Null
    $id = [guid]::NewGuid().ToString('N')
    $script = "$dir\$id.ps1"; $commandFile = "$dir\$id-command.ps1"
    $out = "$dir\$id.out"; $done = "$dir\$id.done"
    $task = "run-$id"
    $registered = $false
    try {
        Set-Content -LiteralPath $commandFile -Encoding UTF8 -Value $Command
        Set-Content -LiteralPath $script -Encoding UTF8 -Value @"
`$ErrorActionPreference = 'Continue'
& '$commandFile' *> '$out'
`$succeeded = `$?
`$code = if (`$LASTEXITCODE) { `$LASTEXITCODE } elseif (`$succeeded) { 0 } else { 1 }
"exit `$code" | Set-Content '$done'
"@
        $mode = if ($unattended) { '-NonInteractive' }
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile $mode -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
        $principal = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\tester" -LogonType Interactive -RunLevel Highest
        Register-ScheduledTask -TaskName $task -Action $action -Principal $principal | Out-Null
        $registered = $true
        Start-ScheduledTask -TaskName $task
        $until = (Get-Date).AddMinutes($TimeoutMin)
        while (-not (Test-Path $done) -and (Get-Date) -lt $until) { Start-Sleep -Seconds 2 }
        if (Test-Path $out) { Get-Content -LiteralPath $out -Raw }
        if (Test-Path $done) { Get-Content -LiteralPath $done } else { "TIMEOUT after $TimeoutMin min" }
    } finally {
        if ($registered) {
            if (-not (Test-Path $done)) { Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue }
            Unregister-ScheduledTask -TaskName $task -Confirm:$false
        }
        Remove-Item -LiteralPath $script, $commandFile, $out, $done -Force -ErrorAction SilentlyContinue
    }
} | Out-String -Width 220
