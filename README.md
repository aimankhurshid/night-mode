# Closed Lid

A small macOS app that keeps a MacBook working with the lid closed, for example overnight.

![Turning on: all steps done, and on battery](screenshot.png)

## Use

Open **Closed Lid** (for example from Raycast). Opening it is the switch: it turns on when it is off, and off when it is on. The window closes by itself when every step is done. If a step fails, it stays open with **Try again**.

**While it is on**
- The Mac stays awake, also with the lid closed.
- With the lid open, nothing changes: screen, keyboard light and sound stay as you set them.
- Closing the lid turns the screen, the keyboard light and the sound off. Opening it puts them back as they were.
- On battery you get a warning, not an error.

**Off:** normal sleep again.

macOS asks for the password once, the first time the sleep setting changes (never, if a suitable rule already exists). The app never sees it. That step also stores a rule in `/etc/sudoers.d/closed-lid`, which lets your user run exactly two commands without a password: `pmset disablesleep 0` and `pmset disablesleep 1`. To remove the rule: `sudo rm /etc/sudoers.d/closed-lid`.

## Build

Needs macOS 14 or later and the Xcode command line tools.

```bash
./build.sh
```

`NightMode --status` (inside the app, `Contents/MacOS`) prints the current state.

## Good to know

- While it is on, the Mac does not sleep at all, also on battery. Keep it plugged in, on a hard, open surface, never in a bag.
- While it is on, the app runs without a window and looks at the lid once a second.
- Quitting it, logging out or shutting down brings normal sleep back. If the app is killed, open it once: it then turns everything off.
- To allow sleep again without the app: `sudo pmset -a disablesleep 0`
- Brightness and keyboard light use private macOS frameworks, so a macOS update can break them.
- Built on a MacBook Air with macOS 27.2. The lid logic was tested with a simulated lid.
