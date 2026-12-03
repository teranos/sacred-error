// The Sacred Error, in Swift. `src/lib.rs` writes this shape, and `error.ts`
// and `Error.elm` read it; this reads and writes it too, and the tests beside
// it pin the same contract the other three pin. ERROR.md is the axiom.

import Foundation

/// A closed set of four. An unknown label fails the decode, as it does in
/// Rust, TypeScript and Elm: a failure that arrives mislabelled is worse than
/// one that arrives loudly broken.
public enum Severity: String, Codable, Sendable, CaseIterable {
    case info, warn, error, panic
}

/// Where the cursor was when the failing action fired, when a touch fired it.
public struct Anchor: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Where it happened, which is what decides where it is drawn.
public struct Context: Codable, Equatable, Sendable {
    public var surface: String
    public var region: String?
    public var anchor: Anchor?

    public init(surface: String, region: String? = nil, anchor: Anchor? = nil) {
        self.surface = surface
        self.region = region
        self.anchor = anchor
    }
}

// "Stringly-typed envelopes. A failure crossing a layer boundary must be the `Error` type, not a free-form string."
/// 「[Fable 5.2] What a program reads of an Error: a reason, and the domain whose」
/// 「[Fable 5.2] vocabulary the reason is a word of. A2A's `TASK_NOT_FOUND` is a word of」
/// 「[Fable 5.2] `a2a-protocol.org`; a node's own refusal is a word of that node's.」
public struct Code: Codable, Equatable, Sendable {
    public var domain: String
    public var reason: String

    /// 「[Opus 5.5] The code of an Error a person gets past by reloading the page.」
    public static let reload = Code(domain: "laye", reason: "RELOAD_REQUIRED")

    public init(domain: String, reason: String) {
        self.domain = domain
        self.reason = reason
    }
}

/// One failure, whole. It is an `Error` in Swift's sense too, so it is what
/// is thrown: what crosses a boundary is this value, never its words.
///
/// "make it so the system cannot lie"
/// 「[Fable 5.2] Its fields are read and never written outside this package: one is」
/// 「[Fable 5.2] made by an `Origin` where something broke, received from the layer that」
/// 「[Fable 5.2] was asked, or passed on with a hop's line.」
public struct SacredError: Error, Codable, Equatable, Sendable {
    public internal(set) var id: String
    public internal(set) var severity: Severity
    public internal(set) var context: Context
    public internal(set) var title: String
    public internal(set) var why: String
    /// 「[Fable 5.2] What a program reads of it, with whose word it is.」
    public internal(set) var code: Code?
    /// 「[Fable 5.2] The JSON pointer to what failed: A2UI's `path`.」
    public internal(set) var path: String?
    public internal(set) var trace: [String]
    public internal(set) var raw: String?
    public internal(set) var at: String
    public internal(set) var source: String?
    public internal(set) var ffiCall: String?
    public internal(set) var location: String?
    public internal(set) var jsStack: String?
    public internal(set) var rawStderr: String?
    public internal(set) var requiresReload: Bool
    /// 「[Opus 5.5] Of an Error that arrived in the shape of error.proto. It leaves as it came: a member」
    /// 「[Opus 5.5] this package does not read yet is still there. The fields above are how it reads.」
    var given: Given?

    init(
        id: String, severity: Severity, context: Context, title: String, why: String,
        trace: [String] = [], raw: String? = nil, at: String, source: String? = nil,
        ffiCall: String? = nil, location: String? = nil, jsStack: String? = nil,
        rawStderr: String? = nil, requiresReload: Bool = false, code: Code? = nil, path: String? = nil
    ) {
        self.code = code
        self.path = path
        self.id = id
        self.severity = severity
        self.context = context
        self.title = title
        self.why = why
        self.trace = trace
        self.raw = raw
        self.at = at
        self.source = source
        self.ffiCall = ffiCall
        self.location = location
        self.jsStack = jsStack
        self.rawStderr = rawStderr
        self.requiresReload = requiresReload
    }

