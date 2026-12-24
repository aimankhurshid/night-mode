# Night Mode

A small macOS app that gets a MacBook ready to work through the night: awake, dark and silent. Every step shows a spinner, then a tick or a cross.

![Night Mode at work](screenshot.png)

## Use

Open **Night Mode** (for example from Raycast). It works like a switch: it turns on when it is off, and off when it is on.

**On**
1. Checks that the charger is connected
2. Keeps the Mac awake, also with the lid closed
3. Mutes the sound and the alert sound
4. Turns automatic screen brightness off
5. Turns the automatic keyboard light off
6. Turns the keyboard light off
7. Sets a one-time timer: keyboard light to 50% at the next 8:00 AM
8. Makes the screen dark after a countdown

**Off:** screen and keyboard light 50%, normal sleep, sound 30%, timer removed. The two automatic settings stay off.

macOS asks for the password only when the sleep setting has to change. The app never sees it.

## Build

Needs macOS 14 or later and the Xcode command line tools.

```bash
./build.sh
```

`NightMode --status` (inside the app, `Contents/MacOS`) prints the current state.

## Good to know

- While it is on, the Mac does not sleep at all, also on battery. Keep it plugged in, on a hard, open surface, never in a bag.
- To allow sleep again without the app: `sudo pmset -a disablesleep 0`
- Brightness and keyboard light use private macOS frameworks, so a macOS update can break these steps. They then show a cross.
- Turning on was tested on one MacBook Air with macOS 27.2. Turning off has not been tested yet.
