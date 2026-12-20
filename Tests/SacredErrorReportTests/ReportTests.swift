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
        let chain = event.context?["sacred_error"]?["chain"] as? [[String: Any]]
        XCTAssertEqual(chain?.first?["message"] as? String, "the node is gone")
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
        let (asking, toSentry, holding) = (Report.asking, Report.toSentry, Report.holding)
        // 「[Opus 5.5] Every test after this one sends where it did before: no node, and nothing asked for real.」
        defer { (Report.asking, Report.toSentry, Report.nodeAt, Report.holding) = (asking, toSentry, nil, holding) }
        // 「[Opus 5.5] Held for nothing: what the node refuses goes to Sentry at once.」
        Report.holding = Report.Holding(retry: 0, hold: 0)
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

// "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
// 「[Opus 5.5] An Error the node refuses waits for it: a restart is waited out, and Sentry gets only an Error whose」
// 「[Opus 5.5] node stays gone past the hold, once.」
final class ARestartIsWaitedOut: XCTestCase {
    private var saved: (
        asking: (URLRequest, @escaping (Bool) -> Void) -> Void, toSentry: (SacredError, @escaping () -> Void) -> Void,
        holding: Report.Holding, now: () -> Date, later: (TimeInterval, @escaping () -> Void) -> Void,
        keepingIn: (String, URL) -> URL?
    )!
    private var file: URL?
    private var couldSend: (() -> Bool)!
    private var clock = Date(timeIntervalSince1970: 0)
    private var laters: [() -> Void] = []
    private var asked: [URLRequest] = []
    private var sentried: [String] = []

    override func setUp() {
        saved = (Report.asking, Report.toSentry, Report.holding, Report.now, Report.later, Report.keepingIn)
        Report.ended()
        couldSend = Report.canSend
        Report.canSend = { true }
        Report.keepingIn = { [unowned self] _, _ in self.file }
        Report.holding = .restart
        Report.now = { [unowned self] in self.clock }
        Report.later = { [unowned self] after, call in
            self.laters.append {
                self.clock = self.clock.addingTimeInterval(after)
                call()
            }
        }
        Report.toSentry = { [unowned self] error, _ in self.sentried.append(error.title) }
        Report.start(node: "https://laye.ground.institute", sender: "island", dsn: nil, release: "island@1")
    }

