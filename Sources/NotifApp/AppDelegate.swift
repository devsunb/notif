import AppKit
import UserNotifications

/// NSApplicationDelegate that bootstraps the notification center and starts the main flow.
/// Conforms to UNUserNotificationCenterDelegate directly — no separate delegate object needed.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {

    /// What to do, or nil when macOS opened the app for a click on a notification
    private let options: NotifierArgs?
    private var focusWindow: NSWindow?

    init(options: NotifierArgs?) {
        self.options = options
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide from Dock — this is a headless CLI tool
        NSApp.setActivationPolicy(.accessory)

        // Register self as delegate before any callbacks fire
        UNUserNotificationCenter.current().delegate = self

        // Opened for a click: didReceive does the work
        guard let options else { return }

        Task { await MainFlow.run(options) }
    }

    /// A click can also reach an instance that is busy with its own arguments, which then goes on.
    private func finish(_ status: Int32, _ completionHandler: () -> Void) {
        completionHandler()
        if options == nil { exit(status) }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Called when the app is in the foreground and a notification arrives.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    /// Called when the user interacts with a notification.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        guard options == nil else {
            perform(userInfo, completionHandler)
            return
        }
        // Notification Center closes only when it loses focus, and the command may not move it.
        // macOS lets an app opened in the background become active only if it has a window, and
        // the command blocks this thread, so it waits until the app is active.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.alphaValue = 0.01
        window.makeKeyAndOrderFront(nil)
        focusWindow = window
        NSApp.activate(ignoringOtherApps: true)
        whenActive(tries: 30) { self.perform(userInfo, completionHandler) }
    }

    private func whenActive(tries: Int, _ then: @escaping () -> Void) {
        if NSApp.isActive || tries == 0 {
            then()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            self.whenActive(tries: tries - 1, then)
        }
    }

    private func perform(
        _ userInfo: [AnyHashable: Any], _ completionHandler: @escaping @Sendable () -> Void
    ) {

        if let command = userInfo["execute"] as? String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", command]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    fputs("notif: command exited with status \(process.terminationStatus)\n", stderr)
                    finish(process.terminationStatus, completionHandler)
                    return
                }
            } catch {
                fputs("notif: failed to execute command: \(error.localizedDescription)\n", stderr)
                finish(1, completionHandler)
                return
            }
        }

        if let bundleID = userInfo["activate"] as? String {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                fputs("notif: application not found for bundle ID: \(bundleID)\n", stderr)
                finish(1, completionHandler)
                return
            }
            NSWorkspace.shared.openApplication(
                at: url,
                configuration: NSWorkspace.OpenConfiguration()
            ) { _, error in
                if let error = error {
                    fputs("notif: failed to activate \(bundleID): \(error.localizedDescription)\n", stderr)
                }
                self.finish(error == nil ? 0 : 1, completionHandler)
            }
            return
        }

        finish(0, completionHandler)
    }
}
