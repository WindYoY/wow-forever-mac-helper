# WoW Forever macOS Character Creation Helper

A lightweight, zero-dependency **native macOS Swift** helper that uses Apple's built-in **Vision OCR** and **CoreGraphics** to assist with character creation retries on macOS.

## Features

- **Native Swift (Zero External Dependencies)**: Uses macOS built-in `CoreGraphics`, `AppKit`, and `Vision` frameworks.
- **Automatic Window Detection**: Automatically locates the game window on screen—no manual coordinate recording required.
- **Live OCR Button Targeting**: Uses Apple Vision text bounding boxes to locate buttons (`确定`, `重新连接`, `取消`, `选择`, `创建角色`, `自定外观`, `完成`) dynamically.
- **Disconnect & Loading Handling**: Recognizes disconnect popups (both single-button and two-button dialogs), reconnect screens, and stuck loading overlays.
- **Auto-Stop & Alerts**:
  - Automatically plays a chime and exits when character creation succeeds.
  - Immediately stops and alerts if a server rate-limit or unavailable-name dialog appears.
  - Controlled solely from Terminal (`Enter` or `Ctrl+C` to stop; moving the mouse will not accidentally stop it).
- **Local-Only Config**: Your chosen ruleset, faction, race, gender, class, character name, and retry interval are stored only in local `config.json` (gitignored).

## Requirements

- macOS with Xcode Command Line Tools (`swiftc`)
- Grant **Accessibility** and **Screen Recording** permissions to Terminal:
  - `System Settings → Privacy & Security → Accessibility` → enable Terminal
  - `System Settings → Privacy & Security → Screen & System Audio Recording` → enable Terminal (then fully restart Terminal)

## Usage

### Option 1: Double-click launcher
```bash
chmod +x start.command
```
Then double-click `start.command` in Finder (it automatically compiles `clicker.swift` on first run and starts the tool).

### Option 2: Compile & run in Terminal
```bash
swiftc clicker.swift -o clicker
./clicker
```

Follow the interactive prompts to configure your ruleset, faction, race/class indices, character name, and retry interval (recommended `20–30` seconds).

To stop at any time, switch to the Terminal window and press **Enter** or **Ctrl+C**.

## Disclaimer

This project is provided strictly for educational and personal desktop UI automation purposes. It does not read or modify game memory, hook processes, or bypass server-side restrictions. Please review applicable game Terms of Service before use and use at your own discretion.
