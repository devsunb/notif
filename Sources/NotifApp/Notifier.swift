import AppKit
import Darwin
import Intents
import Security
import UserNotifications

// MARK: - Models

struct NotificationSpec: Sendable {
    let message: String
    let title: String
    let subtitle: String?
    let sound: String?
    let groupID: String?
    let activate: String?
    let execute: String?
    let image: String?
    let icon: String?
}

struct DeliveredItem: Sendable {
    let identifier: String
    let groupID: String?
    let title: String?
    let subtitle: String?
    let message: String?
    let deliveredAt: Date?
}

// MARK: - Errors

enum NotifierError: Error, Sendable {
    case permissionDenied
    case permissionNotDetermined
    case deliveryFailed(String)
    case badImage(String)
    case iconNotAllowed
}

extension NotifierError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Notification permission denied. Enable in System Settings > Notifications."
        case .permissionNotDetermined:
            return "Notification permission not granted. Run once interactively to grant access."
        case .deliveryFailed(let reason):
            return "Notification delivery failed: \(reason)"
        case .badImage(let path):
            return "Could not read an image from \(path)"
        case .iconNotAllowed:
            return "--icon needs a build signed with a provisioning profile for Communication Notifications"
        }
    }
}

// MARK: - Notifier

actor Notifier {

    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async throws {
        let options: UNAuthorizationOptions = [.alert, .sound, .badge]
        do {
            let granted = try await center.requestAuthorization(options: options)
            if !granted { throw NotifierError.permissionDenied }
        } catch let error as NotifierError {
            throw error
        } catch {
            throw NotifierError.permissionDenied
        }
    }

    func deliver(_ spec: NotificationSpec) async throws {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .denied:
            throw NotifierError.permissionDenied
        case .notDetermined:
            try await requestAuthorization()
        default:
            break
        }

        let content = UNMutableNotificationContent()
        content.title = spec.title
        content.body = spec.message
        if let subtitle = spec.subtitle { content.subtitle = subtitle }
        if let sound = spec.sound {
            content.sound = sound == "default"
                ? .default
                : UNNotificationSound(named: UNNotificationSoundName(rawValue: sound))
        }
        if let groupID = spec.groupID {
            content.threadIdentifier = groupID
        }
        var userInfo: [String: String] = [:]
        if let activate = spec.activate { userInfo["activate"] = activate }
        if let execute = spec.execute { userInfo["execute"] = execute }
        if spec.icon != nil, let subtitle = spec.subtitle, !subtitle.isEmpty {
            // macOS doesn't show the subtitle of a message, so it goes on a line of its own
            content.body = subtitle + "\n" + spec.message
            userInfo["message"] = spec.message
        }
        if !userInfo.isEmpty { content.userInfo = userInfo }

        if let image = spec.image {
            // The system moves the attached file into its own store, so it gets a file made for it
            let file = try NotificationImage.writePNG(from: image)
            content.attachments = [try UNNotificationAttachment(identifier: "image", url: file)]
        }

        // Replace existing notification with the same group ID
        if let groupID = spec.groupID {
            let existing = await center.deliveredNotifications()
            let toRemove = existing
                .filter { $0.request.content.threadIdentifier == groupID }
                .map { $0.request.identifier }
            if !toRemove.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: toRemove)
            }
        }

        let identifier = spec.groupID ?? UUID().uuidString
        var delivered: UNNotificationContent = content
        if let icon = spec.icon {
            delivered = try NotificationIcon.apply(icon, to: content, conversation: identifier)
        }
        let request = UNNotificationRequest(
            identifier: identifier, content: delivered, trigger: nil)

        do {
            try await center.add(request)
        } catch {
            throw NotifierError.deliveryFailed(error.localizedDescription)
        }

        let arrived = await Self.poll(times: 60, every: 0.05) { [center] in
            await center.deliveredNotifications().contains { $0.request.identifier == identifier }
        }
        if !arrived {
            throw NotifierError.deliveryFailed("it did not reach Notification Center in 3 seconds")
        }
    }

    static func poll(
        times: Int, every seconds: Double, until done: @Sendable () async -> Bool
    ) async -> Bool {
        for _ in 0..<times {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if await done() { return true }
        }
        return false
    }

    func remove(groupID: String) async {
        if groupID == "ALL" {
            center.removeAllDeliveredNotifications()
        } else {
            let delivered = await center.deliveredNotifications()
            let identifiers = delivered
                .filter {
                    $0.request.identifier == groupID ||
                    $0.request.content.threadIdentifier == groupID
                }
                .map { $0.request.identifier }
            if !identifiers.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: identifiers)
            }
        }
    }

    func list(groupID: String) async -> [DeliveredItem] {
        let delivered = await center.deliveredNotifications()
        let filtered = groupID == "ALL"
            ? delivered
            : delivered.filter {
                $0.request.identifier == groupID ||
                $0.request.content.threadIdentifier == groupID
            }
        return filtered.map { notification in
            let c = notification.request.content
            return DeliveredItem(
                identifier: notification.request.identifier,
                groupID: c.threadIdentifier.isEmpty ? nil : c.threadIdentifier,
                title: c.title.isEmpty ? nil : c.title,
                subtitle: c.subtitle.isEmpty ? nil : c.subtitle,
                message: c.userInfo["message"] as? String ?? (c.body.isEmpty ? nil : c.body),
                deliveredAt: notification.date
            )
        }
    }
}

