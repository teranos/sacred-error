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

// "Is the island killing it again?"
// 「[Opus 5.5] A failed answer leaves as the app's Error only, not again as Sentry's own HTTPClientError.」
final class AFailedAnswerIsNotSentTwice: XCTestCase {
    func testSentryDoesNotCaptureFailedRequests() {
        let options = Options()
        XCTAssertTrue(options.enableCaptureFailedRequests, "sentry-cocoa's default, which this turns off")
        Report.configure(options, dsn: "https://key@sentry.invalid/1", release: "island@1")
        XCTAssertFalse(options.enableCaptureFailedRequests)
        XCTAssertEqual(options.releaseName, "island@1")
    }
}

// "so what if that dsn is our own node, and it forwards?"
// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
// 「[Opus 5.5] An Error goes to the node first, whole; Sentry gets it only when the node does not take it.」
final class AnErrorGoesToTheNodeFirst: XCTestCase {
    func testTheNodeIsAskedAsTheSender() throws {
        let at = try XCTUnwrap(Report.errorsAt("https://laye.ground.institute/", sender: "island"))
        XCTAssertEqual(at.absoluteString, "https://laye.ground.institute/ix/sentry/api/1/envelope/?sentry_key=island&sentry_version=7")
        XCTAssertNil(Report.errorsAt("laye.ground.institute", sender: "island"), "a node named without its scheme is no node")
    }

    func testSentryGetsItOnlyWhenTheNodeDoesNotTakeIt() throws {
        let error = Origin("island").make(
            What(severity: .error, context: Context(surface: "island", region: "press"), title: "the press failed", why: "the node is gone"))
        let (asking, toSentry) = (Report.asking, Report.toSentry)
        // 「[Opus 5.5] Every test after this one sends where it did before: no node, and nothing asked for real.」
        defer { (Report.asking, Report.toSentry, Report.nodeAt) = (asking, toSentry, nil) }
        var asked: [URLRequest] = []
        var sentried = 0
        Report.toSentry = { _, _ in sentried += 1 }
        Report.start(node: "https://laye.ground.institute", sender: "island", dsn: nil, release: "island@1")

        for (took, sentry) in [(true, 0), (false, 1)] {
            (asked, sentried) = ([], 0)
            Report.asking = { request, answer in
                asked.append(request)
                answer(took)
            }
            Report.send(error) {}
            XCTAssertEqual(asked.count, 1, "the node was not asked first")
            XCTAssertEqual(sentried, sentry, took ? "Sentry was sent what the node took" : "Sentry was not sent what the node did not take")
            let body = String(decoding: try XCTUnwrap(asked.first?.httpBody), as: UTF8.self)
            XCTAssertTrue(body.contains("the press failed"), body)
            XCTAssertTrue(body.contains(error.id), "the Error did not go whole: \(body)")
        }
    }
}
