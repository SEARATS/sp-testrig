# R.A.T.S. Test Rig game driver: screenshots, mouse and keys for the running game. Run it INSIDE the test VM (or on a PC whose
# owner said yes for this test): it moves the real mouse. See docs/agent-testing.md.
#
# Coordinates are SHOT pixels: the main monitor is shot at 1920x1080 whatever its size, so a 4K screen has 2 screen pixels per
# shot pixel ($Scale). Screenshots go to $env:TEMP\sea-power-shots.
#
#   g.ps1 shot NAME [X Y W H]   whole main monitor at 1920x1080, or a region at full resolution (a zoom)
#   g.ps1 burst NAME N MS [X Y W H] [-After TEXT]   N shots MS apart in one go (animations): s_NAME_00.png ...;
#                               -After waits (up to 300 s) for TEXT (match the full log prefix, e.g. 'Keel] Menu cards: What''s new splits': plain words also turn up in logged CHANGELOG lines) in BepInEx\LogOutput.log first, then shoots at once
#   g.ps1 click X Y | rclick X Y | dclick X Y | move X Y | wheel X Y DELTA
#   g.ps1 drag X1 Y1 X2 Y2      press, move in 20 steps, release (window drags, splitters)
#   g.ps1 key NAME [N]          esc enter tab back space up down left right del home end
#   g.ps1 type TEXT             SendKeys syntax
#   g.ps1 cursor                the shape of the mouse cursor now (arrow, size-we, size-ns, ...)
[CmdletBinding()]
param([string]$cmd, [string]$a1, [string]$a2, [string]$a3, [string]$a4, [string]$a5, [string]$a6, [string]$a7, [string]$After, [switch]$NonInteractive)
if ($NonInteractive) { $ConfirmPreference = 'None' }
if (!$cmd) { throw 'Supply a screenshot, cursor, or input command.' }
if ($cmd -in 'key','type','move','click','dclick','rclick','drag','wheel','burst' -and !$a1) { throw "Missing input for $cmd." }
if ($cmd -in 'move','click','dclick','rclick','drag','wheel','burst' -and !$a2) { throw "Missing second argument for $cmd." }
if ($cmd -in 'drag','wheel','burst' -and !$a3) { throw "Missing third argument for $cmd." }
if ($cmd -eq 'drag' -and !$a4) { throw 'Supply a drag destination.' }

$Shots = Join-Path $env:TEMP 'sea-power-shots'
New-Item -ItemType Directory -Force $Shots | Out-Null

Add-Type @"
using System; using System.Runtime.InteropServices;
public class GameInput {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, int d, UIntPtr e);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte sc, uint f, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint c, uint t);
  [StructLayout(LayoutKind.Sequential)] public struct CURSORINFO { public int cbSize; public int flags; public IntPtr hCursor; public int x; public int y; }
  [DllImport("user32.dll")] public static extern bool GetCursorInfo(ref CURSORINFO ci);
  [DllImport("user32.dll")] public static extern IntPtr LoadCursor(IntPtr inst, int id);
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  // The game's window on the main monitor. Process.MainWindowHandle is not it once Pop-Out opens its second
  // window (on another monitor): .NET may then name that one.
  public static IntPtr MainScreenWindow(uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => {
      uint p; GetWindowThreadProcessId(h, out p); RECT r;
      if (p == pid && IsWindowVisible(h) && GetWindowRect(h, out r) && r.L <= 10 && r.T <= 10 && r.R > 10 && r.B > 10) { found = h; return false; }
      return true; }, IntPtr.Zero);
    return found;
  }
}
"@
# Without this the capture is DPI-virtualised and misses the game's UI.
[GameInput]::SetProcessDPIAware() | Out-Null
Add-Type -AssemblyName System.Windows.Forms
$Screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$Scale = $Screen.Width / 1920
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

