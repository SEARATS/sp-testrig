# Run on the Windows host as the user who built the running Ubuntu rig.
# -NonInteractive requires a SecureString -NewPassword or a pending change with -Resume.
[CmdletBinding(DefaultParameterSetName = 'Change')]
param(
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}$')][string]$Name = 'RatsLinuxRig',
    [string]$Root = (Join-Path $HOME 'RatsLinuxRig'),
    [securestring]$CurrentPassword,
    [Parameter(ParameterSetName = 'Change')][securestring]$NewPassword,
    [Parameter(ParameterSetName = 'Resume')][switch]$Resume,
    [switch]$NonInteractive
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\..\hyper-v\interaction.ps1"
if (!$Resume -and !$NewPassword -and $NonInteractive) { throw 'Supply -NewPassword as a SecureString or use -Resume.' }
if ($PSBoundParameters.ContainsKey('NewPassword') -and !$NewPassword.Length) { throw 'The new password cannot be empty.' }
$vm = Get-RigTarget $Name
if ($vm.State -ne 'Running') { throw "Start $Name before changing its password." }
$path = (Get-Item -LiteralPath (Join-Path (Join-Path $Root $Name) 'tester.xml')).FullName
$pending = "$path.pending"
if ($Resume -ne (Test-Path -LiteralPath $pending)) { throw 'Use -Resume only when a pending change exists.' }
$before = Get-RigFileState @($path,$pending)
$action = if ($Resume) { 'Resume the pending change to' } else { 'Change' }
Confirm-RigAction "$action the tester password on Ubuntu $Name ($($vm.Id)). Replace $path after verification." -NonInteractive:$NonInteractive
if (!$Resume -and !$NewPassword) { $NewPassword = Read-RigPassword }
if ((Get-RigTarget $Name $vm.Id).State -ne 'Running') { throw "Restart $Name and review the password change." }
$guest = Join-Path $PSScriptRoot 'guest.ps1'
$rig = @{Name = $Name; Root = $Root; NonInteractive = $true; ExpectedVMId = $vm.Id}

function Test-GuestPassword([securestring]$Password) {
    # SSH authenticates the per-build key. su separately checks the local
    # password through PAM, including when the caller is already tester.
    $check = "if tr -d '\r' | LC_ALL=C su -c true tester >/dev/null 2>&1; then echo verified; else echo rejected; fi"
    $result = & $guest @rig -Command $check -PasswordInput $Password
    return ($result -ceq 'verified')
}

$lock = [IO.FileStream]::new("$path.lock", [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
$recoverable = $false
try {
    Assert-RigUnchanged $before (Get-RigFileState @($path,$pending)) 'The credential or pending change'
    if (Test-Path -LiteralPath (Join-Path (Split-Path $path) 'disk-switch.json')) {
        throw 'Finish the interrupted clean-copy operation before changing the password.'
    }
    $current = Import-Clixml -LiteralPath $path
    if ($current -isnot [pscredential] -or $current.UserName -cne 'tester') {
        throw "Expected a saved tester credential at $path."
    }
    if (!$CurrentPassword) { $CurrentPassword = $current.Password }
    if ([Net.NetworkCredential]::new('', $CurrentPassword).Password -match '[\x00\r\n]') {
        throw 'The current password cannot contain a NUL or line break.'
    }
    if ($Resume) {
        if (!(Test-Path -LiteralPath $pending)) { throw "No pending change for $Name." }
        $replacement = Import-Clixml -LiteralPath $pending
        if ($replacement -isnot [pscredential] -or $replacement.UserName -cne 'tester') {
            throw "Expected a pending tester credential at $pending."
        }
        $recoverable = $true
    } else {
        if (Test-Path -LiteralPath $pending) { throw 'A pending change exists. Run this script with -Resume.' }
        $replacement = [pscredential]::new('tester', $NewPassword)
        $plain = $replacement.GetNetworkCredential().Password
        try {
            if ($plain -match '[\x00\r\n]') { throw 'The password cannot contain a NUL or line break.' }
            # pam_unix ignores input beyond PAM_MAX_RESP_SIZE during authentication.
            if ([Text.Encoding]::UTF8.GetByteCount($plain) -gt 512) {
                throw 'Ubuntu accepts at most 512 UTF-8 bytes for a password.'
            }
            if ([string]::Equals($plain, [Net.NetworkCredential]::new('', $CurrentPassword).Password, [StringComparison]::Ordinal)) {
                throw 'Choose a password different from the current password.'
            }
        } finally { $plain = $null }
    }

    # On resume, the guest may already have accepted the pending password.
    if (!($Resume -and (Test-GuestPassword $replacement.Password))) {
        if (!(Test-GuestPassword $CurrentPassword)) {
            throw 'Ubuntu rejected the current tester password. If it was changed in the guest, supply it with -CurrentPassword (Read-Host -AsSecureString).'
        }
        if (!$Resume) {
            # Publish only a fully written, DPAPI-encrypted recovery file.
            $temp = "$pending.$([guid]::NewGuid())"
            try {
                $replacement | Export-Clixml -LiteralPath $temp -NoClobber
                [IO.File]::Move($temp, $pending)
                $recoverable = $true
            } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp } }
        }
        $change = "if tr -d '\r' | LC_ALL=C passwd 2>&1; then echo changed; else echo rejected; fi"
        $reply = @(& $guest @rig -Command $change -PasswordInput @($CurrentPassword, $replacement.Password, $replacement.Password))
        if ($reply[-1] -ceq 'rejected' -and (Test-GuestPassword $CurrentPassword)) {
            Remove-Item -LiteralPath $pending
            $reason = ($reply | Select-Object -First ($reply.Count - 1)) -join [Environment]::NewLine
            throw "Ubuntu declined the change. The original password still works.`n$reason"
        }
        if (!(Test-GuestPassword $replacement.Password)) {
            throw 'Could not verify the new Ubuntu password.'
        }
    }
    [IO.File]::Replace($pending, $path, [NullString]::Value)
} catch {
    if ($recoverable -and (Test-Path -LiteralPath $pending)) {
        Write-Warning "Encrypted change retained at $pending. Run this script with -Resume."
    }
    throw
} finally { $lock.Dispose() }
"Updated and verified the Ubuntu tester password for $Name. Saved credential: $path"
