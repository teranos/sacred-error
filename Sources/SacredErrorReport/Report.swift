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

    /// 「[Opus 5.5] Starts the client, once, on the main thread: one started on another thread starts later,」
    /// 「[Opus 5.5] and what is sent before then is lost. An app that names no DSN is not started.」
    public static func start(dsn: String?, release: String, tags said: [String: String] = [:]) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { start(dsn: dsn, release: release, tags: said) }
            return
        }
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

    /// 「[Opus 5.5] Sends an Error whole. Where the client is not started yet, begin starts it, on the main」
    /// 「[Opus 5.5] thread, and the Error is sent after.」
    public static func send(_ error: SacredError, begin: @escaping () -> Void) {
        if SentrySDK.isEnabled {
            SentrySDK.capture(event: event(error))
        } else {
            DispatchQueue.main.async {
                begin()
                SentrySDK.capture(event: event(error))
            }
        }
    }

    /// 「[Opus 5.5] A step taken: an Error sent after it carries the steps that led to it.」
    public static func step(_ what: String, category: String) {
        let crumb = Breadcrumb(level: .info, category: category)
        crumb.message = what
        SentrySDK.addBreadcrumb(crumb)
    }

    /// 「[Opus 5.5] Waits for what is waiting to leave.」
    public static func flush(timeout: TimeInterval) {
        SentrySDK.flush(timeout: timeout)
    }

    static func event(_ error: SacredError) -> Event {
        let event = Event(level: level(error.severity))
        event.message = SentryMessage(formatted: error.title)
        event.tags = tags.merging(
            ["surface": error.context.surface, "region": error.context.region ?? ""], uniquingKeysWith: { _, own in own })
        // 「[Opus 5.5] One issue for one failure, whatever its words said this time.」
        event.fingerprint = [error.context.region ?? "", error.title]
        var whole: [String: Any] = [
            "id": error.id, "why": error.why, "at": error.at, "location": error.location ?? "", "raw": error.raw ?? "",
        ]
        whole["trace"] = error.trace
        event.context = ["sacred_error": whole]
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
