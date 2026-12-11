import Foundation
import SacredError
import Sentry

// 「[Opus 5.5] An app's Errors are sent from here and nowhere else: the DSN is handed to start, the」
// 「[Opus 5.5] client is made here, and the app holds neither.」
public enum Report {
    // 「[Opus 5.5] Touched on the main thread only.」
    private static var started = false
    private static var tags: [String: String] = [:]
    /// 「[Opus 5.5] Reads each event as it leaves, for a test, which then sends none.」
    static var reading: ((Event) -> Void)?

    private static let lock = NSLock()
    private static var waiting: [() -> Void] = []

    // "so what if that dsn is our own node, and it forwards?"
    // "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
    /// 「[Opus 5.5] Where the node takes Errors, as sender, and nil for none. Read and written under lock.」
    static var nodeAt: URL? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return node
        }
        set {
            lock.lock()
            node = newValue
            lock.unlock()
        }
    }
    private static var node: URL?

    /// 「[Opus 5.5] Starts the client, once, on the main thread: one started on another thread starts later,」
    /// 「[Opus 5.5] and what is sent before then is lost. With no DSN nothing starts, and a later start may.」
    /// 「[Opus 5.5] node is the node that keeps every Error: they go there first, and to the DSN when the node」
    /// 「[Opus 5.5] does not take them. sender is who they are kept under there. holding is how one the node」
    /// 「[Opus 5.5] refused waits for it; none said, a restart's length.」
    public static func start(
        node: String? = nil, sender: String = "app", dsn: String?, release: String, tags said: [String: String] = [:],
        holding waits: Holding? = nil
    ) {
        if let waits { holding = waits }
        if let node, let at = errorsAt(node, sender: sender) {
            nodeAt = at
            load(keepingIn(sender, at))
        }
        guard let dsn, !dsn.isEmpty else { return }
        onMain {
            if started { return }
            started = true
            tags = said
            SentrySDK.start { options in configure(options, dsn: dsn, release: release) }
        }
    }

    // "Is the island killing it again?"
    /// 「[Opus 5.5] What the client is started with. Sentry's own capture of a 5xx answer is off: on the node's」
    /// 「[Opus 5.5] 503 at 11:10:26 on 2026-12-11 it made 9 HTTPClientError events beside the island's 3 Errors, 3」
    /// 「[Opus 5.5] of them for the island handing its Errors to the node. An answer that fails is an Error here」
    /// 「[Opus 5.5] when the app says so, in its own words, and is sent once.」
    static func configure(_ options: Options, dsn: String, release: String) {
        options.dsn = dsn
        options.releaseName = release
        options.enableCaptureFailedRequests = false
        if let reading {
            options.beforeSend = { event in
                reading(event)
                return nil
            }
        }
    }

    /// 「[Opus 5.5] Sends an Error whole: to the node first where there is one. One the node refuses, does not」
    /// 「[Opus 5.5] answer in time or is not reached on waits for it, as holding says, and goes to Sentry when it」
    /// 「[Opus 5.5] stays gone.」
    public static func send(_ error: SacredError, begin: @escaping () -> Void) {
        guard let at = nodeAt, let envelope = envelope(of: event(error)) else {
            toSentry(error, begin)
            return
        }
        let asked = request(at, envelope)
        let waiting = Held(asked: asked, error: error, begin: begin, since: now())
        lock.lock()
        beginning = begin
        if !held.isEmpty {
            // 「[Opus 5.5] The node did not take the last one: this waits behind it, oldest first.」
            held.append(waiting)
            keep()
            lock.unlock()
            return
        }
        lock.unlock()
        posting.enter()
        asking(asked) { took in
            if !took { refused(waiting) }
            posting.leave()
        }
    }

    // "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
    /// 「[Opus 5.5] How long an Error the node refused waits for it: asked again every retry, and to Sentry once it」
    /// 「[Opus 5.5] has waited hold. On 2026-12-11 the node restarted at 13:09, 13:57, 14:18, 14:31, 14:43 and 14:54」
    /// 「[Opus 5.5] UTC, each time back within minutes, and each sent Sentry 28 to 96 events. A hold of 0 sends to」
    /// 「[Opus 5.5] Sentry at once.」
    public struct Holding {
        public var retry: TimeInterval
        public var hold: TimeInterval
        public init(retry: TimeInterval, hold: TimeInterval) {
            self.retry = retry
            self.hold = hold
        }
        public static let restart = Holding(retry: 15, hold: 300)
    }
    static var holding = Holding.restart
    /// 「[Opus 5.5] The clock and the timer, which a test steps in their place.」
    static var now: () -> Date = Date.init
    static var later: (TimeInterval, @escaping () -> Void) -> Void = { after, call in
        DispatchQueue.global().asyncAfter(deadline: .now() + after, execute: call)
    }

    /// 「[Opus 5.5] What the node is asked: one envelope, posted to where it takes them.」
    private static func request(_ at: URL, _ envelope: Data) -> URLRequest {
        var asked = URLRequest(url: at, timeoutInterval: 5)
        asked.httpMethod = "POST"
        asked.setValue("application/x-sentry-envelope", forHTTPHeaderField: "Content-Type")
        asked.httpBody = envelope
        return asked
    }

    private struct Held {
        /// 「[Opus 5.5] This one, held: two Errors may carry the same id.」
        var one = UUID()
        let asked: URLRequest
        let error: SacredError
        let begin: () -> Void
        let since: Date
        /// 「[Opus 5.5] Taken up from an earlier process: its begin is the last one sent here.」
        var restored = false
    }

    // "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
    // 「[Opus 5.5] What the node refused is kept in a file of the process's own container, with when it happened, so」
    // 「[Opus 5.5] a process the system suspends or ends does not end it: the next process of the app goes on with」
    // 「[Opus 5.5] it. With a file, a flush offers the node what is held once more and keeps the rest; Sentry gets an」
    // 「[Opus 5.5] Error only once it has waited hold. With none, a flush sends Sentry what the node refuses.」
    private struct Kept: Codable {
        let one: UUID
        let error: SacredError
        let envelope: Data
        let since: Date
    }
    /// 「[Opus 5.5] The file what sender holds for the node at is kept in, or nil for none: one file for each」
    /// 「[Opus 5.5] node, so what was held for one is never asked of another. A test names its own.」
    static var keepingIn: (String, URL) -> URL? = { sender, at in
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        // 「[Opus 5.5] Scheme, host, port and path, each byte that is not a lowercase letter, digit or . written as」
        // 「[Opus 5.5] _ and its hex: two nodes never share a name, /a/b and /a_b included, and the name is all」
        // 「[Opus 5.5] lowercase, so /a and /A stay two files on a disk that does not tell case apart.」
        func named(_ said: String) -> String {
            said.utf8.map { byte -> String in
                switch byte {
                // 「[Opus 5.5] CodeRabbit on #26: - kept as it was let a sender's - pass for the one between sender and node.」
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."):
                    return String(UnicodeScalar(byte))
                default:
                    return String(format: "_%02x", byte)
                }
            }.joined()
        }
        // 「[Opus 5.5] CodeRabbit on #26: URL.path decodes %2F, so /a%2Fb and /a/b were one file. The path as sent.」
        let path = URLComponents(url: at, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? at.absoluteString
        let node = named("\(at.scheme ?? "")://\(at.host ?? "")\(at.port.map { ":\($0)" } ?? "")\(path)")
        return support.appendingPathComponent("sacred-error", isDirectory: true)
            .appendingPathComponent("held-\(named(sender))-\(node).json")
    }
    /// 「[Opus 5.5] Where what is held is kept now. Under lock.」
    private(set) static var keeping: URL?

    /// 「[Opus 5.5] What a process that ends leaves behind: nothing in memory, the file as it was. A test's.」
    static func ended() {
        lock.lock()
        held = []
        retrying = false
        askingNow = nil
        offered = []
        unkept = []
        beginning = nil
        keeping = nil
        lock.unlock()
    }

    /// 「[Opus 5.5] Writes what is held, and notes in unkept what is not in the file. Under lock.」
    private static func keep() {
        guard let keeping else { return }
        let kept = held.compactMap { one in
            one.asked.httpBody.map { Kept(one: one.one, error: one.error, envelope: $0, since: one.since) }
        }
        do {
            if kept.isEmpty {
                if FileManager.default.fileExists(atPath: keeping.path) {
                    try FileManager.default.removeItem(at: keeping)
                }
            } else {
                try FileManager.default.createDirectory(
                    at: keeping.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(kept).write(to: keeping, options: .atomic)
            }
            unkept = Set(held.map(\.one)).subtracting(kept.map(\.one))
        } catch {
            // 「[Opus 5.5] A file that cannot be written: nothing held is past this process.」
            unkept = Set(held.map(\.one))
        }
    }
    /// 「[Opus 5.5] What is held that the file does not have: a flush sends Sentry what of it the node refuses.」
    /// 「[Opus 5.5] Under lock.」
    private static var unkept: Set<UUID> = []
    /// 「[Opus 5.5] The begin of the last Error sent: what was taken up from an earlier process has none of its」
    /// 「[Opus 5.5] own, and starts Sentry with this. Under lock.」
    private static var beginning: (() -> Void)?
    /// 「[Opus 5.5] Whether Sentry is started, or could be by the begin of an Error sent here. Under lock.」
    static var canSend: () -> Bool = { SentrySDK.isEnabled || beginning != nil }

    /// 「[Opus 5.5] Takes up what an earlier process kept, from when it happened, and asks the node for it.」
    private static func load(_ file: URL?) {
        lock.lock()
        if file == keeping {
            lock.unlock()
            return
        }
        keeping = file
        let said = file.flatMap { try? Data(contentsOf: $0) }
        let kept = said.flatMap { try? JSONDecoder().decode([Kept].self, from: $0) } ?? []
        let known = Set(held.map(\.one))
        if let at = node {
            for one in kept where !known.contains(one.one) {
                let begin = {
                    lock.lock()
                    let latest = beginning
                    lock.unlock()
                    latest?()
                }
                held.append(
                    Held(one: one.one, asked: request(at, one.envelope), error: one.error, begin: begin, since: one.since, restored: true))
            }
        }
        held.sort { $0.since < $1.since }
        keep()
        let ask = !held.isEmpty && !retrying
        if ask { retrying = true }
        lock.unlock()
        // 「[Opus 5.5] With a hold of 0 nothing waits: what was taken up is asked now, and goes to Sentry if refused.」
        if ask { if holding.hold <= 0 { askAgain() } else { later(holding.retry, askAgain) } }
    }
    /// 「[Opus 5.5] What the node refused, oldest first, and whether it is to be asked again. Under lock.」
    private static var held: [Held] = []
    private static var retrying = false
    /// 「[Opus 5.5] The held one a retry is asking the node now. A flush leaves it to that ask. Under lock.」
    private static var askingNow: UUID?
    /// 「[Opus 5.5] What a flush has offered the node and not yet had answered: a retry waits for them, and a」
    /// 「[Opus 5.5] later flush does not offer them again. Under lock.」
    private static var offered: Set<UUID> = []

    private static func refused(_ waiting: Held) {
        if holding.hold <= 0 {
            toSentry(waiting.error, waiting.begin)
            return
        }
        lock.lock()
        held.append(waiting)
        keep()
        let ask = !retrying
        retrying = true
        lock.unlock()
        if ask { later(holding.retry, askAgain) }
    }

    /// 「[Opus 5.5] Asks the node for the oldest held, and the next while it takes them. While it refuses, what」
    /// 「[Opus 5.5] has waited hold goes to Sentry, and the rest is asked again after retry.」
    private static func askAgain() {
        lock.lock()
        guard let first = held.first else {
            retrying = false
            lock.unlock()
            return
        }
        if !offered.isEmpty {
            // 「[Opus 5.5] A flush is asking the node for what is held: this asks after retry, not beside it.」
            lock.unlock()
            later(holding.retry, askAgain)
            return
        }
        // 「[Opus 5.5] In posting, as a first send is, and marked under the same lock a flush takes what is held」
        // 「[Opus 5.5] under: a flush waits for this ask, and one that cannot wait longer does not take this one.」
        // 「[Opus 5.5] So what this ask gets taken is not asked again by the flush, nor sent to Sentry.」
        posting.enter()
        askingNow = first.one
        lock.unlock()
        asking(first.asked) { took in
            defer { posting.leave() }
            lock.lock()
            askingNow = nil
            if took {
                held.removeAll { $0.one == first.one }
                keep()
                lock.unlock()
                askAgain()
                return
            }
            // 「[Opus 5.5] Only the one the node just refused goes to Sentry, once it has waited hold; the next is」
            // 「[Opus 5.5] asked at once, so none goes to Sentry having waited behind it unasked. One taken up from」
            // 「[Opus 5.5] an earlier process waits on while nothing could start Sentry for it.」
            let gone = first.since <= now().addingTimeInterval(-holding.hold) && (!first.restored || canSend())
            if gone {
                held.removeAll { $0.one == first.one }
                keep()
            }
            let more = !held.isEmpty
            retrying = more
            lock.unlock()
            if gone {
                toSentry(first.error, first.begin)
                if more { askAgain() }
            } else if more {
                later(holding.retry, askAgain)
            }
        }
    }

    /// 「[Opus 5.5] What is on its way to the node, so a flush waits for it too.」
    private static let posting = DispatchGroup()

    /// 「[Opus 5.5] Asks the node, and says whether it took what it was sent: a 2xx. A test answers in its place.」
    static var asking: (URLRequest, @escaping (Bool) -> Void) -> Void = { asked, took in
        URLSession.shared.dataTask(with: asked) { _, answer, _ in
            took((answer as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false)
        }.resume()
    }

    /// 「[Opus 5.5] Sends to Sentry as before. A test reads it in its place.」
    static var toSentry: (SacredError, @escaping () -> Void) -> Void = { error, begin in
        if SentrySDK.isEnabled {
            SentrySDK.capture(event: Report.event(error))
        } else {
            Report.onMain {
                begin()
                SentrySDK.capture(event: Report.event(error))
            }
        }
    }

    /// 「[Opus 5.5] Where a node takes Errors from this sender: QNTX's ix/sentry, as a DSN of the node names it.」
    static func errorsAt(_ node: String, sender: String) -> URL? {
        let base = node.hasSuffix("/") ? String(node.dropLast()) : node
        guard base.hasPrefix("https://") || base.hasPrefix("http://") else { return nil }
        var at = URLComponents(string: base + "/ix/sentry/api/1/envelope/")
        at?.queryItems = [URLQueryItem(name: "sentry_key", value: sender), URLQueryItem(name: "sentry_version", value: "7")]
        return at?.url
    }

    /// 「[Opus 5.5] One event as an envelope of one item, as Sentry's own transport writes it.」
    static func envelope(of event: Event) -> Data? {
        guard let said = try? JSONSerialization.data(withJSONObject: event.serialize()) else { return nil }
        var envelope = Data("{}\n{\"type\":\"event\"}\n".utf8)
        envelope.append(said)
        envelope.append(Data("\n".utf8))
        return envelope
    }

    /// 「[Opus 5.5] A step taken: an Error sent after it carries the steps that led to it. One taken before」
    /// 「[Opus 5.5] the client is started is not kept.」
    public static func step(_ what: String, category: String) {
        let crumb = Breadcrumb(level: .info, category: category)
        crumb.message = what
        SentrySDK.addBreadcrumb(crumb)
    }

    /// 「[Opus 5.5] Waits for what is waiting to leave, what waits for the main thread among it. The node is asked」
    /// 「[Opus 5.5] once more for what it refused. With a file, what it still does not take stays held and kept, for」
    /// 「[Opus 5.5] this process or the next; with none, the process may not come back, and Sentry gets it now.」
    public static func flush(timeout: TimeInterval) {
        let until = DispatchTime.now() + timeout
        // 「[Opus 5.5] First sends still asking the node are waited for: what it refuses of them is held, and」
        // 「[Opus 5.5] so taken below.」
        _ = posting.wait(timeout: until)
        lock.lock()
        // 「[Opus 5.5] Taken, and marked offered, under one lock: what a retry or an earlier flush is asking now」
        // 「[Opus 5.5] is left to it.」
        let waited = held.filter { $0.one != askingNow && !offered.contains($0.one) }
        let kept = keeping != nil
        if kept {
            offered.formUnion(waited.map(\.one))
        } else {
            let taking = Set(waited.map(\.one))
            held.removeAll { taking.contains($0.one) }
        }
        lock.unlock()
        for waiting in waited {
            posting.enter()
            asking(waiting.asked) { took in
                defer { posting.leave() }
                guard kept else {
                    if !took { toSentry(waiting.error, waiting.begin) }
                    return
                }
                // 「[Opus 5.5] Kept: what the node takes leaves what is held, and what it refuses stays, written once」
                // 「[Opus 5.5] more. What the file still does not have would end with the process: Sentry gets it now.」
                lock.lock()
                offered.remove(waiting.one)
                if !took { keep() }
                // 「[Opus 5.5] One taken up from an earlier process, with nothing that could start Sentry, stays held:」
                // 「[Opus 5.5] sent now it would be lost, held it may yet be taken.」
                let lost = !took && unkept.contains(waiting.one) && (!waiting.restored || canSend())
                if took || lost {
                    held.removeAll { $0.one == waiting.one }
                    keep()
                }
                lock.unlock()
                if lost { toSentry(waiting.error, waiting.begin) }
            }
        }
        _ = posting.wait(timeout: until)
        if Thread.isMainThread {
            drain()
        } else {
            let drained = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                drain()
                drained.signal()
            }
            _ = drained.wait(timeout: .now() + timeout)
        }
        SentrySDK.flush(timeout: timeout)
    }

    /// 「[Opus 5.5] Done now on the main thread, after what waited before it; from another, as soon as the main」
    /// 「[Opus 5.5] thread is free or flush is called on it.」
    private static func onMain(_ what: @escaping () -> Void) {
        lock.lock()
        waiting.append(what)
        lock.unlock()
        if Thread.isMainThread { drain() } else { DispatchQueue.main.async { drain() } }
    }

    private static func drain() {
        while true {
            lock.lock()
            let next = waiting.isEmpty ? nil : waiting.removeFirst()
            lock.unlock()
            guard let next else { return }
            next()
        }
    }

    static func event(_ error: SacredError) -> Event {
        let event = Event(level: level(error.severity))
        event.message = SentryMessage(formatted: error.title)
        event.tags = tags.merging(
            ["surface": error.context.surface, "region": error.context.region ?? ""], uniquingKeysWith: { _, own in own })
        // 「[Opus 5.5] One issue for one failure, whatever its words said this time.」
        event.fingerprint = [error.context.region ?? "", error.title]
        do {
            let whole = try JSONSerialization.jsonObject(with: JSONEncoder().encode(error))
            event.context = ["sacred_error": whole as? [String: Any] ?? [:]]
        } catch let unwritten {
            // 「[Opus 5.5] It is sent all the same, and says why it is not whole.」
            event.context = ["sacred_error": ["id": error.id, "why": error.why, "unwritten": String(reflecting: unwritten)]]
        }
        return event
    }

    private static func level(_ severity: Severity) -> SentryLevel {
        switch severity {
        case .info: return .info
        case .warn: return .warning
        case .error: return .error
        case .panic: return .fatal
        }
    }
}