// MARK: - Image

enum NotificationImage {

    static let side = 256

    /// Draws any image AppKit can read (SVG and icns too), or the icon of an app bundle, into a
    /// square PNG, since notification attachments take neither SVG nor icns.
    static func writePNG(from path: String) throws -> URL {
        let path = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: path) else {
            throw NotifierError.badImage(path)
        }
        let image = path.hasSuffix(".app")
            ? NSWorkspace.shared.icon(forFile: path)
            : NSImage(contentsOfFile: path)
        guard let image, image.isValid, image.size.width > 0, image.size.height > 0,
              let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw NotifierError.badImage(path) }

        let scale = CGFloat(side) / max(image.size.width, image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = NSPoint(
            x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: origin, size: size))
        NSGraphicsContext.restoreGraphicsState()

        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw NotifierError.badImage(path)
        }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("notif-\(UUID().uuidString).png")
        try png.write(to: file)
        return file
    }
}

// MARK: - Icon

/// Shows an image in place of the app's icon, by making the notification a message from a sender
/// with that image. macOS puts the app's icon on its corner.
enum NotificationIcon {

    /// Without the entitlement macOS quietly shows the app's icon and drops the subtitle.
    static var allowed: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let key = "com.apple.developer.usernotifications.communication" as CFString
        return SecTaskCopyValueForEntitlement(task, key, nil) as? Bool ?? false
    }

    static func apply(
        _ path: String, to content: UNNotificationContent, conversation: String
    ) throws -> UNNotificationContent {
        guard allowed else { throw NotifierError.iconNotAllowed }
        let file = try NotificationImage.writePNG(from: path)
        defer { try? FileManager.default.removeItem(at: file) }
        let sender = INPerson(
            personHandle: INPersonHandle(value: path, type: .unknown), nameComponents: nil,
            displayName: content.title, image: INImage(imageData: try Data(contentsOf: file)),
            contactIdentifier: nil, customIdentifier: nil)
        let intent = INSendMessageIntent(
            recipients: nil, outgoingMessageType: .outgoingMessageText, content: content.body,
            speakableGroupName: nil, conversationIdentifier: conversation, serviceName: nil,
            sender: sender, attachments: nil)
        return try content.updating(from: intent)
    }
}

// MARK: - Terminal Emulator

enum TerminalEmulator {
    case iterm2, warp, kitty, wezterm, unknown

