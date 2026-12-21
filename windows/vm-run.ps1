# Runs a command inside the Test Rig VM from this PC (PowerShell Direct: no network path needed).
#   powershell -ExecutionPolicy Bypass -File windows\vm-run.ps1 -Command "Get-Process | Select -First 3"
[CmdletBinding()]
param([string]$Command, [string]$Name = 'RatsTestRig', [string]$Root = (Join-Path $HOME 'RatsTestRig'), [switch]$NonInteractive)
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Command)) { throw 'Supply a guest -Command.' }
if ($NonInteractive) { $ConfirmPreference = 'None' }
$cred = Import-Clixml -LiteralPath (Join-Path $Root "$Name-credential.xml")
if ($NonInteractive) {
    # A remoted Read-Host can otherwise prompt on the caller's console.
    Invoke-Command -VMName $Name -Credential $cred -ArgumentList $Command -ScriptBlock {
        param($text)
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($text))
        & powershell.exe -NoProfile -NonInteractive -EncodedCommand $encoded
        if ($LASTEXITCODE) { throw "Guest command exited with code $LASTEXITCODE." }
    } -ErrorAction Stop | Out-String -Width 200
    return
}
Invoke-Command -VMName $Name -Credential $cred -ScriptBlock ([scriptblock]::Create($Command)) | Out-String -Width 200
