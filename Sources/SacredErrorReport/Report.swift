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

    /// 「[Opus 5.5] Starts the client, once, on the main thread: one started on another thread starts later,」
    /// 「[Opus 5.5] and what is sent before then is lost. With no DSN nothing starts, and a later start may.」
    public static func start(dsn: String?, release: String, tags said: [String: String] = [:]) {
        guard let dsn, !dsn.isEmpty else { return }
        onMain {
            if started { return }
            started = true
            tags = said
            SentrySDK.start { options in
                options.dsn = dsn
                options.releaseName = release
                if let reading {
                    options.beforeSend = { event in
                        reading(event)
                        return nil
                    }
                }
            }
        }
    }

    /// 「[Opus 5.5] Sends an Error whole. Where the client is not started yet, begin starts it, on the main」
    /// 「[Opus 5.5] thread, and the Error is sent after.」
    public static func send(_ error: SacredError, begin: @escaping () -> Void) {
        if SentrySDK.isEnabled {
            SentrySDK.capture(event: event(error))
        } else {
            onMain {
                begin()
                SentrySDK.capture(event: event(error))
            }
        }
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
