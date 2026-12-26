# Gizmo

A Mac app that lives in the notch. Move the mouse to it and it opens. On a Mac without a notch, it draws one.

![The open panel](docs/panel.png)

- **Live stats:** CPU load and temperature, memory, network speed
- **Fans:** current speed, manual control and your own presets
- **Clipboard history:** the last 30 things you copied, kept in memory only
- **Spotify:** song, position, volume and buttons

It needs an Apple silicon Mac with macOS 15 or newer.

## Download it

Get `Gizmo.dmg` from [Releases](../../releases/latest), open it and follow "Read me first". macOS blocks the app the first time, because it isn't registered with Apple.

This copy shows the fan speed but can't change it. For fan control, build the app yourself.

## Build it

You need Xcode 26 or newer, which is free in the App Store. Open it once after installing. Then, in the folder with this file:

```bash
bash scripts/build.sh
```

Drag `build/Gizmo.app` to Applications and open it. macOS doesn't warn about an app you built yourself.

Good to know:

- Gizmo adds itself to the login items the first time it opens. Turn that off in System Settings > General > Login Items.
- macOS asks before Gizmo can control Spotify or read the clipboard.
- `bash scripts/build.sh --share` makes `build/Gizmo.dmg` for someone else. That copy shows the fan speed but can't change it, and doesn't open at login.

## Before you change the fan speed

**Manual fan control has only been tested on a 14-inch MacBook Pro with M1 Pro.** Setting a fan too slow makes a Mac run hot, so use it at your own risk.

Changing a fan needs administrator rights. **Turn on control…** installs a small helper that runs as root, after macOS asks for your password. The app itself never runs as root. The helper keeps to these rules:

- Speeds stay within what each fan is built for.
- Above 95°C the fans go to full speed until the Mac has cooled down.
- macOS gets the fans back if the app quits, crashes or stops answering, or if the temperature can't be read.

To remove the helper:

```bash
sudo bash scripts/fan-helper.sh remove
```

## No temperature showing?

Apple gives the sensors different names on different Macs. Gizmo looks for them itself, but it can miss them. This lists what your Mac has:

```bash
/Applications/Gizmo.app/Contents/MacOS/Gizmo --sensors
```

`Sources/MacThingz/TemperatureFinder.swift` decides which ones to use. If the fan helper can't find them either, add their names to `Sources/FanKit/Sensors.swift`.

## Change it

Everything is Swift, with a little C to talk to the hardware. The app was first called Mac Thingz, and the code still uses that name.

| Folder | What it does |
|---|---|
| `Sources/MacThingz` | The app. Start with `NotchView.swift` for the look and `NotchController.swift` for opening and closing |
| `Sources/FanKit` | Sensors, and the safety rules for the fans |
| `Sources/FanHelper` | The helper that runs as root |
| `Sources/CSMC`, `Sources/CSensors` | Talk to the chip that owns the fans and sensors |
| `Resources`, `scripts` | The icon, and the build scripts |

Run the tests with `swift test`. None of them touch the real fans or clipboard.

A debug build has two extras. `swift run MacThingz --demo <folder>` saves pictures of the panel, and `swift run MacThingz --bench` measures how smoothly it opens.

## Licence

[MIT](LICENSE): use it, change it and share it as you like.
