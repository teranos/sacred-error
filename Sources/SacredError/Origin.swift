import Foundation

// "An Error is the entity any layer emits when something breaks intention."
// "each adding things only they can now"
// "make it so the system cannot lie"

/// 「[Fable 5.2] What the layer where it broke knows, and only that.」
public struct What: Sendable {
    public var severity: Severity
    public var context: Context
    /// 「[Fable 5.2] What did not happen, as the person meets it.」
    public var title: String
    /// 「[Fable 5.2] What was said of it: the cause's own words.」
    public var why: String
    /// 「[Fable 5.2] What a program reads of it, with whose word it is.」
    public var code: Code?
    /// 「[Fable 5.2] The JSON pointer to what failed: A2UI's `path`.」
    public var path: String?
    /// 「[Fable 5.2] The payload that failed, whole.」
    public var raw: String?
    public var ffiCall: String?
    public var jsStack: String?
    public var rawStderr: String?
    public var requiresReload: Bool

    public init(
        severity: Severity, context: Context, title: String, why: String, raw: String? = nil,
        ffiCall: String? = nil, jsStack: String? = nil, rawStderr: String? = nil, requiresReload: Bool = false,
        code: Code? = nil, path: String? = nil
    ) {
        self.code = code
        self.path = path
        self.severity = severity
        self.context = context
        self.title = title
        self.why = why
        self.raw = raw
        self.ffiCall = ffiCall
        self.jsStack = jsStack
        self.rawStderr = rawStderr
        self.requiresReload = requiresReload
    }
}

/// 「[Fable 5.2] One layer that makes Errors: an app, an extension, a widget. It is」
/// 「[Fable 5.2] named once, and every Error it makes carries that name as its source.」
public final class Origin: @unchecked Sendable {
    private let name: String
    private let defined: Bool
    private let lock = NSLock()
    private var made: UInt64 = 0

    /// 「[Opus 5.5] `defined` makes its Errors in the shape of error.proto. Whoever it sends them to reads that shape first.」
    public init(_ name: String, defined: Bool = false) {
        self.name = name
        self.defined = defined
    }

    /// 「[Fable 5.2] The Error of something that broke here. The id, the time, the」
    /// 「[Fable 5.2] source and the line of code that called are this package's to say. A」
    /// 「[Fable 5.2] `What` that leaves out where or its title is itself what broke, and」
    /// 「[Fable 5.2] the Error says so at panic severity with what was given in its raw.」
    public func make(_ what: What, file: String = #fileID, line: Int = #line) -> SacredError {
        lock.lock()
        made += 1
        let n = made
        lock.unlock()
        let now = Date()
        var e = SacredError(
            id: "\(name)-\(Int64(now.timeIntervalSince1970 * 1000))-\(n)", severity: what.severity,
            context: what.context, title: what.title, why: what.why, raw: what.raw,
            at: ISO8601DateFormatter().string(from: now), source: name, ffiCall: what.ffiCall,
            location: "\(file):\(line)", jsStack: what.jsStack, rawStderr: what.rawStderr,
            requiresReload: what.requiresReload, code: what.code, path: what.path)
        if let missing = e.unmade {
            e.code = nil
            e.raw = String(describing: what)
            e.why = missing
            e.title = "an Error was made that is not one"
            e.severity = .panic
            if e.context.surface.isEmpty { e.context.surface = name }
        }
        return defined ? e.defined : e
    }

    /// 「[Fable 5.2] What the layer this one asked answered with, when it failed. The」
    /// 「[Fable 5.2] other layer's Error comes back as it made it. An answer that is not」
    /// 「[Fable 5.2] an Error is this layer's own finding: it says that `asked` did not」
    /// 「[Fable 5.2] answer with one and why not, and keeps the answer whole as its raw.」
    /// 「[Fable 5.2] It never makes the other layer's Error for it.」
    public func receive(_ asked: String, _ answered: Data, file: String = #fileID, line: Int = #line) -> SacredError {
        do {
            return try JSONDecoder().decode(SacredError.self, from: answered)
        } catch {
            return make(
                What(
                    severity: .error, context: Context(surface: asked),
                    title: "\(asked) did not answer with an Error", why: String(describing: error),
                    raw: String(data: answered, encoding: .utf8) ?? notText + answered.base64EncodedString()),
                file: file, line: line)
        }
    }
}

/// 「[Fable 5.2] Marks a raw that was not UTF-8: its bytes follow as base64, every one.」
public let notText = "not UTF-8, as base64: "