    // The wire's own spelling, which is serde's: snake_case, as lib.rs writes it.
    enum CodingKeys: String, CodingKey {
        case id, severity, context, title, why, code, path, trace, raw, at, source, location
        case ffiCall = "ffi_call"
        case jsStack = "js_stack"
        case rawStderr = "raw_stderr"
        case requiresReload = "requires_reload"
    }

    public init(from decoder: Decoder) throws {
        let members = try decoder.container(keyedBy: Member.self)
        if !members.contains(Member("context")), members.contains(Member("surface")) {
            do {
                self = try SacredError(JSONValue(from: decoder))
            } catch let not as NotTheShape {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: not.why))
            }
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        severity = try c.decode(Severity.self, forKey: .severity)
        context = try c.decode(Context.self, forKey: .context)
        title = try c.decode(String.self, forKey: .title)
        why = try c.decode(String.self, forKey: .why)
        code = try c.decodeIfPresent(Code.self, forKey: .code)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        trace = try c.decodeIfPresent([String].self, forKey: .trace) ?? []
        raw = try c.decodeIfPresent(String.self, forKey: .raw)
        at = try c.decode(String.self, forKey: .at)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        ffiCall = try c.decodeIfPresent(String.self, forKey: .ffiCall)
        location = try c.decodeIfPresent(String.self, forKey: .location)
        jsStack = try c.decodeIfPresent(String.self, forKey: .jsStack)
        rawStderr = try c.decodeIfPresent(String.self, forKey: .rawStderr)
        requiresReload = try c.decodeIfPresent(Bool.self, forKey: .requiresReload) ?? false
        if let missing = unmade {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: missing))
        }
    }

    /// 「[Fable 5.2] Why this is no Error, or nil when it is one.」
    var unmade: String? {
        if id.isEmpty { return "it has no id" }
        if context.surface.isEmpty { return "it does not say where it happened" }
        if title.isEmpty { return "it has no title" }
        if let code, code.domain.isEmpty { return "its code names no domain" }
        if let code, code.reason.isEmpty { return "its code has no reason" }
        return nil
    }

    // "each step in the thread should only say their thing, nothing more"
    /// 「[Fable 5.2] The error as it came, with `hop` added to its trace. Nothing else changes.」
    public func pass(_ hop: String, file: String = #fileID, line: Int = #line) -> SacredError {
        var passed = self
        if passed.given != nil {
            passed.given?.hop(Link(location: "\(file):\(line)", message: hop))
        }
        passed.trace.append(hop)
        return passed
    }

    /// 「[Fable 5.2] The error as it came, placed where the touch was, when it carries」
    /// 「[Fable 5.2] no place yet: what only the surface that took the touch knows.」
    public func anchored(_ at: Anchor) -> SacredError {
        guard context.anchor == nil else { return self }
        var placed = self
        placed.context.anchor = at
        placed.given?.members["anchor"] = .object(["x": .double(at.x), "y": .double(at.y)])
        return placed
    }

    // What lib.rs omits, this omits: an empty trace, an absent field, a false reload.
    public func encode(to encoder: Encoder) throws {
        if let given {
            try JSONValue.object(given.members).encode(to: encoder)
            return
        }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(severity, forKey: .severity)
        try c.encode(context, forKey: .context)
        try c.encode(title, forKey: .title)
        try c.encode(why, forKey: .why)
        try c.encodeIfPresent(code, forKey: .code)
        try c.encodeIfPresent(path, forKey: .path)
        if !trace.isEmpty { try c.encode(trace, forKey: .trace) }
        try c.encodeIfPresent(raw, forKey: .raw)
        try c.encode(at, forKey: .at)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(ffiCall, forKey: .ffiCall)
        try c.encodeIfPresent(location, forKey: .location)
        try c.encodeIfPresent(jsStack, forKey: .jsStack)
        try c.encodeIfPresent(rawStderr, forKey: .rawStderr)
        if requiresReload { try c.encode(requiresReload, forKey: .requiresReload) }
    }

    /// Stable identity, so one failure is one element wherever it is drawn.
    public var key: String { id }
}

extension SacredError: LocalizedError {
    public var errorDescription: String? { title + ": " + why }
}
