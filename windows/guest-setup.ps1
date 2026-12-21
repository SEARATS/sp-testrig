# Runs INSIDE the Test Rig VM (install-guest.ps1 sends it): Steam and the Visual C++ runtime from their official hosts,
# plus Python, Git and the .NET 8 SDK with -Dev. These installers do not require winget.
[CmdletBinding()]
param([switch]$Dev, [switch]$NonInteractive)
$ConfirmPreference = 'None'
# This file is copied into the guest without the host helper library.
if (!$NonInteractive) {
    $software = if ($Dev) { 'Steam, Visual C++, Git, Python, and .NET 8' } else { 'Steam and Visual C++' }
    Write-Host "Install $software on $env:COMPUTERNAME, create a public shortcut, set RemoteSigned machine policy, and remove C:\rig-run\dl."
    if ((Read-Host 'Proceed? [y/N]') -notin 'y','yes') { throw 'Cancelled. No changes made.' }
}
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$dl = 'C:\rig-run\dl'; New-Item -ItemType Directory -Force $dl | Out-Null

function Get-File($url, $name) { $p = Join-Path $dl $name; Invoke-WebRequest -Uri $url -OutFile $p -UseBasicParsing; $p }
function Step($title, [scriptblock]$body) {
    try { & $body; "{0,-14} ok" -f $title } catch { throw "${title}: $($_.Exception.Message)" }
}
function Install-Program([string]$file, [string]$arguments) {
    $process = Start-Process -FilePath $file -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -eq 3010) {
        Write-Warning "$(Split-Path -Leaf $file) requires a guest restart."
    } elseif ($process.ExitCode -ne 0) {
        throw "$(Split-Path -Leaf $file) returned exit code $($process.ExitCode)."
    }
}

$steamDir = Join-Path ${env:ProgramFiles(x86)} 'Steam'
$steamExe = Join-Path $steamDir 'steam.exe'
Step 'Steam' {
    if (-not (Test-Path -LiteralPath $steamExe -PathType Leaf)) {
        $f = Get-File 'https://cdn.cloudflare.steamstatic.com/client/installer/SteamSetup.exe' 'SteamSetup.exe'
        Install-Program $f '/S'
        if (-not (Test-Path -LiteralPath $steamExe -PathType Leaf)) { throw 'Steam Setup did not create steam.exe.' }
    }
}
Step 'SteamApps shortcut' {
    $steamApps = Join-Path $steamDir 'steamapps'
    New-Item -ItemType Directory -Path $steamApps -Force | Out-Null
    $desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut((Join-Path $desktop 'SteamApps.lnk'))
    $shortcut.TargetPath = $steamApps
    $shortcut.Save()
}
Step 'VC++ runtime' {
    # without it Sea Power's UI library (Noesis.dll) fails to load and the game shows a blank screen
    if (-not (Test-Path (Join-Path $env:WINDIR 'System32\vcruntime140_1.dll'))) {
        $f = Get-File 'https://aka.ms/vs/17/release/vc_redist.x64.exe' 'vc_redist.x64.exe'
        Install-Program $f '/install /quiet /norestart'
    }
}
if ($Dev) {
    Step 'git' {
        if (-not (Test-Path 'C:\Program Files\Git\cmd\git.exe')) {
            $rel = Invoke-RestMethod 'https://api.github.com/repos/git-for-windows/git/releases/latest' -Headers @{ 'User-Agent' = 'rats-test-rig' }
            $a = $rel.assets | Where-Object { $_.name -match '^Git-[\d.]+-64-bit\.exe$' } | Select-Object -First 1
            if (-not $a) { throw 'The latest Git for Windows release did not include an x64 installer.' }
            $f = Get-File $a.browser_download_url $a.name
            Install-Program $f '/VERYSILENT /NORESTART /NOCANCEL /SP-'
        }
    }
    Step 'Python' {
        if (-not (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Python313\python.exe'))) {
            $f = Get-File 'https://www.python.org/ftp/python/3.13.0/python-3.13.0-amd64.exe' 'python.exe'
            Install-Program $f ('/quiet InstallAllUsers=1 PrependPath=1 Include_test=0 TargetDir="{0}"' -f (Join-Path $env:ProgramFiles 'Python313'))
        }
    }
    Step '.NET 8 SDK' {
        if (-not (Test-Path (Join-Path $env:ProgramFiles 'dotnet\sdk\8.*'))) {
            $f = Get-File 'https://aka.ms/dotnet/8.0/dotnet-sdk-win-x64.exe' 'dotnet-sdk.exe'
            Install-Program $f '/install /quiet /norestart'
        }
    }
}
# a fresh Windows blocks every script; testers run the rig's helper scripts inside the VM too
# It sets the policy, then throws "overridden by a more specific scope" because this script itself runs with Bypass
try { Set-ExecutionPolicy RemoteSigned -Scope LocalMachine -Force } catch [System.Security.SecurityException] { }
# The download directory has a fixed location under the guest's rig directory.
$resolvedDl = (Resolve-Path -LiteralPath $dl).ProviderPath
if ($resolvedDl -eq 'C:\rig-run\dl') { Remove-Item -LiteralPath $resolvedDl -Recurse -Force -ErrorAction SilentlyContinue }
"{0,-14} {1}" -f 'steam.exe', (Test-Path -LiteralPath $steamExe -PathType Leaf)
