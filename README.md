# Mute Discord for Claude

Mutes your Discord mic while you dictate to Claude on Windows, and unmutes it when you stop. The people in your call don't have to listen to your prompts.

It's a single PowerShell script with nothing else to install. This is an unofficial project, not affiliated with Discord or Anthropic.

## What you need

- Windows 10 or 11
- The Claude and Discord **desktop** apps (it doesn't work with either one in a browser)
- Discord set to **Voice Activity**, not Push to Talk

So far it has only been run on one Windows 11 PC.

## Install

1. On this page, click **Code > Download ZIP**. Right-click the zip, choose **Extract All**, and open the new folder.
2. Double-click **Install.cmd** and follow the steps in the window. Windows may warn you about an unknown file. The scripts are plain text, so you can read them in Notepad before you run them.
3. In Discord, go to **User Settings > System > Custom Keybinds > Add a Keybind** and set the action to **Push to Mute**. The key is F18, which your keyboard probably doesn't have, so the installer presses it for you:
   - Press Enter in the installer window.
   - Click **Record Keybind** in Discord before the countdown ends.
   - The box should now show **F18**.
4. Close Discord's settings. Keybinds are off while that page is open.
5. Click the mic in Claude when the window asks you to. It should end with "All set".

You can keep any Toggle Mute keybinds you already have.

## Using it

It starts with Windows and needs no attention. A dot by the clock shows what it's doing:

| Dot | Meaning |
| --- | --- |
| Grey | Waiting |
| Red | Claude is recording and Discord is muted |
| Yellow | Paused |

Right-click the dot to pause or exit.

- It mutes only your mic. You still hear everyone else.
- Voice conversations with Claude mute Discord too.
- **Quick write:** if you dictate by holding Right Ctrl, add a second Push to Mute keybind in Discord and press Right Ctrl for it. This one hasn't been tested on a real PC yet.

## How it works

Five times a second, the script asks Windows which programs are recording from a microphone. While Claude is one of them, it holds down F18. Discord treats that as Push to Mute, so your mic is off for exactly that long. If you had already muted yourself, you stay muted.

## Privacy

The script never opens your microphone, records sound or uses the network. The only keys it checks are Right Ctrl and F18.

It copies itself to `%LOCALAPPDATA%\MuteDiscordForClaude` and adds a shortcut to your Startup folder. The installer also saves `check-result.txt` in the folder you ran it from, with the time and result of the last check.

## If it doesn't mute

- Close Discord's settings page. Keybinds don't work while it's open.
- Check that the F18 keybind is set to **Push to Mute**, not Toggle Mute, and is switched on.
- Check that Push to Talk is off under **Voice & Video**.
- If Discord runs as administrator, start it normally instead. Windows can block key presses from ordinary programs to administrator ones.
- Run **Install.cmd** again to repeat the check. It keeps your Discord keybinds.

## Settings

The key, the Quick write key and how often it checks are at the top of `MuteDiscordForClaude.ps1`. Change them, then run **Install.cmd** again.

## Uninstall

Double-click **Uninstall.cmd**, then delete the F18 keybind in Discord.