    override func tearDown() {
        (Report.asking, Report.toSentry, Report.holding, Report.now, Report.later, Report.keepingIn) = saved
        Report.canSend = couldSend
        Report.nodeAt = nil
        Report.ended()
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    /// 「[Opus 5.5] A node that takes nothing until it has been gone for downFor.」
    private func aNode(downFor: TimeInterval) {
        let began = clock
        Report.asking = { [unowned self] request, answer in
            self.asked.append(request)
            answer(self.clock.timeIntervalSince(began) >= downFor)
        }
    }

    private func aFailure() -> SacredError {
        Origin("island").make(
            What(severity: .error, context: Context(surface: "island", region: "poll"), title: "the node did not answer", why: "it restarts"))
    }

    /// 「[Opus 5.5] Steps the clock from retry to retry until nothing is to be asked again.」
    private func waitOut() {
        var steps = 0
        while !laters.isEmpty {
            laters.removeFirst()()
            steps += 1
            XCTAssertLessThan(steps, 100, "asked again without end")
        }
    }

    func testANodeBackAfterTwoMinutesTakesItAndSentryGetsNothing() throws {
        aNode(downFor: 120)
        Report.send(aFailure()) {}
        Report.send(aFailure()) {}
        XCTAssertEqual(asked.count, 1, "the second was sent to a node known to be down")
        waitOut()
        XCTAssertEqual(sentried, [])
        XCTAssertEqual(clock.timeIntervalSince1970, 120)
        let last = String(decoding: try XCTUnwrap(asked.last?.httpBody), as: UTF8.self)
        XCTAssertTrue(last.contains("the node did not answer"), last)
        XCTAssertEqual(asked.count, 1 + 120 / 15 + 1, "asked every 15s, and both once it was back")
    }

    func testANodeGoneSixMinutesSendsEachToSentryOnce() {
        aNode(downFor: 360)
        Report.send(aFailure()) {}
        waitOut()
        XCTAssertEqual(sentried, ["the node did not answer"])
        XCTAssertEqual(clock.timeIntervalSince1970, 300, "held past the hold")
    }

    func testAFlushWaitsForAFirstSendStillAskingAndSentryGetsWhatTheNodeRefuses() {
        // 「[Opus 5.5] The node answers the first ask late, from another thread, while the flush waits. The retry」
        // 「[Opus 5.5] it schedules is the test's own, run out below so nothing is left asking for the next test.」
        Report.asking = { [unowned self] request, answer in
            self.asked.append(request)
            if self.asked.count == 1 {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { answer(false) }
            } else {
                answer(false)
            }
        }
        Report.send(aFailure()) {}
        Report.flush(timeout: 5)
        XCTAssertEqual(asked.count, 2, "the node was not asked once more")
        XCTAssertEqual(sentried, ["the node did not answer"], "what the node refused while the flush waited was left held")
        waitOut()
        XCTAssertEqual(sentried.count, 1, "sent to Sentry twice")
    }

    // 「[Opus 5.5] CodeRabbit on #26: "If this retry accepts A but the flush request refuses A, flush sends an」
    // 「[Opus 5.5] accepted error to Sentry."」
    func testAFlushWaitsForAnAskAgainAndWhatItGetsTakenIsNotAskedOnceMore() {
        Report.asking = { [unowned self] request, answer in
            self.asked.append(request)
            if self.asked.count == 2 {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { answer(true) }
            } else {
                answer(false)
            }
        }
        Report.send(aFailure()) {}
        laters.removeFirst()()
        Report.flush(timeout: 5)
        XCTAssertEqual(asked.count, 2, "what the retry was asking was asked again")
        XCTAssertEqual(sentried, [], "what the node took was sent to Sentry")
        waitOut()
    }

    // 「[Opus 5.5] CodeRabbit on #26: "If the wait at Line 230 times out, flush still takes the held error and asks」
    // 「[Opus 5.5] again while the retry is pending."」
    // 「[Opus 5.5] CodeRabbit on #26: the flush is to return before the retry is answered, which is held until it」
    // 「[Opus 5.5] has; a flush that waited past its timeout would not return, and the test's own wait ends it.」
    func testAFlushThatRunsOutOfTimeLeavesWhatARetryIsAskingToThatRetry() {
        var reply: ((Bool) -> Void)?
        Report.asking = { [unowned self] request, answer in
            self.asked.append(request)
            if self.asked.count == 2 { reply = answer } else { answer(false) }
        }
        Report.send(aFailure()) {}
        laters.removeFirst()()
        let flushed = expectation(description: "the flush returned with the retry unanswered")
        DispatchQueue.global().async {
            Report.flush(timeout: 0.1)
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: 5)
        XCTAssertEqual(asked.count, 2, "what the retry was asking was asked again")
        reply?(true)
        XCTAssertEqual(sentried, [], "what the node took was sent to Sentry")
        waitOut()
    }

    // "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
    /// 「[Opus 5.5] A file of the test's own, and the client started again so it is taken up.」
    private func keptInAFile() {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString).json")
        Report.ended()
        Report.start(node: "https://laye.ground.institute", sender: "island", dsn: nil, release: "island@1")
    }

    /// 「[Opus 5.5] The process ends and a later one starts: nothing in memory, no timer of the first left.」
    private func aLaterProcess(after: TimeInterval) {
        Report.ended()
        laters = []
        clock = clock.addingTimeInterval(after)
        Report.start(node: "https://laye.ground.institute", sender: "island", dsn: nil, release: "island@1")
    }

