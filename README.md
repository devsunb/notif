# notif

Send macOS User Notifications from the command line. Built for AI coding tools, CI pipelines, and shell scripts.

Requires macOS 12+. Packaged as a `.app` bundle because the notification API requires one.

## Installation

```bash
brew install --cask devsunb/tap/notif
```

Or download `Notif.app` from the [releases](https://github.com/devsunb/notif/releases), move it to `/Applications`, and call `/Applications/Notif.app/Contents/MacOS/notif`.

On first run, macOS will prompt for notification permission. Grant it in System Settings > Notifications > Notif.

To make notifications stay until dismissed: System Settings > Notifications > Notif > Alert style > Alerts.

## Usage

```
notif --message <text> [options]
notif --remove <groupID|ALL>
notif --list <groupID|ALL>
echo "msg" | notif [options]
notif [options] [--] <command> [arguments]
```

### Options

| Flag | Description |
|------|-------------|
| `--message <text>` | Notification body (required unless piped, `--remove`, or `--list`) |
| `--title <text>` | Title (default: the command's name, or Terminal) |
| `--time` | Add how long the command took |
| `--subtitle <text>` | Subtitle |
| `--sound <name>` | Sound name (e.g. `Glass`) or `default`. See `/System/Library/Sounds`. |
| `--icon <path>` | Image shown on the left in place of the app's icon, which moves to its corner. Takes what `--image` takes. The subtitle becomes the first line of the message. |
| `--image <path>` | Image shown on the right: an image file (SVG too) or an `.app` for its icon |
| `--group <id>` | Notifications with the same ID replace each other |
| `--activate <bundleID>` | On a click, bring the app with this bundle ID to the front, opening it if needed |
| `--execute <command>` | On a click, run this command with `/bin/sh`. With `--activate`, the app opens after the command succeeds. |
| `--remove <id\|ALL>` | Remove delivered notification(s) |
| `--list <id\|ALL>` | List delivered notifications as JSON |
| `--terminal-alert` | Flash the calling terminal window |
| `--terminal-alert-color <c>` | Color: `red` `green` `blue` `yellow` `orange` `purple` `cyan` (default: `red`) |
| `--version` | Print version |
| `--help`, `-h` | Show help |

### Running a command

`notif make test` runs the command, sends a notification when it ends, and exits with its status. Options for notif come before the command; use `--` if the command starts with a dash. A failure is put in front of the message, such as `Failed (exit 2)`.

### Exit codes

With a command, its exit status, or 127 if it was not found and 126 if it could not run. Otherwise:

- `0` -- success
- `1` -- error (missing args, permission denied, unreadable image, or the notification did not reach Notification Center in 3 seconds)

## Examples

```bash
# Basic notification
notif --message "Build done" --title "CI" --sound default

# Run a command and say how long it took
notif --time make test

# Pipe output directly
make build 2>&1 | tail -1 | notif --title "Make"

# Group notifications so only the latest shows
notif --group myapp --message "Step 1 complete"
notif --group myapp --message "Step 2 complete"  # replaces step 1

# Open an app or run a command when the notification is clicked
notif --message "Build done" --activate com.apple.Terminal
notif --message "Report ready" --execute "open ~/report.html"

# Flash the terminal window when a long job finishes
sleep 60 && notif --message "Done" --terminal-alert

# List and remove notifications
notif --list ALL
notif --remove ALL
```

## Building from source

Requires Xcode Command Line Tools.

```bash
git clone https://github.com/devsunb/notif
cd notif

# Build and bundle (release)
./scripts/build-bundle.sh

# Or build the binary directly
swift build -c release
```

`--icon` needs a build signed with a Developer ID and a provisioning profile that grants Communication Notifications:

```bash
SIGN_IDENTITY="Developer ID Application: ..." \
PROVISIONING_PROFILE=path/to/profile.provisionprofile \
./scripts/build-bundle.sh
```


## License

MIT. See [LICENSE.md](LICENSE.md).

notif started from Christopher Penn's [terminal-notifier-next](https://github.com/cspenn/terminal-notifier-next), a Swift rewrite of [terminal-notifier](https://github.com/julienXX/terminal-notifier) by Eloy Durán and Julien Blanchard.

`Notif.icns` is generated from `icon-source.svg`.
