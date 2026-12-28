import AppKit
import UserNotifications

/// NSApplicationDelegate that bootstraps the notification center and starts the main flow.
/// Conforms to UNUserNotificationCenterDelegate directly — no separate delegate object needed.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide from Dock — this is a headless CLI tool
        NSApp.setActivationPolicy(.accessory)

        // Register self as delegate before any callbacks fire
        UNUserNotificationCenter.current().delegate = self

        // If launched with no CLI args (e.g. from a notification click), wait for
        // the didReceive callback instead of running MainFlow.
        guard CommandLine.arguments.count > 1 else { return }

        // Start the main async flow
        Task { await MainFlow.run() }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Called when the app is in the foreground and a notification arrives.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        if #available(macOS 11.0, *) {
            completionHandler([.banner, .sound, .badge])
        } else {
            completionHandler([.alert, .sound, .badge])
        }
    }

    /// Called when the user interacts with a notification.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo

        if let command = userInfo["execute"] as? String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", command]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    fputs("notif: command exited with status \(process.terminationStatus)\n", stderr)
                    completionHandler()
                    exit(process.terminationStatus)
                }
            } catch {
                fputs("notif: failed to execute command: \(error.localizedDescription)\n", stderr)
                completionHandler()
                exit(1)
            }
        }

        if let bundleID = userInfo["activate"] as? String {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                fputs("notif: application not found for bundle ID: \(bundleID)\n", stderr)
                completionHandler()
                exit(1)
            }
            NSWorkspace.shared.openApplication(
                at: url,
                configuration: NSWorkspace.OpenConfiguration()
            ) { _, error in
                if let error = error {
                    fputs("notif: failed to activate \(bundleID): \(error.localizedDescription)\n", stderr)
                }
                completionHandler()
                exit(error == nil ? 0 : 1)
            }
            return
        }

        completionHandler()
        exit(0)
    }
}
