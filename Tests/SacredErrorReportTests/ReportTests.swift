import SacredError
import Sentry
import XCTest

@testable import SacredErrorReport

final class AnErrorIsSentWhole: XCTestCase {
    func testWhatLeavesIsTheError() throws {
        let left = expectation(description: "the Error left")
        var read: Event?
        Report.reading = { event in
            read = event
            left.fulfill()
        }
        var dsn = URLComponents()
        dsn.scheme = "https"
        dsn.user = "key"
        dsn.host = "sentry.invalid"
        dsn.path = "/1"
        let error = Origin("island").make(
            What(severity: .error, context: Context(surface: "island", region: "press"), title: "the press failed", why: "the node is gone",
                code: Code(domain: "a2ui.org", reason: "EXECUTION_ERROR")))
        // 「[Opus 5.5] Sent before anything started it: it starts, and the Error still leaves.」
        Report.start(dsn: nil, release: "island@1")
        Report.send(error) { Report.start(dsn: dsn.string, release: "island@1", tags: ["build": "1"]) }
        wait(for: [left], timeout: 10)
        let event = try XCTUnwrap(read)
        XCTAssertEqual(event.message?.formatted, "the press failed")
        XCTAssertEqual(event.tags?["surface"], "island")
        XCTAssertEqual(event.tags?["build"], "1")
        XCTAssertEqual(event.fingerprint, ["press", "the press failed"])
        XCTAssertEqual(event.context?["sacred_error"]?["id"] as? String, error.id)
        XCTAssertEqual(event.context?["sacred_error"]?["why"] as? String, "the node is gone")
        let code = event.context?["sacred_error"]?["code"] as? [String: Any]
        XCTAssertEqual(code?["reason"] as? String, "EXECUTION_ERROR")
    }
}
