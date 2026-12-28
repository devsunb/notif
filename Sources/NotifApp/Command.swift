import Darwin
import Foundation

/// Runs the command given to notif and describes how it ended.
enum Command {

    enum Outcome: Equatable {
        case exited(Int32)
        case killed(Int32)

        /// What a shell reports for the same outcome.
        var status: Int32 {
            switch self {
            case .exited(let code): return code
            case .killed(let signal): return 128 + signal
            }
        }
    }

    struct SpawnError: Error {
        let code: Int32
        /// 127 for a missing command and 126 for one that can't run, as in a shell.
        var status: Int32 { code == ENOENT ? 127 : 126 }
        var reason: String { String(cString: strerror(code)) }
    }

    /// Runs the command in notif's own process group, so that it can read the terminal and gets
    /// ^C and ^Z like any foreground command. Foundation's Process would give it a group of its own.
    static func run(_ command: [String]) throws -> Outcome {
        let ignored = [SIGINT, SIGQUIT]
        let previous = ignored.map { signal($0, SIG_IGN) }
        defer { for (name, handler) in zip(ignored, previous) { signal(name, handler) } }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for name in ignored { sigaddset(&defaults, name) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))

        var arguments = command.map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        var pid: pid_t = 0
        let error = posix_spawnp(&pid, command[0], nil, &attributes, &arguments, environ)
        guard error == 0 else { throw SpawnError(code: error) }

        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            guard errno == EINTR else { throw SpawnError(code: errno) }
        }
        let signal = status & 0x7f
        return signal == 0 ? .exited((status >> 8) & 0xff) : .killed(signal)
    }

    /// The notification text: the given message or "Done", with a failure in front and, when
    /// seconds are given, the time it took at the end.
    static func message(_ given: String?, outcome: Outcome, seconds: Double?) -> String {
        let failure: String?
        switch outcome {
        case .exited(0): failure = nil
        case .exited(let code): failure = "Failed (exit \(code))"
        case .killed(let signal): failure = "Killed (\(String(cString: strsignal(signal))))"
        }
        let text = [failure, given].compactMap { $0 }.joined(separator: ": ")
        let time = seconds.map { " in \(duration($0))" } ?? ""
        return (text.isEmpty ? "Done" : text) + time
    }

    static func duration(_ seconds: Double) -> String {
        if seconds < 10 { return String(format: "%.1fs", (seconds * 10).rounded(.down) / 10) }
        let whole = Int(seconds)
        let (h, m, s) = (whole / 3600, whole / 60 % 60, whole % 60)
        if h > 0 { return "\(h)h \(m)m" }
        return m > 0 ? "\(m)m \(s)s" : "\(s)s"
    }
}
