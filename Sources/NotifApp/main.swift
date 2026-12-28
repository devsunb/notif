import Cocoa

// Entry point: start NSApplication with our delegate.
// We use main.swift (not @main) so that top-level code can set the delegate
// before NSApplication.run() takes over the thread.
//
// NSApplication is required (not just a bare Foundation tool) because
// UNUserNotificationCenter requires a running .app bundle with a proper
// bundle identifier, and the delegate handles notification click callbacks
// when the OS relaunches the app.

// Called through a symlink, as Homebrew installs it, the process doesn't belong to the app's bundle
if Bundle.main.bundleIdentifier == nil, let called = Bundle.main.executablePath,
   let real = realpath(called, nil) {
    if String(cString: real) != called {
        var arguments = CommandLine.arguments.map { strdup($0) } + [nil]
        execv(real, &arguments)
    }
    free(real)
}

private let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.isEmpty && isatty(STDIN_FILENO) != 0 {
    NotifierArgs.printHelp()
    exit(1)
}
private let options = arguments.isEmpty && !MainFlow.stdinHasText()
    ? nil : MainFlow.prepare(arguments)

private let app = NSApplication.shared
private let delegate = AppDelegate(options: options)
app.delegate = delegate
app.run()
