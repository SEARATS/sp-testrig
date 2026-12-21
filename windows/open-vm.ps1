# Opens the Test Rig VM's screen. If Hyper-V offers an "enhanced session" with a sign-in box, close that box:
# the basic session shows the signed-in desktop, and the game runs better without the enhanced (remote desktop) session.
[CmdletBinding()]
param([string]$Name = 'RatsTestRig', [switch]$NonInteractive)
if ($NonInteractive) { throw 'VMConnect requires an interactive session. Omit -NonInteractive to open it.' }
Start-Process vmconnect.exe -ArgumentList "localhost `"$Name`""
