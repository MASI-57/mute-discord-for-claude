<#
  Mute Discord while Claude is listening.

  How it works
    Five times a second, this script asks Windows which programs are recording
    from a microphone. While Claude is one of them, it holds
    down a key that isn't on your keyboard (F18). In Discord, F18 is set as a
    "Push to Mute" keybind, so your Discord mic is off for exactly that long.

    Quick write (hold Right Ctrl) is different: pressing another key could
    interrupt it, so the script stays out of the way and Discord mutes on
    Right Ctrl directly, through a second "Push to Mute" keybind.

  It never opens the microphone, reads what you type, or uses the network.

  To install or change settings: edit the values below, then run Install.cmd.
  To remove it: run Uninstall.cmd.
#>
param([switch]$Setup, [switch]$Uninstall, [switch]$Watch)

# ---- Settings ---------------------------------------------------------------
$MuteKey       = 0x81    # F18, the key Discord listens for
$MuteKeyScan   = 0x69    # F18's scan code
$QuickWriteKey = 0xA3    # Right Ctrl. Change it if you changed Quick write's key
$PollMs        = 200
$RecorderName  = 'claude'   # start of the program name to watch for
# -----------------------------------------------------------------------------

$ErrorActionPreference = 'Stop'
$AppName       = 'Mute Discord for Claude'
$InstallDir    = Join-Path $env:LOCALAPPDATA 'MuteDiscordForClaude'
$InstalledFile = Join-Path $InstallDir 'MuteDiscordForClaude.ps1'
$ShortcutFile  = Join-Path ([Environment]::GetFolderPath('Startup')) "$AppName.lnk"
$ResultFile    = Join-Path $PSScriptRoot 'check-result.txt'
$ExitEventName = 'Local\MuteDiscordForClaude.Exit'
$MutexName     = 'Local\MuteDiscordForClaude.Running'

$script:quickKeySeen  = [DateTime]::MinValue
$script:recording     = $false
$script:viaQuickWrite = $false
$script:paused        = $false
$script:shown         = ''
$script:busy          = $false

