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
    /// 「[Opus 5.5] does not take them. sender is who they are kept under there.」
    public static func start(node: String? = nil, sender: String = "app", dsn: String?, release: String, tags said: [String: String] = [:]) {
        if let node, let at = errorsAt(node, sender: sender) {
            nodeAt = at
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

    /// 「[Opus 5.5] Sends an Error whole: to the node first where there is one, and to Sentry when the node」
    /// 「[Opus 5.5] refuses it, is not reached, or does not answer in time.」
    public static func send(_ error: SacredError, begin: @escaping () -> Void) {
        guard let at = nodeAt, let envelope = envelope(of: event(error)) else {
            toSentry(error, begin)
            return
        }
        var asked = URLRequest(url: at, timeoutInterval: 5)
        asked.httpMethod = "POST"
        asked.setValue("application/x-sentry-envelope", forHTTPHeaderField: "Content-Type")
        asked.httpBody = envelope
        posting.enter()
        asking(asked) { took in
            if !took { toSentry(error, begin) }
            posting.leave()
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

    /// 「[Opus 5.5] Waits for what is waiting to leave, what waits for the main thread among it.」
    public static func flush(timeout: TimeInterval) {
        _ = posting.wait(timeout: .now() + timeout)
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