function P([string]$v) { [int]([double]$v * $Scale) }
# Every input goes through Focus. No game, or the game not in front (he is using another window): send NOTHING and stop,
# so clicks and keys never land on the desktop or another app .
function Focus {
  $p = Get-Process 'Sea Power' -EA SilentlyContinue | Select-Object -First 1
  if (-not $p) { Write-Output 'NO INPUT SENT: Sea Power is not running'; exit 2 }
  $w = [GameInput]::MainScreenWindow([uint32]$p.Id); if ($w -eq [IntPtr]::Zero) { $w = $p.MainWindowHandle }
  [GameInput]::SetForegroundWindow($w) | Out-Null; Start-Sleep -Milliseconds 250
  if ([GameInput]::GetForegroundWindow() -ne $w) { Write-Output 'NO INPUT SENT: the game is not in front'; exit 3 }
}
function Button([uint32]$down, [uint32]$up) { [GameInput]::mouse_event($down,0,0,0,[UIntPtr]::Zero); Start-Sleep -Milliseconds 60; [GameInput]::mouse_event($up,0,0,0,[UIntPtr]::Zero) }
function Key([byte]$vk) { $sc = [byte][GameInput]::MapVirtualKey($vk,0); [GameInput]::keybd_event($vk,$sc,0,[UIntPtr]::Zero); Start-Sleep -Milliseconds 50; [GameInput]::keybd_event($vk,$sc,2,[UIntPtr]::Zero); Start-Sleep -Milliseconds 50 }
$keys = @{ esc=0x1B; enter=0x0D; tab=0x09; back=0x08; space=0x20; up=0x26; down=0x28; left=0x25; right=0x27; del=0x2E; home=0x24; end=0x23; insert=0x2D }