    static func detect() -> TerminalEmulator {
        let env = ProcessInfo.processInfo.environment
        if env["ITERM_SESSION_ID"] != nil || env["TERM_PROGRAM"] == "iTerm.app" { return .iterm2 }
        if env["TERM_PROGRAM"] == "WarpTerminal" { return .warp }
        if env["TERM"] == "xterm-kitty" { return .kitty }
        if env["WEZTERM_EXECUTABLE"] != nil { return .wezterm }
        return .unknown
    }
}

// MARK: - Terminal Alert

enum TerminalAlert {

    static func flash(color: String = "red") {
        guard isatty(STDOUT_FILENO) != 0 else { return }
        switch TerminalEmulator.detect() {
        case .iterm2:           flashiTerm2(color: color)
        case .warp, .wezterm:  emitOSC9(message: "⚡ notification")
        case .kitty:            emitOSC99(title: "notification", body: "")
        case .unknown:          flashANSIReverseVideo()
        }
    }

    static func emitNotification(title: String, body: String) {
        guard isatty(STDOUT_FILENO) != 0 else { return }
        switch TerminalEmulator.detect() {
        case .iterm2, .warp, .wezterm: emitOSC9(message: "\(title): \(body)")
        case .kitty:                   emitOSC99(title: title, body: body)
        case .unknown:                 break
        }
    }

    private static func flashiTerm2(color: String) {
        let (r, g, b) = rgbValues(for: color)
        print("\u{1B}]6;1;bg;red;brightness;\(r)\u{07}", terminator: "")
        print("\u{1B}]6;1;bg;green;brightness;\(g)\u{07}", terminator: "")
        print("\u{1B}]6;1;bg;blue;brightness;\(b)\u{07}", terminator: "")
        fflush(stdout)
        usleep(300_000)
        print("\u{1B}]6;1;bg;*;default\u{07}", terminator: "")
        fflush(stdout)
    }

    private static func flashANSIReverseVideo() {
        print("\u{1B}[7m", terminator: "")
        fflush(stdout)
        usleep(300_000)
        print("\u{1B}[27m", terminator: "")
        fflush(stdout)
    }

    private static func emitOSC9(message: String) {
        print("\u{1B}]9;\(message)\u{07}", terminator: "")
        fflush(stdout)
    }

    private static func emitOSC99(title: String, body: String) {
        print("\u{1B}]99;i=notif:p=title;\(title)\u{1B}\\", terminator: "")
        print("\u{1B}]99;i=notif:p=body;\(body)\u{1B}\\", terminator: "")
        fflush(stdout)
    }

    private static func rgbValues(for colorName: String) -> (Int, Int, Int) {
        switch colorName.lowercased() {
        case "red":    return (255, 30, 30)
        case "green":  return (30, 200, 30)
        case "blue":   return (30, 30, 255)
        case "yellow": return (255, 200, 0)
        case "orange": return (255, 128, 0)
        case "purple": return (128, 0, 200)
        case "cyan":   return (0, 200, 200)
        default:       return (255, 30, 30)
        }
    }
}

// MARK: - NotifierArgs

struct NotifierArgs {
    var message: String? = nil
    var title: String? = nil
    var subtitle: String? = nil
    var sound: String? = nil
    var group: String? = nil
    var remove: String? = nil
    var list: String? = nil
    var activate: String? = nil
    var execute: String? = nil
    var image: String? = nil
    var icon: String? = nil
    var terminalAlert: Bool = false
    var terminalAlertColor: String = "red"
    var time: Bool = false
    var command: [String] = []
    /// How the command ended, once it has run
    var status: Int32 = 0

