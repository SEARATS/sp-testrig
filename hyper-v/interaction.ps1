# Dot-source from host entry points. Nested work runs under the outer decision.
# Suppress automatic cmdlet confirmations, including a caller's low threshold.
$ConfirmPreference = 'None'

function Confirm-RigAction([string]$Plan, [switch]$NonInteractive) {
    Write-Host $Plan
    if ($NonInteractive) { return }
    $answer = Read-Host 'Proceed? [y/N]'
    if ($answer -notin 'y','yes') { throw 'Cancelled. No changes made.' }
}

function Assert-RigUnchanged($Expected, $Current, [string]$What) {
    if ($null -eq $Expected -and $null -eq $Current) { return }
    if ($null -eq $Expected -or $null -eq $Current -or
        (ConvertTo-Json -InputObject $Expected -Depth 6 -Compress) -cne
        (ConvertTo-Json -InputObject $Current -Depth 6 -Compress)) {
        throw "$What changed. Stop and review the target and options before retrying."
    }
}

function Get-RigTarget([string]$Name, $ExpectedId) {
    $found = @(Get-VM -Name ([WildcardPattern]::Escape($Name)) | Where-Object Name -eq $Name)
    if ($found.Count -ne 1 -or ($ExpectedId -and $found[0].Id -ne $ExpectedId)) {
        throw "Expected one VM named $Name with the reviewed identity. Check the registration before retrying."
    }
    $found[0]
}

# Snapshot metadata only. Large disk and ISO checksums belong after acceptance.
function Get-RigFileState([string[]]$Paths) {
    foreach ($path in $Paths) {
        if ($path -and (Test-Path -LiteralPath $path)) {
            $item = Get-Item -LiteralPath $path -Force
            "$($item.FullName)|$($item.Length)|$($item.LastWriteTimeUtc.Ticks)"
        }
    }
}

function Read-RigPassword {
    $password = Read-Host 'New password for tester' -AsSecureString
    if (!$password -or !$password.Length) { throw 'The tester password cannot be empty.' }
    $again = Read-Host 'Confirm the tester password' -AsSecureString
    if (![string]::Equals([Net.NetworkCredential]::new('', $password).Password,
            [Net.NetworkCredential]::new('', $again).Password, [StringComparison]::Ordinal)) {
        throw 'The passwords do not match.'
    }
    $password
}