switch ($cmd) {
  'burst' {
    # An animation, frame by frame: the frames are kept in memory while shooting and saved after, so the spacing holds.
    Add-Type -AssemblyName System.Drawing
    # -After first: the burst may be started before the game itself (it then waits for the game and the line).
    if ($After) {
      $log = Join-Path (Find-SeaPower) 'BepInEx\LogOutput.log'; $t0 = Get-Date
      # Reads only what the log gained since the last look.
      # A log older than this burst does not count: it is the last start's, and BepInEx writes a new one at each start.
      $pos = 0L; $hit = $false
      while (-not $hit -and ((Get-Date) - $t0).TotalSeconds -lt 300) {
        $fi = Get-Item $log -EA SilentlyContinue
        if ($fi -and $fi.CreationTime -lt $t0 -and $fi.LastWriteTime -lt $t0) { Start-Sleep -Milliseconds 100; continue }
        try {
          $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
          if ($fs.Length -lt $pos) { $pos = 0L }
          $fs.Seek($pos, 'Begin') | Out-Null
          $sr = New-Object IO.StreamReader($fs); $chunk = $sr.ReadToEnd(); $pos = $fs.Position; $sr.Close()
          if ($chunk.Contains($After)) { $hit = $true }
        } catch { }
        if (-not $hit) { Start-Sleep -Milliseconds 30 }
      }
      if (-not $hit) { Write-Output "NO SHOT: '$After' not in the log within 300 s"; exit 4 }
    }
    $gp = Get-Process 'Sea Power' -EA SilentlyContinue | Select-Object -First 1
    if (-not $gp) { Write-Output 'NO SHOT: Sea Power is not running'; exit 2 }
    $gw = [GameInput]::MainScreenWindow([uint32]$gp.Id); if ($gw -eq [IntPtr]::Zero) { $gw = $gp.MainWindowHandle }
    if ([GameInput]::GetForegroundWindow() -ne $gw) { Write-Output 'NO SHOT: the game is not in front'; exit 3 }
    $n = [int]$a2; $ms = [int]$a3
    if ($a4) { $x = P $a4; $y = P $a5; $w = P $a6; $h = P $a7 } else { $x = 0; $y = 0; $w = $Screen.Width; $h = $Screen.Height }
    $frames = @(); $sw = [Diagnostics.Stopwatch]::StartNew()
    for ($i = 0; $i -lt $n; $i++) {
      $bmp = New-Object System.Drawing.Bitmap $w, $h
      [System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen($x, $y, 0, 0, (New-Object System.Drawing.Size $w, $h))
      $frames += ,@($bmp, $sw.ElapsedMilliseconds)
      while ($sw.ElapsedMilliseconds -lt ($i + 1) * $ms) { Start-Sleep -Milliseconds 5 }
    }
    $name = if ($a1) { $a1 } else { 'burst' }
    for ($i = 0; $i -lt $frames.Count; $i++) {
      $b = $frames[$i][0]; if (-not $a4) { $b = New-Object System.Drawing.Bitmap $b, 1920, 1080 }
      $out = Join-Path $Shots ("s_{0}_{1:D2}.png" -f $name, $i); $b.Save($out)
      "{0}  +{1} ms" -f $out, $frames[$i][1]
    }
  }
  'shot' {
    # Only the game, never other windows (a desktop grab can catch a private chat).
    $gp = Get-Process 'Sea Power' -EA SilentlyContinue | Select-Object -First 1
    $gw = if ($gp) { [GameInput]::MainScreenWindow([uint32]$gp.Id) } else { [IntPtr]::Zero }
    if ($gw -eq [IntPtr]::Zero -and $gp) { $gw = $gp.MainWindowHandle }
    if (-not $gp -or [GameInput]::GetForegroundWindow() -ne $gw) { Write-Output 'NO SHOT: the game is not in front'; exit 3 }
    Add-Type -AssemblyName System.Drawing
    $name = if ($a1) { $a1 } else { 'cur' }
    $out = Join-Path $Shots "s_$name.png"
    if ($a2) { $x = P $a2; $y = P $a3; $w = P $a4; $h = P $a5 } else { $x = 0; $y = 0; $w = $Screen.Width; $h = $Screen.Height }
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    [System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen($x, $y, 0, 0, (New-Object System.Drawing.Size $w, $h))
    if (-not $a2) { $bmp = New-Object System.Drawing.Bitmap $bmp, 1920, 1080 }
    $bmp.Save($out); $out
  }
  'move'   { [GameInput]::SetCursorPos((P $a1), (P $a2)) | Out-Null }
  'click'  { Focus; [GameInput]::SetCursorPos((P $a1), (P $a2)) | Out-Null; Start-Sleep -Milliseconds 120; Button 2 4 }
  'rclick' { Focus; [GameInput]::SetCursorPos((P $a1), (P $a2)) | Out-Null; Start-Sleep -Milliseconds 120; Button 8 16 }
  'dclick' { Focus; [GameInput]::SetCursorPos((P $a1), (P $a2)) | Out-Null; Start-Sleep -Milliseconds 120; Button 2 4; Start-Sleep -Milliseconds 70; Button 2 4 }
  'drag' {
    Focus; $x1 = P $a1; $y1 = P $a2; $x2 = P $a3; $y2 = P $a4
    [GameInput]::SetCursorPos($x1, $y1) | Out-Null; Start-Sleep -Milliseconds 150
    [GameInput]::mouse_event(2,0,0,0,[UIntPtr]::Zero); Start-Sleep -Milliseconds 150
    for ($i = 1; $i -le 20; $i++) { [GameInput]::SetCursorPos([int]($x1 + ($x2 - $x1) * $i / 20), [int]($y1 + ($y2 - $y1) * $i / 20)) | Out-Null; Start-Sleep -Milliseconds 30 }
    Start-Sleep -Milliseconds 150; [GameInput]::mouse_event(4,0,0,0,[UIntPtr]::Zero)
  }
  'wheel'  { Focus; [GameInput]::SetCursorPos((P $a1), (P $a2)) | Out-Null; Start-Sleep -Milliseconds 120; [GameInput]::mouse_event(0x800,0,0,[int]$a3,[UIntPtr]::Zero) }
  'key'    { Focus; $n = if ($a2) { [int]$a2 } else { 1 }; for ($i = 0; $i -lt $n; $i++) { Key ([byte]$keys[$a1]) } }
  'type'   { Focus; Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.SendKeys]::SendWait($a1) }
  'focus'  { Focus }
  'cursor' {
    $ci = New-Object GameInput+CURSORINFO; $ci.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($ci)
    [GameInput]::GetCursorInfo([ref]$ci) | Out-Null
    $system = @{ 32512='arrow'; 32513='ibeam'; 32514='wait'; 32515='cross'; 32642='size-nwse'; 32643='size-nesw'; 32644='size-we'; 32645='size-ns'; 32646='size-all'; 32649='hand' }
    $found = $system.Keys | ? { [GameInput]::LoadCursor([IntPtr]::Zero, $_) -eq $ci.hCursor } | % { $system[$_] }
    if ($found) { $found } else { "custom (handle $($ci.hCursor))" }
  }
}