    static func parse(_ args: [String]) -> NotifierArgs {
        var opts = NotifierArgs()
        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--help", "-h":
                printHelp()
                exit(0)
            case "--version":
                let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
                print(v)
                exit(0)
            case "--message":
                i += 1; guard i < args.count else { missing(arg) }
                opts.message = args[i]
            case "--title":
                i += 1; guard i < args.count else { missing(arg) }
                opts.title = args[i]
            case "--subtitle":
                i += 1; guard i < args.count else { missing(arg) }
                opts.subtitle = args[i]
            case "--sound":
                i += 1; guard i < args.count else { missing(arg) }
                opts.sound = args[i]
            case "--group":
                i += 1; guard i < args.count else { missing(arg) }
                opts.group = args[i]
            case "--remove":
                i += 1; guard i < args.count else { missing(arg) }
                opts.remove = args[i]
            case "--list":
                i += 1; guard i < args.count else { missing(arg) }
                opts.list = args[i]
            case "--activate":
                i += 1; guard i < args.count else { missing(arg) }
                opts.activate = args[i]
            case "--execute":
                i += 1; guard i < args.count else { missing(arg) }
                opts.execute = args[i]
            case "--icon":
                i += 1; guard i < args.count else { missing(arg) }
                opts.icon = args[i]
            case "--image":
                i += 1; guard i < args.count else { missing(arg) }
                opts.image = args[i]
            case "--time":
                opts.time = true
            case "--":
                opts.command = Array(args[(i + 1)...])
                guard !opts.command.isEmpty else { missing(arg) }
                return opts
            case "--terminal-alert":
                opts.terminalAlert = true
            case "--terminal-alert-color":
                i += 1; guard i < args.count else { missing(arg) }
                opts.terminalAlertColor = args[i]
            default:
                if !arg.hasPrefix("-") {
                    opts.command = Array(args[i...])
                    return opts
                }
                fputs("notif: unknown option '\(arg)'\n", stderr)
                fputs("Run with --help for usage.\n", stderr)
                exit(1)
            }
            i += 1
        }
        return opts
    }

    static func printHelp() {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        print("""
        notif \(v)
        Send macOS User Notifications from the command line.

        USAGE
          notif --message <text> [options]
          notif --remove <groupID|ALL>
          notif --list <groupID|ALL>
          echo "msg" | notif [options]
          notif [options] [--] <command> [arguments]

        CONTENT
          --message <text>           The notification body (required unless piped, --remove, or --list)
          --title <text>             Title (default: the command's name, or Terminal)
          --subtitle <text>          Subtitle
          --sound <name>             Sound name (e.g., Glass) or 'default'. See /System/Library/Sounds.
          --icon <path>              Image shown on the left in place of the app's icon, like --image
          --image <path>             Image shown on the right: an image file (SVG too) or an .app for its icon

        COMMAND
          Runs the command, notifies when it ends, and exits with its status. Options come first.
          --time                     Add how long the command took

        GROUPING
          --group <id>               Notifications with the same ID replace each other

        ACTIONS (on click)
          --activate <bundleID>      Activate the app with the given bundle ID when notification is clicked
          --execute <command>        Run a shell command when notification is clicked

        OPERATIONS
          --remove <groupID|ALL>     Remove delivered notification(s)
          --list <groupID|ALL>       List delivered notifications as JSON

        TERMINAL
          --terminal-alert           Flash the calling terminal window
          --terminal-alert-color <c> Color: red, green, blue, yellow, orange, purple, cyan (default: red)

        GENERAL
          --help                     Show this help
          --version                  Show version

        EXIT CODES
          0   Success
          1   Error (missing args, permission denied, delivery failed)

        EXAMPLES
          notif --message "Build done" --title "CI" --sound default
          notif --group myapp --message "Task complete"
          notif --remove ALL
          notif --list ALL
          echo "Done" | notif --title "Pipeline"
          notif --time make test
        """)
    }

    private static func missing(_ flag: String) -> Never {
        fputs("notif: \(flag) requires a value\n", stderr)
        exit(1)
    }
}

// MARK: - MainFlow

enum MainFlow {

