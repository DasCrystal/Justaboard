# Justaboard

Turns an Android tablet with a stylus into a drawing tablet, touchpad and shortcut panel for a
computer, over a USB cable.

| Directory | What |
|---|---|
| `lib/`, `android/` | The tablet app (Flutter, Android). |
| `desktop/` | The desktop app (Flutter): setup wizard, settings, panel editor, tray icon. |
| `host/` | The engine (Go): USB and input on Linux, Windows and macOS. See `host/README.md`. |
| `scripts/` | Release builds. |

## Using it

Start the desktop app. Its setup wizard makes the system changes Justaboard needs (and can revert
them), then the app connects to the tablet whenever it's plugged in and the tablet app is open.
Input is only received while the desktop app runs; closing its window keeps it in the tray, and
quitting stops the engine.

On the tablet, a vertical swipe within 2 cm of the right edge opens or closes the shortcut panel.
Only its tiles take touches; the rest of the panel, and the pen, keep working as usual.

The panel's profiles, tiles, icons and shortcuts are edited in the desktop app and sent to the
tablet.

## Building

Icons are chosen at runtime, so Flutter builds need `--no-tree-shake-icons`:

```sh
flutter build apk --no-tree-shake-icons        # tablet app
./scripts/build-linux.sh                       # dist/Justaboard-x86_64.AppImage
./scripts/build-macos.sh                       # dist/Justaboard.dmg (on macOS)
./scripts/build-windows.ps1                    # dist/Justaboard.exe (on Windows)
```

Each desktop build is a single file. Its setup wizard can also install it: on Linux to
`~/.local/bin` with a menu entry, on Windows to `%LOCALAPPDATA%\Programs` with a Start menu
shortcut, on macOS to `/Applications`.

After changing Flutter's version, regenerate the icon list: `desktop/tool/gen_icons.py`. Icon
search terms in Traditional Chinese are in `desktop/assets/icon_words_zh.txt`, one English word of
the icon names per line.
