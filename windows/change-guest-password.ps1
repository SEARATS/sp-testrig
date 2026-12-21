# Run on the Hyper-V host as the Windows user who built the rig. The VM must be running.
# -NonInteractive requires a SecureString -NewPassword or a pending change with -Resume.
[CmdletBinding(DefaultParameterSetName = 'Change')]
param(
    [string]$Name = 'RatsTestRig',
    [string]$Root = (Join-Path $HOME 'RatsTestRig'),
    [Parameter(ParameterSetName = 'Change')][securestring]$NewPassword,
    [Parameter(ParameterSetName = 'Resume')][switch]$Resume,
    [switch]$NonInteractive
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\hyper-v\interaction.ps1"
if (!$Resume -and !$NewPassword -and $NonInteractive) { throw 'Supply -NewPassword as a SecureString or use -Resume.' }
if ($PSBoundParameters.ContainsKey('NewPassword') -and !$NewPassword.Length) { throw 'The new password cannot be empty.' }

$vm = Get-RigTarget $Name
if ($vm.State -ne 'Running') { throw "Expected one running VM named '$Name'." }
$vmId = $vm.Id
$path = (Get-Item -LiteralPath (Join-Path $Root "$Name-credential.xml")).FullName
$pending = "$path.pending"
if ($Resume -ne (Test-Path -LiteralPath $pending)) { throw 'Use -Resume only when a pending change exists.' }
$before = Get-RigFileState @($path,$pending)
$action = if ($Resume) { 'Resume the pending change to' } else { 'Change' }
Confirm-RigAction "$action the tester password on Windows $Name ($($vm.Id)) and update automatic sign-in if enabled. Replace $path after verification." -NonInteractive:$NonInteractive
if (!$Resume -and !$NewPassword) { $NewPassword = Read-RigPassword }
if ((Get-RigTarget $Name $vm.Id).State -ne 'Running') { throw "Restart $Name and review the password change." }

$updateGuest = {
    param([securestring]$Password, [bool]$UpdateAccount)
    $ErrorActionPreference = 'Stop'
    $winlogon = Get-Item 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $autoLogon = $winlogon.GetValue('AutoAdminLogon') -eq '1' -and $winlogon.GetValue('DefaultUserName') -eq 'tester'
    if ($autoLogon -and -not ('RigAutoLogonSecret' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security;

public static class RigAutoLogonSecret {
    [StructLayout(LayoutKind.Sequential)]
    private struct LsaString {
        public ushort Length;
        public ushort MaximumLength;
        public IntPtr Buffer;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct LsaObjectAttributes {
        public uint Length;
        public IntPtr RootDirectory;
        public IntPtr ObjectName;
        public uint Attributes;
        public IntPtr SecurityDescriptor;
        public IntPtr SecurityQualityOfService;
    }

    [DllImport("advapi32.dll")]
    private static extern uint LsaOpenPolicy(IntPtr system, ref LsaObjectAttributes attributes, uint access, out IntPtr handle);
    [DllImport("advapi32.dll")]
    private static extern uint LsaStorePrivateData(IntPtr handle, ref LsaString key, ref LsaString value);
    [DllImport("advapi32.dll")]
    private static extern uint LsaNtStatusToWinError(uint status);
    [DllImport("advapi32.dll")]
    private static extern uint LsaClose(IntPtr handle);

    public static void SetPassword(SecureString password) {
        const uint PolicyCreateSecret = 0x20;
        const string SecretName = "DefaultPassword";
        var attributes = new LsaObjectAttributes();
        IntPtr policy;
        uint status = LsaOpenPolicy(IntPtr.Zero, ref attributes, PolicyCreateSecret, out policy);
        if (status != 0) throw new Win32Exception((int)LsaNtStatusToWinError(status));

        var key = new LsaString();
        var value = new LsaString();
        try {
            key.Buffer = Marshal.StringToHGlobalUni(SecretName);
            key.Length = (ushort)(SecretName.Length * 2);
            key.MaximumLength = (ushort)(key.Length + 2);
            value.Length = checked((ushort)(password.Length * 2));
            value.MaximumLength = checked((ushort)(value.Length + 2));
            value.Buffer = Marshal.SecureStringToGlobalAllocUnicode(password);
            status = LsaStorePrivateData(policy, ref key, ref value);
            if (status != 0) throw new Win32Exception((int)LsaNtStatusToWinError(status));
        } finally {
            if (value.Buffer != IntPtr.Zero) Marshal.ZeroFreeGlobalAllocUnicode(value.Buffer);
            if (key.Buffer != IntPtr.Zero) Marshal.FreeHGlobal(key.Buffer);
            LsaClose(policy);
        }
    }
}
'@
    }
    if ($UpdateAccount) { Set-LocalUser -Name 'tester' -Password $Password }
    if ($autoLogon) {
        [RigAutoLogonSecret]::SetPassword($Password)
        # Winlogon can fall back to this plaintext value on older installations.
        if ($winlogon.GetValueNames() -contains 'DefaultPassword') {
            Remove-ItemProperty -LiteralPath $winlogon.PSPath -Name 'DefaultPassword'
        }
    }
}

$session = $null
$staged = $false
$keepPending = $false
# A second invocation must not resume a change that is still in progress.
$lock = [IO.FileStream]::new("$path.lock", [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
try {
    Assert-RigUnchanged $before (Get-RigFileState @($path,$pending)) 'The credential or pending change'
    if (Test-Path -LiteralPath (Join-Path (Join-Path $Root $Name) 'disk-switch.json')) {
        throw 'Finish the interrupted clean-copy operation before changing the password.'
    }
    $current = Import-Clixml -LiteralPath $path
    if ($current -isnot [pscredential] -or $current.GetNetworkCredential().UserName -ne 'tester') {
        throw "Expected a saved tester credential at $path."
    }
    $updateAccount = $true
    if ($Resume) {
        $replacement = Import-Clixml -LiteralPath $pending
        if ($replacement -isnot [pscredential] -or $replacement.UserName -ne $current.UserName) {
            throw "Expected a pending credential for the same tester account at $pending."
        }
        try { $session = New-PSSession -VMId $vmId -Credential $current }
        catch {
            $session = New-PSSession -VMId $vmId -Credential $replacement
            $updateAccount = $false
        }
    } else {
        if (Test-Path -LiteralPath $pending) { throw 'A pending password change exists. Run this script with -Resume to finish it.' }
        $replacement = [pscredential]::new($current.UserName, $NewPassword)
        if ($replacement.GetNetworkCredential().Password -ceq $current.GetNetworkCredential().Password) {
            throw 'Choose a password different from the current password.'
        }
        # Stage the DPAPI-encrypted credential before making any change in the guest.
        $replacement | Export-Clixml -LiteralPath $pending -NoClobber
        $staged = $true
        $session = New-PSSession -VMId $vmId -Credential $current
    }
    try {
        Invoke-Command -Session $session -ScriptBlock $updateGuest -ArgumentList $replacement.Password, $updateAccount
        Invoke-Command -VMId $vmId -Credential $replacement -ScriptBlock { }
        [IO.File]::Replace($pending, $path, [NullString]::Value)
    } catch {
        $failure = $_
        try {
            $oldPasswordWorks = $true
            try { Invoke-Command -VMId $vmId -Credential $current -ScriptBlock { } }
            catch { $oldPasswordWorks = $false }
            Invoke-Command -Session $session -ScriptBlock $updateGuest -ArgumentList $current.Password, (-not $oldPasswordWorks)
            Invoke-Command -VMId $vmId -Credential $current -ScriptBlock { }
        } catch {
            $keepPending = $true
            Write-Warning "Could not verify rollback. The original XML and encrypted candidate at $pending are available for recovery. $($_.Exception.Message)" -WarningAction Continue
        }
        throw $failure
    }
} finally {
    try {
        if ($session) { Remove-PSSession $session -ErrorAction SilentlyContinue }
        if ($staged -and -not $keepPending -and (Test-Path -LiteralPath $pending)) {
            Remove-Item -LiteralPath $pending -Force
        }
    } finally { $lock.Dispose() }
}
"Updated the tester password and verified PowerShell Direct. Credential file: $path"