    /// Parses the arguments and runs the command, if one was given. This happens before the app
    /// registers with macOS: a click on any earlier notification goes to a running instance, so
    /// one that waited for a long command would get clicks that aren't its own.
    static func prepare(_ args: [String]) -> NotifierArgs {
        var options = NotifierArgs.parse(args)
        if options.time && options.command.isEmpty {
            fputs("notif: --time needs a command\n", stderr)
            exit(1)
        }
        if !options.command.isEmpty {
            guard options.remove == nil, options.list == nil else {
                fputs("notif: --remove and --list don't take a command\n", stderr)
                exit(1)
            }
            let start = DispatchTime.now().uptimeNanoseconds
            do {
                let outcome = try Command.run(options.command)
                let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
                options.status = outcome.status
                options.message = Command.message(
                    options.message, outcome: outcome, seconds: options.time ? seconds : nil)
                if options.title == nil {
                    options.title = (options.command[0] as NSString).lastPathComponent
                }
            } catch let error as Command.SpawnError {
                fputs("notif: \(options.command[0]): \(error.reason)\n", stderr)
                exit(error.status)
            } catch {
                fputs("notif: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
        if options.message == nil, options.remove == nil, options.list == nil, stdinHasText() {
            options.message = readStdin()
        }
        return options
    }

    /// Whether stdin is a pipe or a file. macOS gives /dev/null to an app it opens for a click.
    static func stdinHasText() -> Bool {
        var info = stat()
        guard fstat(STDIN_FILENO, &info) == 0 else { return false }
        return [S_IFIFO, S_IFREG, S_IFSOCK].contains(info.st_mode & S_IFMT)
    }

    static func run(_ options: NotifierArgs) async {
        do {
            try await execute(options: options)
        } catch {
            fputs("notif: \(error.localizedDescription)\n", stderr)
            exit(options.command.isEmpty ? 1 : options.status)
        }
    }

    // MARK: - Private

    private static func execute(options: NotifierArgs) async throws {
        let notifier = Notifier()

        // List mode
        if let groupID = options.list {
            let items = await notifier.list(groupID: groupID)
            outputList(items)
            exit(0)
        }

        // Remove mode
        if let groupID = options.remove {
            await notifier.remove(groupID: groupID)
            exit(0)
        }

        // Deliver mode — message required
        guard let message = options.message else {
            NotifierArgs.printHelp()
            exit(1)
        }

        if options.terminalAlert {
            TerminalAlert.flash(color: options.terminalAlertColor)
        }

        let spec = NotificationSpec(
            message: message,
            title: options.title ?? "Terminal",
            subtitle: options.subtitle,
            sound: options.sound,
            groupID: options.group,
            activate: options.activate,
            execute: options.execute,
            image: options.image,
            icon: options.icon
        )

        try await notifier.requestAuthorization()
        try await notifier.deliver(spec)
        exit(options.status)
    }

    // MARK: - Output helpers

    private static func outputList(_ items: [DeliveredItem]) {
        guard !items.isEmpty else {
            print("[]")
            fflush(stdout)
            return
        }

        let formatter = ISO8601DateFormatter()
        var jsonItems: [[String: Any]] = []
        for item in items {
            var dict: [String: Any] = ["identifier": item.identifier]
            if let v = item.groupID { dict["groupID"] = v } else { dict["groupID"] = NSNull() }
            if let v = item.title { dict["title"] = v } else { dict["title"] = NSNull() }
            if let v = item.subtitle { dict["subtitle"] = v } else { dict["subtitle"] = NSNull() }
            if let v = item.message { dict["message"] = v } else { dict["message"] = NSNull() }
            if let d = item.deliveredAt {
                dict["deliveredAt"] = formatter.string(from: d)
            } else {
                dict["deliveredAt"] = NSNull()
            }
            jsonItems.append(dict)
        }

        if let data = try? JSONSerialization.data(withJSONObject: jsonItems, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            print(json)
        } else {
            print("[]")
        }
        fflush(stdout)
    }

    private static func readStdin() -> String? {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard !data.isEmpty,
              let text = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
