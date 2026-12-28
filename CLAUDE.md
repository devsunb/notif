# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

notif is a macOS command-line tool to send User Notifications. It is a pure Swift rewrite (v3) of the original terminal-notifier. It is packaged as a macOS `.app` bundle because `UNUserNotificationCenter` requires one.

The project uses Swift Package Manager (SPM) with no external dependencies. The release binary is ~160KB.

## Build Commands

```bash
# Development build
swift build

# Release build
swift build -c release

# Build and package as .app bundle (includes code signing)
./scripts/build-bundle.sh

# Test the built app
./Notif.app/Contents/MacOS/notif --message "Hello" --title "Test"
```

The build script (`scripts/build-bundle.sh`) runs `swift build -c release`, creates the `.app` bundle structure, copies `Resources/Info.plist` and `Terminal.icns`, and ad-hoc signs the bundle. Set `SIGN_IDENTITY` to use a real certificate.

## Architecture

Four Swift source files in `Sources/NotifApp/`:

- **`main.swift`** -- Entry point. Creates `NSApplication` and `AppDelegate`, then calls `app.run()`. Uses `main.swift` (not `@main`) so the delegate can be set before the run loop starts.

- **`AppDelegate.swift`** -- `NSApplicationDelegate` + `UNUserNotificationCenterDelegate`. Hides the app from the Dock (`.accessory` activation policy), registers itself as the notification center delegate, and launches `MainFlow.run()` in a `Task`. Also handles notification click actions (`--activate`, `--execute`) via `didReceive` -- when macOS opened the app for a click (no arguments and no text on stdin), skips MainFlow and waits for the delegate callback.

- **`Command.swift`** -- Runs the command given to notif in notif's own process group and describes how it ended. This happens before `NSApplication` starts, because a click on any earlier notification goes to a running instance.

- **`Notifier.swift`** -- All business logic, containing:
  - **`NotificationSpec`** / **`DeliveredItem`** -- Sendable model structs
  - **`NotifierError`** -- Error enum with `LocalizedError` conformance
  - **`Notifier` actor** -- Core notification engine using `UNUserNotificationCenter`. Handles authorization, delivery (with group deduplication), removal, and listing.
  - **`TerminalEmulator`** -- Detects iTerm2, Warp, Kitty, WezTerm from environment variables
  - **`TerminalAlert`** -- Flashes the terminal window using emulator-specific escape sequences (OSC-6 for iTerm2, OSC-9 for Warp/WezTerm, OSC-99 for Kitty, ANSI reverse video fallback)
  - **`NotifierArgs`** -- Manual CLI argument parser (no external arg-parsing dependency)
  - **`MainFlow`** -- Async entry point that reads stdin (piped input), parses args, and dispatches to deliver/remove/list

## CLI Flags

| Flag | Description |
|------|-------------|
| `--message <text>` | Notification body (required unless piped, `--remove`, or `--list`) |
| `--title <text>` | Title (default: Terminal) |
| `--subtitle <text>` | Subtitle |
| `--sound <name>` | Sound name (e.g. `Glass`) or `default`. See `/System/Library/Sounds`. |
| `--image <path>` | Image shown on the right: an image file (SVG too) or an `.app` for its icon |
| `--group <id>` | Notifications with the same ID replace each other |
| `--activate <bundleID>` | Activate the specified app when notification is clicked |
| `--execute <command>` | Run a shell command when notification is clicked |
| `--remove <id\|ALL>` | Remove delivered notification(s) |
| `--list <id\|ALL>` | List delivered notifications as JSON |
| `--terminal-alert` | Flash the calling terminal window |
| `--terminal-alert-color <c>` | Color: `red` `green` `blue` `yellow` `orange` `purple` `cyan` (default: `red`) |
| `--version` | Print version |
| `--help`, `-h` | Show help |

## Key Behaviors

- **Three modes**: Deliver (default), Remove (`--remove`), List (`--list`)
- **Notification delivery**: The Notifier actor delivers at once, then polls the delivered list until the notification is there; after 3 seconds without it, it fails with exit code 1
- **Icons**: `--icon` makes the notification a message (`INSendMessageIntent`) whose sender has that image. It fails in a build without the Communication Notifications entitlement, where macOS would quietly show the app's icon
- **Images**: `--image` is drawn into a PNG in the temporary directory, because attachments take neither SVG nor icns and the system moves the attached file
- **Piped input**: If stdin is a pipe or a file and no `--message`/`--remove`/`--list`/command is given, all of it is read as the message body
- **Group IDs**: Notifications with the same group ID replace each other; `ALL` targets all notifications for remove/list
- **Sound names**: Listed in `/System/Library/Sounds`; use `default` for the system default sound
- **Terminal flash**: `--terminal-alert` uses terminal-specific escape sequences to briefly flash the terminal background
- **Click actions**: `--activate` and `--execute` store action info in the notification's `userInfo`. When the user clicks the notification, macOS relaunches the app bundle (with no CLI args), and `AppDelegate.didReceive` performs the action
- **JSON output**: `--list` outputs formatted JSON with ISO8601 timestamps
- **Exit codes**: 0 for success, 1 for error

## Important Constraints

- macOS 12+ required (uses `UNUserNotificationCenter`)
- Swift 5.9+ / Swift Package Manager
- Must be distributed as an `.app` bundle -- `UNUserNotificationCenter` requires a running app with a bundle identifier
- Version is read from `Resources/Info.plist` (`CFBundleShortVersionString`), currently 3.0.0
- First run requires granting notification permission interactively
- No external dependencies

## Project Structure

```
Sources/NotifApp/                # Swift source (4 files)
Resources/                     # Info.plist
scripts/                       # build-bundle.sh
Tests/NotifTests/                # Unit tests (swift test)
docs/                          # Documentation
archive/                       # Archived original Obj-C and Ruby code
Package.swift                  # SPM manifest
```
