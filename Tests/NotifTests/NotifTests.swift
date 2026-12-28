import AppKit
import UserNotifications
import XCTest
@testable import NotifApp

final class NotifTests: XCTestCase {

    private func file(_ name: String, _ text: String) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    private func render(_ path: String) throws -> NSBitmapImageRep {
        let url = try NotificationImage.writePNG(from: path)
        defer { try? FileManager.default.removeItem(at: url) }
        return try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url)))
    }

    func testSVGIsDrawnLargeAndCentred() throws {
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="20" height="10" viewBox="0 0 20 10">\
            <rect width="20" height="10" fill="#ff0000"/></svg>
            """
        let image = try render(file("a.svg", svg))
        XCTAssertEqual(image.pixelsWide, 256)
        XCTAssertEqual(image.pixelsHigh, 256)
        XCTAssertGreaterThan(try XCTUnwrap(image.colorAt(x: 128, y: 128)).redComponent, 0.9)
        XCTAssertEqual(try XCTUnwrap(image.colorAt(x: 128, y: 20)).alphaComponent, 0)
    }

    func testAppGivesItsIcon() throws {
        let image = try render("/System/Applications/Utilities/Terminal.app")
        XCTAssertGreaterThan(try XCTUnwrap(image.colorAt(x: 128, y: 128)).alphaComponent, 0.9)
    }

    func testUnreadableImagesAreErrors() throws {
        for path in ["/no/such.png", "/no/such.app", try file("a.png", "not an image")] {
            XCTAssertThrowsError(try NotificationImage.writePNG(from: path)) { error in
                XCTAssertEqual(error.localizedDescription, "Could not read an image from \(path)")
            }
        }
    }

    func testPollStopsWhenDoneAndReportsWhenItNeverIs() async {
        actor Counter {
            var count = 0
            func next() -> Int { count += 1; return count }
        }
        let counter = Counter()
        let arrived = await Notifier.poll(times: 5, every: 0) { await counter.next() == 3 }
        XCTAssertTrue(arrived)
        let calls = await counter.count
        XCTAssertEqual(calls, 3)
        let never = await Notifier.poll(times: 5, every: 0) { false }
        XCTAssertFalse(never)
    }

    func testCommandStatus() throws {
        XCTAssertEqual(try Command.run(["true"]).status, 0)
        XCTAssertEqual(try Command.run(["/bin/sh", "-c", "exit 3"]), .exited(3))
        XCTAssertEqual(try Command.run(["/bin/sh", "-c", "kill -TERM $$"]).status, 143)
        XCTAssertThrowsError(try Command.run(["/no/such"])) { error in
            XCTAssertEqual((error as? Command.SpawnError)?.status, 127)
        }
        XCTAssertThrowsError(try Command.run(["/etc/hosts"])) { error in
            XCTAssertEqual((error as? Command.SpawnError)?.status, 126)
        }
    }

    func testCommandStaysInTheProcessGroupAndCanBeInterrupted() throws {
        let group = "[ $(ps -o pgid= -p $$) -eq \(getpgrp()) ]"
        XCTAssertEqual(try Command.run(["/bin/sh", "-c", group]), .exited(0))
        XCTAssertEqual(try Command.run(["/bin/sh", "-c", "kill -INT $$; sleep 5"]), .killed(SIGINT))
    }

    func testCommandMessage() {
        func text(_ given: String?, _ outcome: Command.Outcome, _ seconds: Double? = nil) -> String {
            Command.message(given, outcome: outcome, seconds: seconds)
        }
        XCTAssertEqual(text(nil, .exited(0)), "Done")
        XCTAssertEqual(text("Built", .exited(0), 65), "Built in 1m 5s")
        XCTAssertEqual(text(nil, .exited(2), 3.29), "Failed (exit 2) in 3.2s")
        XCTAssertEqual(text("Built", .exited(2)), "Failed (exit 2): Built")
        XCTAssertEqual(text(nil, .killed(SIGTERM)), "Killed (Terminated: 15)")
        XCTAssertEqual(Command.duration(59.9), "59s")
        XCTAssertEqual(Command.duration(3725), "1h 2m")
    }

    func testCommandArguments() {
        let plain = NotifierArgs.parse(["--time", "make", "--message", "x"])
        XCTAssertTrue(plain.time)
        XCTAssertNil(plain.message)
        XCTAssertEqual(plain.command, ["make", "--message", "x"])
        XCTAssertEqual(NotifierArgs.parse(["--title", "t", "--", "-odd"]).command, ["-odd"])
    }

    func testIconNeedsASignedBuild() {
        XCTAssertFalse(NotificationIcon.allowed)
        XCTAssertThrowsError(try NotificationIcon.apply(
            "/System/Applications/Utilities/Terminal.app", to: UNNotificationContent(),
            conversation: "c"))
    }

    func testArguments() {
        let opts = NotifierArgs.parse(["--message", "m", "--group", "g", "--image", "i.svg"])
        XCTAssertEqual(opts.message, "m")
        XCTAssertEqual(opts.group, "g")
        XCTAssertEqual(opts.image, "i.svg")
        XCTAssertNil(opts.execute)
    }
}
