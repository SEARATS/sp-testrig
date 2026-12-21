# Waits until Windows in the Test Rig VM is installed and signed in (PowerShell Direct answers and the ready file exists).
[CmdletBinding()]
param([string]$Name = 'RatsTestRig', [string]$Root = (Join-Path $HOME 'RatsTestRig'), [int]$Minutes = 40, [switch]$NonInteractive, [guid]$ExpectedVMId)
$ErrorActionPreference = 'Stop'
$cred = Import-Clixml -LiteralPath (Join-Path $Root "$Name-credential.xml")
. "$PSScriptRoot\..\hyper-v\interaction.ps1"
$vm = Get-RigTarget $Name $ExpectedVMId
$until = (Get-Date).AddMinutes($Minutes)
while ((Get-Date) -lt $until) {
    try {
        $r = Invoke-Command -VMId $vm.Id -Credential $cred -ErrorAction Stop -ScriptBlock {
            [pscustomobject]@{ Ready = Test-Path C:\rig-ready.txt; Os = (Get-CimInstance Win32_OperatingSystem).Caption }
        }
        if ($r.Ready) { "READY: $($r.Os)"; exit 0 }
    } catch { $lastError = $_.Exception.Message }
    Start-Sleep -Seconds 20
}
"NOT READY after $Minutes min (VM state: $((Get-VM -Name $Name).State))"
if ($lastError) { "Last PowerShell Direct error: $lastError" }
exit 1
