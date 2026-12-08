# justaboard-host

The USB side of Justaboard on the computer, for Linux, Windows and macOS. The desktop app
(`desktop/`) runs it as its engine; it also works alone as a daemon.

It switches a plugged-in Android device into accessory mode (Android Open Accessory), receives the
app's HID reports, and turns them into input:

| | USB | Input |
|---|---|---|
| Linux | usbfs | a real HID device through `/dev/uhid` (keyboard, mouse, pen) |
| Windows | [UsbDk](https://github.com/daynix/UsbDk) | `SendInput`, and a Windows Ink pen (pressure, tilt, eraser) |
| macOS 15+ | IOKit | Quartz events, with tablet events for the pen (pressure, tilt, eraser) |

Windows and macOS have no user-space virtual HID device, so there the reports are decoded
(`reports.go`, tied to the layouts in `HidReportDescriptor.kt`) and injected. The pen maps onto the
primary display. Everything is released when the cable is unplugged, the app stops answering for
3 seconds, or the engine stops, so no key, button or pen stays pressed.

Only the Go standard library is used; macOS needs cgo for IOKit and CoreGraphics.

```sh
go build -o justaboard-host .
./justaboard-host           # daemon: runs until interrupted, handles replugs
./justaboard-host -dump     # prints reports instead of replaying them
./justaboard-host -check    # prints the state of the system setup as JSON
```

Release builds come from `scripts/` at the repository root.

## System setup

The desktop app's setup wizard makes these changes and can revert them; they stay when the app
closes.

- **Linux**: a udev rule grants the logged-in user `/dev/uhid` and the accessory-mode device.
  Without the desktop app, install `70-justaboard.rules` by hand (see the file).
- **Windows** (10 1809 or later, 64-bit): UsbDk, a signed filter driver. It hands the tablet to
  the engine without replacing its driver, so neither ADB nor Zadig is needed. To keep keyboards
  and other devices from being taken away from Windows even briefly, only likely Android devices
  are probed: those with an ADB or PTP interface, or from a known Android vendor.
- **macOS**: the Accessibility permission, which posting input needs. USB needs nothing.

Input injection on Windows doesn't reach windows running as administrator unless Justaboard does
too. Apps that read Windows Ink see the pen (Krita with "Windows 8+ Pointer Input", GIMP 3); apps
that only use Wintab see a mouse.

## Engine mode

With `-engine`, the desktop app talks to the host in JSON lines (`engine.go`):

| Direction | Message |
|---|---|
| app → engine | `{"type":"config","config":{...}}` panel configuration, forwarded to the tablet |
| engine → app | `{"type":"state","state":"none\|waiting\|connected","device":"18d1:2d01"}` |
| engine → app | `{"type":"log","message":"..."}` |

The engine exits, after releasing held input, when its stdin closes.

## USB protocol

Frames in both directions are `u16 LE length, kind, body`, where length counts kind and body.

| Kind | Direction | Body |
|---|---|---|
| 1 HELLO | host → app | protocol version; sent every second as a heartbeat |
| 2 DESCRIPTOR | app → host | HID report descriptor; sent in reply to every HELLO |
| 3 INPUT | app → host | report ID and payload |
| 4 CONFIG | host → app | panel configuration as UTF-8 JSON (`lib/services/layout.dart`) |

The app side is `UsbHidTransport.kt`.