function Import-Native {
    Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
namespace MuteDiscord {
    public static class Keys {
        [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
        [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
        public static bool IsDown(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }
        public static void Set(int vk, int scan, bool down) { keybd_event((byte)vk, (byte)scan, down ? 0u : 2u, UIntPtr.Zero); }
    }
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class DeviceEnumerator { }
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDeviceEnumerator { [PreserveSig] int EnumAudioEndpoints(int flow, int mask, out IDeviceCollection devices); }
    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDeviceCollection { [PreserveSig] int GetCount(out int count); [PreserveSig] int Item(int index, out IDevice device); }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice { [PreserveSig] int Activate(ref Guid iid, int context, IntPtr args, [MarshalAs(UnmanagedType.IUnknown)] out object result); }
    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISessionManager {
        [PreserveSig] int GetAudioSessionControl(IntPtr a, int b, out IntPtr c);
        [PreserveSig] int GetSimpleAudioVolume(IntPtr a, int b, out IntPtr c);
        [PreserveSig] int GetSessionEnumerator(out ISessionEnumerator sessions);
    }
    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISessionEnumerator { [PreserveSig] int GetCount(out int count); [PreserveSig] int GetSession(int index, [MarshalAs(UnmanagedType.IUnknown)] out object session); }
    [ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISession {
        [PreserveSig] int GetState(out int state);
        [PreserveSig] int GetDisplayName(out IntPtr a);
        [PreserveSig] int SetDisplayName(IntPtr a, IntPtr b);
        [PreserveSig] int GetIconPath(out IntPtr a);
        [PreserveSig] int SetIconPath(IntPtr a, IntPtr b);
        [PreserveSig] int GetGroupingParam(out Guid a);
        [PreserveSig] int SetGroupingParam(IntPtr a, IntPtr b);
        [PreserveSig] int RegisterNotification(IntPtr a);
        [PreserveSig] int UnregisterNotification(IntPtr a);
        [PreserveSig] int GetSessionIdentifier(out IntPtr a);
        [PreserveSig] int GetSessionInstanceIdentifier(out IntPtr a);
        [PreserveSig] int GetProcessId(out int pid);
    }
    public static class Capture {
        static void Free(object o) { if (o != null) Marshal.ReleaseComObject(o); }

        static bool Matches(int pid, string name) {
            try { using (Process p = Process.GetProcessById(pid)) return p.ProcessName.StartsWith(name, StringComparison.OrdinalIgnoreCase); }
            catch (ArgumentException) { return false; }          // it has just closed
            catch (InvalidOperationException) { return false; }
        }

        // True while a program whose name starts with this is recording from any microphone.
        public static bool IsRecording(string name) {
            object root = new DeviceEnumerator();
            IDeviceCollection devices = null;
            try {
                int n;
                if (((IDeviceEnumerator)root).EnumAudioEndpoints(1, 1, out devices) != 0) return false;
                devices.GetCount(out n);
                for (int i = 0; i < n; i++) if (DeviceHas(devices, i, name)) return true;
                return false;
            } finally { Free(devices); Free(root); }
        }

        static bool DeviceHas(IDeviceCollection devices, int index, string name) {
            IDevice device = null; object manager = null; ISessionEnumerator sessions = null;
            try {
                Guid iid = typeof(ISessionManager).GUID; int count;
                if (devices.Item(index, out device) != 0) return false;
                if (device.Activate(ref iid, 23, IntPtr.Zero, out manager) != 0) return false;
                if (((ISessionManager)manager).GetSessionEnumerator(out sessions) != 0) return false;
                sessions.GetCount(out count);
                for (int j = 0; j < count; j++) {
                    object o = null;
                    try {
                        int state, pid;
                        if (sessions.GetSession(j, out o) != 0) continue;
                        ISession session = (ISession)o;
                        if (session.GetState(out state) != 0 || state != 1) continue;   // 1 = recording now
                        session.GetProcessId(out pid);
                        if (Matches(pid, name)) return true;
                    } finally { Free(o); }
                }
                return false;
            } finally { Free(sessions); Free(manager); Free(device); }
        }
    }
}
'@
}

# ---- Is Claude recording? ---------------------------------------------------

function Test-ClaudeRecording { return [MuteDiscord.Capture]::IsRecording($RecorderName) }

# ---- The part that runs in the background -----------------------------------

function Update-Mute {
    $now = [DateTime]::UtcNow
    if ([MuteDiscord.Keys]::IsDown($QuickWriteKey)) { $script:quickKeySeen = $now }

    $recording = (-not $script:paused) -and (Test-ClaudeRecording)
    if ($recording -and -not $script:recording) {
        $script:viaQuickWrite = ($now - $script:quickKeySeen).TotalMilliseconds -lt 700
    }
    $script:recording = $recording

    # Compare with the key's real state every time, so a missed press or
    # release (say, while a Windows security prompt was up) corrects itself.
    $hold = $recording -and -not $script:viaQuickWrite
    if ([MuteDiscord.Keys]::IsDown($MuteKey) -ne $hold) {
        [MuteDiscord.Keys]::Set($MuteKey, $MuteKeyScan, $hold)
    }
}

function New-DotIcon([string]$Color) {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.ColorTranslator]::FromHtml($Color))
    $g.FillEllipse($brush, 4, 4, 24, 24)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

function Show-State {
    $state = 'idle'
    if ($script:paused) { $state = 'paused' }
    elseif ($script:recording) { $state = 'muted' }
    if ($state -eq $script:shown) { return }
    $script:shown = $state
    $script:tray.Icon = $script:icons[$state]
    $script:tray.Text = @{
        idle   = "$AppName`: waiting"
        muted  = "$AppName`: Discord muted"
        paused = "$AppName`: paused"
    }[$state]
}

function Start-Watcher {
    $first = $false
    $mutex = New-Object System.Threading.Mutex($true, $MutexName, [ref]$first)
    if (-not $first) { return }

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Import-Native

    $script:exitEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::ManualReset, $ExitEventName)
    $script:icons = @{
        idle   = New-DotIcon '#9AA0A6'
        muted  = New-DotIcon '#E5484D'
        paused = New-DotIcon '#F5B83D'
    }
    $script:tray = New-Object System.Windows.Forms.NotifyIcon
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $script:pauseItem = $menu.Items.Add('Pause')
    $script:pauseItem.add_Click({
        $script:paused = -not $script:paused
        $script:pauseItem.Text = if ($script:paused) { 'Resume' } else { 'Pause' }
    })
    $exitItem = $menu.Items.Add('Exit')
    $exitItem.add_Click({ [System.Windows.Forms.Application]::Exit() })
    $script:tray.ContextMenuStrip = $menu
    Show-State
    $script:tray.Visible = $true

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = $PollMs
    $timer.add_Tick({
        if ($script:busy) { return }
        $script:busy = $true
        try {
            if ($script:exitEvent.WaitOne(0)) { [System.Windows.Forms.Application]::Exit(); return }
            Update-Mute
            Show-State
        } catch { Write-ErrorLog $_ }
        finally { $script:busy = $false }
    })
    try {
        $timer.Start()
        [System.Windows.Forms.Application]::Run()
    } finally {
        # Never leave Discord muted behind us.
        $timer.Stop()
        if ([MuteDiscord.Keys]::IsDown($MuteKey)) { [MuteDiscord.Keys]::Set($MuteKey, $MuteKeyScan, $false) }
        $script:tray.Visible = $false
        $script:tray.Dispose()
        $script:exitEvent.Dispose()
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
}

function Write-ErrorLog($Problem) {
    # Keeps only the latest problem, so the file can't grow.
    try { "$(Get-Date -Format s)  $Problem`r`n$($Problem.ScriptStackTrace)" | Set-Content (Join-Path $InstallDir 'last-error.txt') } catch { }
}

# ---- Install and remove -----------------------------------------------------

function Test-WatcherRunning {
    try { [System.Threading.Mutex]::OpenExisting($MutexName).Dispose(); return $true } catch { return $false }
}

function Wait-Watcher([bool]$Running) {
    foreach ($n in 1..75) {
        if ((Test-WatcherRunning) -eq $Running) { return $true }
        Start-Sleep -Milliseconds 200
    }
    return $false
}

function Stop-Watcher {
    try { $ev = [System.Threading.EventWaitHandle]::OpenExisting($ExitEventName) } catch { return }
    [void]$ev.Set()
    $ev.Dispose()
    if (-not (Wait-Watcher $false)) { throw 'The running copy did not close. Right-click its dot by the clock, choose Exit, then try again.' }
}

function Start-Hidden {
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$InstalledFile`" -Watch"
}

function Send-KeyToDiscord {
    foreach ($n in 8..1) {
        Write-Host "`r  Pressing the key in $n...  " -NoNewline
        Start-Sleep -Seconds 1
    }
    [MuteDiscord.Keys]::Set($MuteKey, $MuteKeyScan, $true)
    Start-Sleep -Milliseconds 200
    [MuteDiscord.Keys]::Set($MuteKey, $MuteKeyScan, $false)
    Write-Host "`r  Pressed. Discord should now show F18."
}

function Wait-Recording([bool]$Wanted, [int]$Seconds) {
    $until = [DateTime]::UtcNow.AddSeconds($Seconds)
    while ([DateTime]::UtcNow -lt $until) {
        if ((Test-ClaudeRecording) -eq $Wanted) { return $true }
        Start-Sleep -Milliseconds $PollMs
    }
    return $false
}

function Install-App {
    Import-Native
    Stop-Watcher
    $updating = Test-Path -LiteralPath $InstalledFile
    [void](New-Item -ItemType Directory -Force -Path $InstallDir)
    if ($PSCommandPath -ne $InstalledFile) { Copy-Item -LiteralPath $PSCommandPath -Destination $InstalledFile -Force }

    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($ShortcutFile)
    $link.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $link.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$InstalledFile`""
    $link.WindowStyle = 7
    $link.Description = 'Mutes your Discord mic while Claude is recording'
    $link.Save()
    if ($updating) {
        Write-Host "`n$AppName is updated. Your Discord keybinds stay as they are.`n"
    } else {
        Write-Host "`n$AppName is installed and will start with Windows.`n"
        Connect-Discord
    }
    Start-Hidden
    Test-Setup
    Write-Host "`nThe dot by the clock is grey when waiting and red when muting. Right-click it to pause or exit."
}

function Connect-Discord {
    Write-Host 'STEP 1 - The mic button in Claude' -ForegroundColor Cyan
    Write-Host '  In the Discord desktop app: User Settings > System > Custom Keybinds > Add a Keybind.'
    Write-Host '  Set the action to "Push to Mute".'
    Write-Host '  Your keyboard has no F18 key, so this window presses it for you:'
    Write-Host '  press Enter here, then click Record Keybind in Discord before the countdown ends.'
    do {
        [void](Read-Host "`n  Press Enter when you're ready")
        Send-KeyToDiscord
        $again = Read-Host '  Press Enter to go on, or type R to press it again'
    } while ($again -match '^\s*r')

    Write-Host "`nSTEP 2 - Quick write (hold Right Ctrl), if you use it" -ForegroundColor Cyan
    Write-Host '  Add a second "Push to Mute" keybind and press Right Ctrl for it yourself.'
    Write-Host '  Then close Discord''s settings. Keybinds are off while that page is open.'
    [void](Read-Host "`n  Press Enter when that's done")
}

function Write-Result([string]$Text, [string]$Color = 'Green') {
    Write-Host "  $Text" -ForegroundColor $Color
    "$(Get-Date -Format s)  $Text" | Add-Content -LiteralPath $ResultFile -Encoding UTF8
}

function Test-Setup {
    Set-Content -LiteralPath $ResultFile -Value "Check of $AppName" -Encoding UTF8
    Write-Host 'CHECK THAT IT WORKS' -ForegroundColor Cyan
    if (-not (Wait-Watcher $true)) { Write-Result 'The background part did not start.' 'Yellow'; return }
    if (Test-ClaudeRecording) {
        Write-Result 'Claude is recording already. Stop it first...' 'Yellow'
        [void](Wait-Recording $false 60)
    }
    Write-Host '  Click the mic button in Claude now (waiting up to 2 minutes)...'
    if (-not (Wait-Recording $true 120)) { Write-Result 'Did not see Claude record.' 'Yellow'; return }
    Start-Sleep -Milliseconds 800
    $pressed = [MuteDiscord.Keys]::IsDown($MuteKey)
    if ($pressed) { Write-Result 'Claude is recording and Discord is being told to mute.' }
    else { Write-Result 'Claude is recording, but the mute key was not pressed.' 'Yellow' }
    Write-Host '  Now stop recording in Claude...'
    if (-not (Wait-Recording $false 120)) { Write-Result 'Claude is still recording.' 'Yellow'; return }
    Start-Sleep -Milliseconds 800
    if ([MuteDiscord.Keys]::IsDown($MuteKey)) { Write-Result 'Claude stopped, but the mute key is still held.' 'Yellow' }
    elseif ($pressed) { Write-Result 'Claude stopped and Discord is unmuted again. All set.' }
    else { Write-Result 'Claude stopped, but Discord was never told to mute. Run Install again, or see the README.' 'Yellow' }
}

function Uninstall-App {
    Stop-Watcher
    if (Test-Path -LiteralPath $ShortcutFile) { Remove-Item -LiteralPath $ShortcutFile }
    if (Test-Path -LiteralPath $InstallDir) { Remove-Item -LiteralPath $InstallDir -Recurse }
    Write-Host "$AppName is removed. You can delete its keybinds in Discord under User Settings > System > Custom Keybinds."
}

# ---- Entry point ------------------------------------------------------------

if ($Setup) { Install-App }
elseif ($Uninstall) { Uninstall-App }
elseif ($Watch) { try { Start-Watcher } catch { Write-ErrorLog $_; throw } }
else { Start-Hidden }
