# R.A.T.S. Test Rig: starts, steers and quits the game for a test, inside the test VM. See docs/agent-testing.md.
#
#   game.ps1 front            bring the game to the front once
#   game.ps1 ignore           after a start made another way (Keel's Restart, steam://): click the version question
#   game.ps1 start            launch, wait for the main menu, close the News window
#   game.ps1 encyclopedia     main menu -> ENCYCLOPEDIA, wait for the Unit Reference window
#   game.ps1 mission          main menu -> SCENARIOS > Intro > 01 Red Sea Breakout, past the briefing, paused
#   game.ps1 leave-mission    from a running mission back to the main menu (no save)
#   game.ps1 leave-encyclopedia  from the Encyclopedia back to the main menu
#   game.ps1 quit             closes the game window (as Alt+F4, no menu clicks), waits until the process is gone
#
# Click positions are shot pixels of the 0.9.x menus on a 16:9 main monitor (see g.ps1); check them on a shot after a game update.
[CmdletBinding()]
param([string]$cmd, [switch]$NonInteractive)
if (!$cmd) { throw 'Supply a game command.' }
if ($NonInteractive) { $ConfirmPreference = 'None' }
$g = Join-Path $PSScriptRoot 'g.ps1'
# Menu steps need the running game; 'start' is the only command that works without it.
if ($cmd -ne 'start' -and -not (Get-Process 'Sea Power' -EA SilentlyContinue)) { 'NO INPUT SENT: Sea Power is not running'; exit 2 }
# the game folder: SEAPOWER_DIR, else Sea Power in Steam's library (Steam's registry entry, then every library in libraryfolders.vdf)
function Find-SeaPower {
    if ($env:SEAPOWER_DIR) { return $env:SEAPOWER_DIR }
    $steam = (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -EA SilentlyContinue).InstallPath
    if (-not $steam) { $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -EA SilentlyContinue).SteamPath }
    $libs = @($steam)
    $vdf = Join-Path "$steam" 'steamapps\libraryfolders.vdf'
    if (Test-Path $vdf) { $libs += Select-String -Path $vdf -Pattern '"path"\s+"(.+)"' | ForEach-Object { $_.Matches[0].Groups[1].Value -replace '\\\\', '\' } }
    foreach ($l in $libs) { $d = Join-Path "$l" 'steamapps\common\Sea Power'; if (Test-Path (Join-Path $d 'Sea Power.exe')) { return $d } }
    throw 'Sea Power not found: set SEAPOWER_DIR to the game folder'
}
$Game = Find-SeaPower
# This folder is copied into the guest on its own.
if (!$NonInteractive -and $cmd -in 'start','quit','leave-mission') {
    $effect = switch ($cmd) {
        start { 'Start Sea Power with the enabled mods and dismiss the version question.' }
        quit { 'Close Sea Power. Unsaved work may be lost.' }
        'leave-mission' { 'Leave the mission without saving.' }
    }
    $target = @(Get-Process 'Sea Power' -ErrorAction SilentlyContinue | ForEach-Object Id)
    Write-Host "$env:COMPUTERNAME, $Game. $effect"
    if ((Read-Host 'Proceed? [y/N]') -notin 'y','yes') { throw 'Cancelled. No changes made.' }
    $current = @(Get-Process 'Sea Power' -ErrorAction SilentlyContinue | ForEach-Object Id)
    if ((Find-SeaPower) -ne $Game -or ($target -join ',') -ne ($current -join ',')) { throw 'Game target changed. Review and retry.' }
}
$Log = Join-Path $Game 'BepInEx\LogOutput.log'
$Logs = Join-Path $Game 'Sea Power_Data\Logs'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -Namespace GD0 -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' -EA SilentlyContinue
[GD0.Dpi]::SetProcessDPIAware() | Out-Null
# shot pixels to screen pixels for the pixel scans below
$Scale = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width / 1920

function Wait-Until([scriptblock]$cond, [int]$max) {
    $t0 = Get-Date
    while (-not (& $cond) -and ((Get-Date) - $t0).TotalSeconds -lt $max) { Start-Sleep 1 }
}
# The lowest menu button in a column (shot pixels): buttons are lighter grey bands on the darker menu panel.
function Find-LastButton([int]$x, [int]$y0, [int]$y1) {
    Add-Type -AssemblyName System.Drawing
    Add-Type -Namespace GD -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' -EA SilentlyContinue
    [GD.Dpi]::SetProcessDPIAware() | Out-Null
    $h = [int](($y1 - $y0) * $Scale)
    $bmp = New-Object System.Drawing.Bitmap 1, $h
    $gr = [System.Drawing.Graphics]::FromImage($bmp); $gr.CopyFromScreen([int]($x * $Scale), [int]($y0 * $Scale), 0, 0, (New-Object System.Drawing.Size 1, $h))
    $last = $null; $run = 0
    for ($i = 0; $i -lt $h; $i++) {
        $c = $bmp.GetPixel(0, $i); $l = ($c.R + $c.G + $c.B) / 3
        if ($l -ge 48 -and $l -le 80) { $run++; if ($run -ge 20) { $last = $y0 + [int](($i - 10) / $Scale) } } else { $run = 0 }
    }
    $last
}
function LogHas([string]$text) { Select-String -Path $Log -SimpleMatch $text -Quiet }

# The version question's Ignore button (shot pixels): a grey band 8-30 px high that the dialog's own colour (about 46) closes
# below. Find-LastButton took the sky under the dialog for a button (it has the same greys).
function Find-DialogButton([int]$x, [int]$y0, [int]$y1) {
    Add-Type -AssemblyName System.Drawing
    Add-Type -Namespace GD2 -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' -EA SilentlyContinue
    [GD2.Dpi]::SetProcessDPIAware() | Out-Null
    $h = [int](($y1 - $y0) * $Scale)
    $bmp = New-Object System.Drawing.Bitmap 1, $h
    [System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen([int]($x * $Scale), [int]($y0 * $Scale), 0, 0, (New-Object System.Drawing.Size 1, $h))
    $found = $null; $start = -1
    for ($i = 0; $i -lt $h; $i++) {
        $c = $bmp.GetPixel(0, $i); $l = ($c.R + $c.G + $c.B) / 3
        if ($l -ge 52 -and $l -le 70) { if ($start -lt 0) { $start = $i } }
        else {
            $len = ($i - $start) / $Scale
            if ($start -ge 0 -and $len -ge 8 -and $len -le 30 -and $l -ge 40 -and $l -le 50) { $found = $y0 + [int](($start + $i) / (2 * $Scale)) }
            $start = -1
        }
    }
    $found
}

# HOW TO KNOW THE VERSION QUESTION IS UP AND CLICKABLE (it stood unclicked several times):
# Keel logs "The game's mod version dialog is shown with Keel's list." to BepInEx\LogOutput.log the moment the game opens it (Keel
# rewrites its text then). LogOutput.log is new each start, so: written after $since + that line = the dialog is on screen now.
# The game's own session log says 'CheckCompatability' much later or not at all - do not wait on that. No such line by the time the
# load screen ends ('ExecuteLoadScreen completed') = no dialog this start. Ignore sits at the right of the button row; the row moves
# with the list length (y 627 with 2 code mods, 653-660 with 6), so it is found by Find-LastButton, with 627..660 tried as fallback.
# Keel 0.8.1+ may answer the question itself (setting Loading.VersionQuestion, default Auto): then it logs "mod version question was
# skipped" and no dialog comes. A row about the dialog's look needs VersionQuestion = Ask in BepInEx\config\dev.sewerlabs.seapowerkeel.cfg first.
function Click-VersionQuestion([datetime]$since, [int]$max) {
    $marker = "mod version dialog is shown"
    $skipped = "mod version question was skipped"
    Wait-Until { ((Get-Item $Log -EA SilentlyContinue).LastWriteTime -gt $since -and ((LogHas $marker) -or (LogHas $skipped))) -or
                 ((Get-ChildItem $Logs -Filter '*session*.html' | Sort LastWriteTime | Select -Last 1 | ForEach-Object {
                     $_.LastWriteTime -gt $since -and (Select-String -Path $_.FullName -SimpleMatch 'ExecuteLoadScreen completed' -Quiet) })) } $max
    if ((Get-Item $Log).LastWriteTime -gt $since -and (LogHas $skipped) -and -not (LogHas $marker)) { "version question skipped by Keel (VersionQuestion)"; return }
    if (-not ((Get-Item $Log).LastWriteTime -gt $since -and (LogHas $marker))) { "no version question this start"; return }
    Start-Sleep -Milliseconds 1500
    # A picture of the dialog BEFORE it is clicked away: what it shows is often a test row (Keel's list, the top bar
    # "MESSAGE · R.A.T.S. KEEL"); the log line only proves it was up.
    # The game may not be in front (someone was in another window when it opened): bring it forward first, else g.ps1 sends nothing
    # and the start waits forever behind the dialog.
    Bring-Front | Out-Null
    $shot = & $g -NonInteractive shot versionq 600 380 720 320
    if ("$shot" -match 'NO SHOT') { "version question: no picture ($shot)" } else { "version question: picture $env:TEMP\sea-power-shots\s_versionq.png" }
    $y = Find-DialogButton 1066 560 720
    if (-not $y) { $y = 627 }
    for ($try = 1; $try -le 3; $try++) {
        $out = & $g -NonInteractive click 1066 $y
        if ("$out" -notmatch 'NO INPUT SENT') { "version question: Ignore clicked (y $y)"; return }
        "version question: $out - bringing the game forward (try $try)"
        Bring-Front | Out-Null
        Start-Sleep 1
    }
    "VERSION QUESTION NOT CLICKED: the game stayed behind another window - click Ignore by hand or run game.ps1 front, then game.ps1 ignore"
}

# Brings the game window forward (an Alt press lets SetForegroundWindow pass).
function Bring-Front {
    Add-Type -Namespace GF -Name W -MemberDefinition '[DllImport("user32.dll")] public static extern void keybd_event(byte v, byte s, uint f, UIntPtr e); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();' -EA SilentlyContinue
    $p = Get-Process 'Sea Power' -EA SilentlyContinue | Select-Object -First 1
    if (-not $p) { return $false }
    if ([GF.W]::GetForegroundWindow() -eq $p.MainWindowHandle) { return $true }
    [GF.W]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [GF.W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null; [GF.W]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 300
    return ([GF.W]::GetForegroundWindow() -eq $p.MainWindowHandle)
}

switch ($cmd) {
  'start' {
    $t0 = Get-Date
    # A game copy outside Steam's library (a second install for the beta, a Flotilla copy) carries steam_appid.txt: it is started
    # from its own exe, so Steam does not start its library copy instead. SEAPOWER_DIR names that folder.
    if ($env:SEAPOWER_DIR -and (Test-Path (Join-Path $env:SEAPOWER_DIR 'steam_appid.txt'))) {
        Start-Process (Join-Path $env:SEAPOWER_DIR 'Sea Power.exe') -WorkingDirectory $env:SEAPOWER_DIR
    } else {
        Start-Process 'steam://rungameid/1286220'
    }
    # Since 0.9.0 the game asks at EVERY start about mods not declared for its version, and waits for a click (always click
    # it: a test must never leave the game standing in that dialog). Ignore keeps them on.
    Click-VersionQuestion $t0 240

    # Main menu up: Keel logs "Mods menu: Restart button ... ready" once its mods have started (seconds after the menu shows);
    # the game's session log says 'ExecuteLoadScreen completed' much later. Either one ends the wait.
    Wait-Until { ((Get-Item $Log -EA SilentlyContinue).LastWriteTime -gt $t0 -and (LogHas 'Mods menu: Restart button')) -or
                 ((Get-ChildItem $Logs -Filter '*session*.html' | Sort LastWriteTime | Select -Last 1 | ForEach-Object {
                     $_.LastWriteTime -gt $t0 -and (Select-String -Path $_.FullName -SimpleMatch 'ExecuteLoadScreen completed' -Quiet) })) } 240
    Start-Sleep 2
    & $g -NonInteractive click 1249 349          # News window: close
    Start-Sleep 1
    "main menu after $([int]((Get-Date) - $t0).TotalSeconds) s"
  }
  'front' {                     # Windows will not hand the focus over while someone works in
                                # another window, so the driver refuses ("not in front"). An Alt press lets SetForegroundWindow pass.
    Add-Type -Namespace GF -Name W -MemberDefinition '[DllImport("user32.dll")] public static extern void keybd_event(byte v, byte s, uint f, UIntPtr e); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();' -EA SilentlyContinue
    $p = Get-Process 'Sea Power' | Select-Object -First 1
    [GF.W]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [GF.W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null; [GF.W]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 300
    "game in front: $([GF.W]::GetForegroundWindow() -eq $p.MainWindowHandle)"
  }
  'ignore' {                    # after any start you made yourself: waits for the version question and clicks Ignore
    Click-VersionQuestion (Get-Process 'Sea Power').StartTime 240
  }
  'encyclopedia' {
    & $g -NonInteractive click 118 272
    Wait-Until { LogHas 'missions/demo/encyclopediamission.ini' } 120
    Start-Sleep 6
    'Encyclopedia open'
  }
  'mission' {
    # The session log has one 'ExecuteLoadScreen completed' for the start-up and one more per mission load.
    $f = Get-ChildItem $Logs -Filter '*session*.html' | Sort LastWriteTime | Select -Last 1
    $before = @(Select-String -Path $f.FullName -SimpleMatch 'ExecuteLoadScreen completed').Count
    & $g -NonInteractive click 96 134;  Start-Sleep 2       # SCENARIOS
    & $g -NonInteractive click 150 242; Start-Sleep -Milliseconds 1500     # Intro Scenarios
    & $g -NonInteractive click 394 270; Start-Sleep 1       # 01 Red Sea Breakout
    & $g -NonInteractive click 555 999                      # Play
    Wait-Until { LogHas "Roster for mission 'missions/intro" } 150
    # The briefing only shows once the load screen is done (up to about 3 minutes); a click before that is lost.
    Wait-Until { @(Select-String -Path $f.FullName -SimpleMatch 'ExecuteLoadScreen completed').Count -gt $before } 300
    Start-Sleep 4
    & $g -NonInteractive click 1569 1034; Start-Sleep 8     # briefing: Play
    & $g -NonInteractive key space                          # pause
    'mission running (paused)'
  }
  'leave-mission' {
    & $g -NonInteractive click 40 10; Start-Sleep -Milliseconds 400      # the map's title bar: takes keyboard focus back from a mod window, clicks nothing
    & $g -NonInteractive key esc; Start-Sleep -Milliseconds 1200
    # Pause menu: Exit is the LAST button, and mods add entries above it,
    # so find the lowest button in the column instead of clicking a fixed spot (622 is now Send Debug Report).
    $exitY = Find-LastButton 300 560 900     # x=300: left of the button text
    if (-not $exitY) { 'pause menu Exit not found - stopped (check with a shot)'; break }
    & $g -NonInteractive click 380 $exitY; Start-Sleep 2    # pause menu: Exit
    & $g -NonInteractive click 555 999; Start-Sleep 2       # after-action report: Exit
    & $g -NonInteractive click 1135 677                     # Confirm Exit: Accept (no save)
    Start-Sleep 14
    'back at the main menu (check with a shot)'
  }
  'leave-encyclopedia' {
    & $g -NonInteractive key esc; Start-Sleep -Milliseconds 1200
    & $g -NonInteractive click 380 402; Start-Sleep -Milliseconds 1500     # pause menu: Exit
    & $g -NonInteractive click 1130 589                     # Confirm: Accept
    Start-Sleep 14
    'back at the main menu (check with a shot)'
  }
  'quit' {
    # No menu clicks: mods add main-menu entries (Mod Manager, Alternative Mods), so a fixed EXIT position lands on CREDITS.
    # A window close is the same as Alt+F4: Unity quits normally, wherever the menu items are. Only from the main menu.
    $p = Get-Process 'Sea Power' -EA SilentlyContinue
    if ($p) { $p.CloseMainWindow() | Out-Null }
    Wait-Until { -not (Get-Process 'Sea Power' -EA SilentlyContinue) } 60
    "running: $([bool](Get-Process 'Sea Power' -EA SilentlyContinue))"
  }
}
