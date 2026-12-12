# Glow Control

A small native macOS app for controlling **GLP Streamer** USB key lights on Apple Silicon Macs.

The original vendor app is Intel-only and depends on Rosetta 2, which is being removed from macOS. Glow Control is an independent replacement written from scratch in Swift/SwiftUI. It runs natively and needs no Rosetta.

> **Unofficial.** Not affiliated with, endorsed by, or supported by German Light Products (GLP). "GLP" and "Streamer" are used only to say which hardware this works with. No GLP code or firmware is included.

## Features

- Detects lights automatically when they're plugged in (up to as many USB ports as you have)
- Warm, cool, amber and master sliders for each light
- Per-light names and on/off, plus a toolbar button to switch every light off and back on
- **Link lights**: move every light together
- **Scenes**: save and recall the levels of all lights
- **On-board presets 5–8**: save the current levels to the light's own preset buttons, recall them from the app, and name them
- Turns lights off when the Mac sleeps and restores them on wake
- Optional firmware flashing through a native `avrdude` (see below)

Cloud/remote control from the original app is not included.

## Requirements

- macOS 14 or later, Apple Silicon
- Xcode 16+ (or the matching Command Line Tools) to build

## Build

```bash
./build-app.sh
```

This produces `dist/Glow Control.app`, ad-hoc signed for your own Mac. Drag it to `/Applications`.

Run the tests:

```bash
swift test
```

The serial tests use a pseudo-terminal as a stand-in light, so no hardware is needed.

## Firmware flashing (optional)

Lights already on firmware 6 don't need this. To flash:

1. `brew install avrdude`
2. In **Glow Control → Settings**, choose a firmware `.hex` file. If the old vendor app is still in `/Applications`, its firmware file is picked up automatically.
3. Click **Flash…** next to the light.

## How it talks to the lights

The lights are ATmega32u4 boards (USB VID `0x1B4F`, PID `0x9206`) with a USB serial port at 115200 baud, 8N1:

| Send | Reply / effect |
| --- | --- |
| `SN~\n` | serial number, newline-terminated |
| `FW~\n` | firmware version, newline-terminated |
| `W###C###A###M###` | set warm, cool, amber, master (each `000`–`255`) |
| `W###C###A###M###P1` … `P4` | set levels and store them in on-board preset 5 … 8 |

Firmware upload uses the usual 32u4 "1200-baud touch" to enter the bootloader, then `avrdude -p m32u4 -c avr109 -b 57600`.

## Project layout

- `Sources/GlowCore`: protocol, POSIX serial port, USB discovery (no UI)
- `Sources/GlowControl`: SwiftUI app
- `Tests/GlowCoreTests`: protocol and serial tests

## License

MIT. See [LICENSE](LICENSE).