    func testAFlushWithAFileOffersTheNodeOnceMoreAndKeepsWhatItRefusesAndSentryGetsNothing() throws {
        keptInAFile()
        aNode(downFor: 360)
        Report.send(aFailure()) {}
        Report.flush(timeout: 1)
        XCTAssertEqual(asked.count, 2, "the node was not offered it once more")
        XCTAssertEqual(sentried, [], "a flush sent it to Sentry early")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(file).path), "it was not kept")
    }

    func testALaterProcessTakesUpWhatWasKeptAndANodeBackByThenTakesIt() {
        keptInAFile()
        aNode(downFor: 60)
        Report.send(aFailure()) {}
        aLaterProcess(after: 60)
        waitOut()
        XCTAssertEqual(sentried, [])
        XCTAssertEqual(asked.count, 2, "the later process did not ask the node for it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file?.path ?? ""), "what the node took is still kept")
    }

    func testALaterProcessAndANodeStillGoneSendSentryItOnceFiveMinutesAfterItHappened() {
        keptInAFile()
        aNode(downFor: 3600)
        Report.send(aFailure()) {}
        aLaterProcess(after: 120)
        waitOut()
        XCTAssertEqual(sentried, ["the node did not answer"])
        XCTAssertEqual(clock.timeIntervalSince1970, 300, "not sent at 5 minutes from when it happened")
    }

    // 「[Opus 5.5] CodeRabbit on #26: a file that cannot be written was taken as kept, and a flush left the Error」
    // 「[Opus 5.5] in memory only. What the file does not have leaves for Sentry, as without one.」
    func testAFlushWhoseFileCannotBeWrittenSendsSentryWhatTheNodeRefuses() throws {
        let ordinary = FileManager.default.temporaryDirectory.appendingPathComponent("ordinary-\(UUID().uuidString)")
        try Data().write(to: ordinary)
        defer { try? FileManager.default.removeItem(at: ordinary) }
        file = ordinary.appendingPathComponent("held.json")
        Report.ended()
        Report.start(node: "https://laye.ground.institute", sender: "island", dsn: nil, release: "island@1")
        aNode(downFor: 360)
        Report.send(aFailure()) {}
        Report.flush(timeout: 1)
        XCTAssertEqual(asked.count, 2, "the node was not offered it once more")
        XCTAssertEqual(sentried, ["the node did not answer"], "what was not kept was lost")
    }

    // 「[Opus 5.5] CodeRabbit on #26: a second flush while the first's offer is unanswered offered it again.」
    func testASecondFlushDoesNotOfferWhatTheFirstIsStillOffering() {
        keptInAFile()
        var reply: ((Bool) -> Void)?
        Report.asking = { [unowned self] request, answer in
            self.asked.append(request)
            if self.asked.count == 2 { reply = answer } else { answer(false) }
        }
        Report.send(aFailure()) {}
        Report.flush(timeout: 0.1)
        Report.flush(timeout: 0.1)
        XCTAssertEqual(asked.count, 2, "offered twice")
        reply?(false)
        XCTAssertEqual(sentried, [])
    }

    // 「[Opus 5.5] CodeRabbit on #26: what a later process took up had no begin, and Sentry was not started for it.」
    func testWhatALaterProcessTakesUpStartsSentryWithTheBeginOfTheLastErrorSent() {
        keptInAFile()
        aNode(downFor: 3600)
        Report.send(aFailure()) {}
        aLaterProcess(after: 120)
        var begun = 0
        Report.toSentry = { [unowned self] error, begin in
            begin()
            self.sentried.append(error.title)
        }
        Report.send(aFailure()) { begun += 1 }
        waitOut()
        XCTAssertEqual(sentried.count, 2)
        XCTAssertEqual(begun, 2, "what was taken up went to Sentry without starting it")
    }

    // 「[Opus 5.5] CodeRabbit on #26: with no DSN and no Error sent since, what was taken up was sent to a Sentry not」
    // 「[Opus 5.5] started, and lost. It waits, held and kept, until Sentry can be started.」
    func testWhatALaterProcessTakesUpWaitsWhileNothingCouldStartSentry() {
        keptInAFile()
        aNode(downFor: 3600)
        Report.send(aFailure()) {}
        aLaterProcess(after: 120)
        Report.canSend = { false }
        while clock.timeIntervalSince1970 < 600, !laters.isEmpty { laters.removeFirst()() }
        XCTAssertEqual(sentried, [], "sent to a Sentry nothing could start")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file?.path ?? ""), "no longer kept")
        Report.canSend = { true }
        waitOut()
        XCTAssertEqual(sentried, ["the node did not answer"])
    }

    // 「[Opus 5.5] CodeRabbit on #26: a flush whose file could not be written sent what was taken up to a Sentry」
    // 「[Opus 5.5] nothing could start. It stays held.」
    func testAFlushWhoseFileCannotBeWrittenHoldsWhatWasTakenUpWhileNothingCouldStartSentry() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        file = dir.appendingPathComponent("held.json")
        Report.ended()
        Report.start(node: "https://laye.ground.institute", sender: "island", dsn: nil, release: "island@1")
        aNode(downFor: 3600)
        Report.send(aFailure()) {}
        aLaterProcess(after: 120)
        Report.canSend = { false }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        Report.flush(timeout: 1)
        XCTAssertEqual(asked.count, 2, "the node was not offered it once more")
        XCTAssertEqual(sentried, [], "sent to a Sentry nothing could start")
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(file).path), "the file it was in is gone")
    }

    // 「[Opus 5.5] CodeRabbit on QNTX-Web #164: "When the refused error and a later error expire in the same round,」
    // 「[Opus 5.5] the later error goes to Sentry by age alone." Each is offered the node before Sentry gets it.」
    func testOneThatWaitedBehindARefusedOneIsAskedBeforeSentryGetsIt() {
        Report.asking = { [unowned self] request, answer in
            self.asked.append(request)
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            answer(body.contains("the room was not written"))
        }
        Report.send(aFailure()) {}
        Report.send(
            Origin("island").make(
                What(severity: .error, context: Context(surface: "island", region: "poll"), title: "the room was not written", why: "it restarts"))
        ) {}
        waitOut()
        XCTAssertEqual(sentried, ["the node did not answer"], "what waited behind it went to Sentry unasked")
        let last = String(decoding: asked.last?.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(last.contains("the room was not written"), last)
    }

    // 「[Opus 5.5] CodeRabbit on #26: one file for each sender and node, so what was held for one node is never」
    // 「[Opus 5.5] asked of another.」
    func testTheFileIsNamedForTheSenderAndTheNode() throws {
        let one = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("https://a.example:8443", sender: "island"))))
        let other = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("https://b.example", sender: "island"))))
        let atA = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("https://c.example/a", sender: "island"))))
        let atB = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("https://c.example/b", sender: "island"))))
        let nested = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("https://c.example/a/b", sender: "island"))))
        let joined = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("https://c.example/a_b", sender: "island"))))
        let plain = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("http://c.example/a", sender: "island"))))
        XCTAssertEqual(
            one.lastPathComponent, "held-island-https_3a_2f_2fa.example_3a8443_2fix_2fsentry_2fapi_2f1_2fenvelope_2f.json")
        XCTAssertNotEqual(one, other)
        XCTAssertNotEqual(atA, atB, "two nodes on one host share a file")
        XCTAssertNotEqual(nested, joined, "/a/b and /a_b share a file")
        XCTAssertNotEqual(atA, plain, "https and http share a file")
        // 「[Opus 5.5] CodeRabbit on #26: on a disk that does not tell case apart, /a and /A were one file.」
        let upper = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("https://c.example/A", sender: "island"))))
        XCTAssertNotEqual(atA.lastPathComponent.lowercased(), upper.lastPathComponent.lowercased(), "/a and /A share a file")
        let disk = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: disk) }
        try Data().write(to: disk.appendingPathComponent(atA.lastPathComponent))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: disk.appendingPathComponent(upper.lastPathComponent).path),
            "/a and /A are one file on this disk")
        // 「[Opus 5.5] CodeRabbit on #26: URL.path decodes %2F, so /a%2Fb and /a/b were one file.」
        let slashed = try XCTUnwrap(saved.keepingIn("island", try XCTUnwrap(Report.errorsAt("https://c.example/a%2Fb", sender: "island"))))
        XCTAssertNotEqual(slashed, nested, "/a%2Fb and /a/b share a file")
        // 「[Opus 5.5] CodeRabbit on #26: the - between sender and node was also a - a sender or node could hold.」
        let dashedNode = try XCTUnwrap(
            saved.keepingIn("app", try XCTUnwrap(Report.errorsAt("https://a.example/-https://b.example", sender: "app"))))
        let dashedSender = try XCTUnwrap(
            saved.keepingIn("app-https://a.example/", try XCTUnwrap(Report.errorsAt("https://b.example", sender: "app"))))
        XCTAssertNotEqual(dashedNode, dashedSender, "a - in the sender and a - in the node share a file")
        for name in [one, other, atA, atB, nested, joined, plain, upper, slashed].map(\.lastPathComponent) {
            XCTAssertEqual(name, name.lowercased())
        }
    }

    func testStartTakesAHoldingAndOfZeroSentryGetsARefusalAtOnce() {
        Report.start(
            node: "https://laye.ground.institute", sender: "island", dsn: nil, release: "island@1",
            holding: Report.Holding(retry: 0, hold: 0))
        aNode(downFor: 360)
        Report.send(aFailure()) {}
        XCTAssertEqual(sentried, ["the node did not answer"])
        XCTAssertEqual(asked.count, 1)
    }

    // 「[Opus 5.5] CodeRabbit on #26: with a hold of 0 and a retry of 15, what was taken up waited 15 s to be asked.」
    func testWithAHoldOfZeroWhatALaterProcessTakesUpIsAskedAtOnce() {
        keptInAFile()
        aNode(downFor: 3600)
        Report.send(aFailure()) {}
        Report.ended()
        laters = []
        clock = clock.addingTimeInterval(120)
        Report.start(
            node: "https://laye.ground.institute", sender: "island", dsn: nil, release: "island@1",
            holding: Report.Holding(retry: 15, hold: 0))
        XCTAssertEqual(asked.count, 2, "not asked at once")
        XCTAssertEqual(sentried, ["the node did not answer"])
        XCTAssertEqual(clock.timeIntervalSince1970, 120)
    }

    func testAFlushAsksTheNodeOnceMoreAndSentryGetsWhatItRefuses() {
        aNode(downFor: 360)
        Report.send(aFailure()) {}
        Report.flush(timeout: 1)
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(sentried, ["the node did not answer"])
        waitOut()
        XCTAssertEqual(sentried.count, 1, "sent to Sentry twice")
    }
}
