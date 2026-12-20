// 「[Opus 5.5] An Error in the shape of proto/sacred/error/v1/error.proto, read beside the one before it.」

/// 「[Opus 5.5] One thing said, by whom, and from which line of code. Empty is not said.」
public struct Link: Equatable, Sendable {
    public var source: String
    public var location: String
    public var message: String

    public init(source: String = "", location: String = "", message: String = "") {
        self.source = source
        self.location = location
        self.message = message
    }
}

struct Given: Equatable, Sendable {
    var members: [String: JSONValue]
    var chain: [Link]
    var before: [Link]
    var passed: [Link]

    mutating func hop(_ link: Link) {
        var list: [JSONValue] = []
        if case .array(let there)? = members["passed"] { list = there }
        list.append(.object(["location": .string(link.location), "message": .string(link.message)]))
        members["passed"] = .array(list)
        passed.append(link)
    }
}

struct NotTheShape: Error {
    let why: String
}

struct Member: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ name: String) { stringValue = name }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { nil }
}

enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        if let members = try? decoder.container(keyedBy: Member.self) {
            var read: [String: JSONValue] = [:]
            for key in members.allKeys { read[key.stringValue] = try members.decode(JSONValue.self, forKey: key) }
            self = .object(read)
            return
        }
        if var list = try? decoder.unkeyedContainer() {
            var read: [JSONValue] = []
            while !list.isAtEnd { read.append(try list.decode(JSONValue.self)) }
            self = .array(read)
            return
        }
        let one = try decoder.singleValueContainer()
        if one.decodeNil() {
            self = .null
        } else if let b = try? one.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? one.decode(Int64.self) {
            self = .int(n)
        } else if let n = try? one.decode(UInt64.self) {
            self = .uint(n)
        } else if let d = try? one.decode(Double.self) {
            self = .double(d)
        } else {
            self = .string(try one.decode(String.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .object(let members):
            var c = encoder.container(keyedBy: Member.self)
            for (name, value) in members { try c.encode(value, forKey: Member(name)) }
        case .array(let list):
            var c = encoder.unkeyedContainer()
            for value in list { try c.encode(value) }
        case .null:
            var c = encoder.singleValueContainer()
            try c.encodeNil()
        case .bool(let b):
            var c = encoder.singleValueContainer()
            try c.encode(b)
        case .int(let n):
            var c = encoder.singleValueContainer()
            try c.encode(n)
        case .uint(let n):
            var c = encoder.singleValueContainer()
            try c.encode(n)
        case .double(let d):
            var c = encoder.singleValueContainer()
            try c.encode(d)
        case .string(let s):
            var c = encoder.singleValueContainer()
            try c.encode(s)
        }
    }
}

extension SacredError {
    /// 「[Opus 5.5] Why: outermost first, root cause last. In the shape before, the why is one link.」
    public var chain: [Link] {
        if let given { return given.chain }
        let link = Link(source: source ?? "", location: location ?? "", message: why)
        return link == Link() ? [] : [link]
    }

    /// 「[Opus 5.5] What led up to it. The shape before does not say which of its trace came afterwards,」
    /// 「[Opus 5.5] so all of it is here.」
    public var before: [Link] {
        if let given { return given.before }
        var lines = trace.map { Link(message: $0) }
        if let rawStderr, !rawStderr.isEmpty { lines.append(Link(source: "stderr", message: rawStderr)) }
        if let jsStack, !jsStack.isEmpty { lines.append(Link(source: "js_stack", message: jsStack)) }
        if !at.isEmpty, !Self.aTime(at) { lines.append(Link(source: "at", message: at)) }
        if requiresReload, code != nil { lines.append(Link(source: "requires_reload", message: "true")) }
        return lines
    }

    /// 「[Opus 5.5] Each layer it crossed afterwards.」
    public var passed: [Link] { given?.passed ?? [] }

    /// 「[Opus 5.5] The error in the shape of error.proto, and itself when it is in it. What the shape has」
    /// 「[Opus 5.5] no field for stands in before.」
    public var defined: SacredError {
        guard given == nil else { return self }
        var m: [String: JSONValue] = [
            "id": .string(id), "severity": .string("SEVERITY_" + severity.rawValue.uppercased()),
            "title": .string(title), "surface": .string(context.surface),
        ]
        if Self.aTime(at) { m["at"] = .string(at) }
        if let code = code ?? (requiresReload ? Code.reload : nil) {
            m["code"] = .object(["domain": .string(code.domain), "reason": .string(code.reason)])
        }
        for (name, list) in [("chain", chain), ("before", before)] where !list.isEmpty {
            m[name] = .array(
                list.map { link in
                    var said: [String: JSONValue] = [:]
                    for (name, word) in [("source", link.source), ("location", link.location), ("message", link.message)]
                    where !word.isEmpty {
                        said[name] = .string(word)
                    }
                    return .object(said)
                })
        }
        for (name, word) in [("region", context.region), ("call", ffiCall)] {
            if let word, !word.isEmpty { m[name] = .string(word) }
        }
        // 「[Opus 5.5] An empty payload is one: raw is kept when it is there, as path is.」
        if let raw { m["raw"] = .string(raw) }
        if let path { m["path"] = .string(path) }
        if let anchor = context.anchor, anchor.x.isFinite, anchor.y.isFinite { m["anchor"] = .object(["x": .double(anchor.x), "y": .double(anchor.y)]) }
        return (try? SacredError(.object(m))) ?? self
    }

    init(_ value: JSONValue) throws {
        guard case .object(let m) = value else { throw NotTheShape(why: "not a JSON object") }
        let chain = try Self.links(m, "chain")
        let before = try Self.links(m, "before")
        let passed = try Self.links(m, "passed")
        let severities: [String: Severity] = [
            "SEVERITY_INFO": .info, "SEVERITY_WARN": .warn, "SEVERITY_ERROR": .error, "SEVERITY_PANIC": .panic,
        ]
        guard let severity = severities[try Self.text(m, "severity") ?? ""] else {
            throw NotTheShape(why: "it has no severity")
        }
        let at = try Self.text(m, "at")
        if let at, !Self.aTime(at) { throw NotTheShape(why: "at is not a time") }
        let code = try Self.inside(m, "code").map {
            Code(domain: try Self.text($0, "domain") ?? "", reason: try Self.text($0, "reason") ?? "")
        }
        let anchor = try Self.inside(m, "anchor").map {
            Anchor(x: try Self.number($0, "x"), y: try Self.number($0, "y"))
        }
        func said(_ name: String) throws -> String? {
            let s = try Self.text(m, name)
            return s == "" ? nil : s
        }
        self.init(
            id: try Self.text(m, "id") ?? "", severity: severity,
            context: Context(surface: try Self.text(m, "surface") ?? "", region: try said("region"), anchor: anchor),
            title: try Self.text(m, "title") ?? "", why: chain.map(\.message).joined(separator: ": "),
            trace: (before + passed).map(\.message), raw: try Self.text(m, "raw"), at: at ?? "",
            source: chain.first.flatMap { $0.source.isEmpty ? nil : $0.source }, ffiCall: try said("call"),
            location: chain.first.flatMap { $0.location.isEmpty ? nil : $0.location }, code: code,
            path: try Self.text(m, "path"))
        requiresReload = code == Code.reload || before.contains(Link(source: "requires_reload", message: "true"))
        given = Given(members: m, chain: chain, before: before, passed: passed)
        if let missing = unmade { throw NotTheShape(why: missing) }
    }

    private static func text(_ from: [String: JSONValue], _ name: String) throws -> String? {
        switch from[name] {
        case nil, .null?: return nil
        case .string(let s)?: return s
        default: throw NotTheShape(why: "\(name) is not a string")
        }
    }

    private static func number(_ from: [String: JSONValue], _ name: String) throws -> Double {
        switch from[name] {
        case nil, .null?: return 0
        case .int(let n)?: return Double(n)
        case .uint(let n)?: return Double(n)
        case .double(let d)?: return d
        default: throw NotTheShape(why: "anchor needs numeric x and y")
        }
    }

    private static func inside(_ from: [String: JSONValue], _ name: String) throws -> [String: JSONValue]? {
        switch from[name] {
        case nil, .null?: return nil
        case .object(let members)?: return members
        default: throw NotTheShape(why: "\(name) is not an object")
        }
    }

    private static func links(_ from: [String: JSONValue], _ name: String) throws -> [Link] {
        switch from[name] {
        case nil, .null?: return []
        case .array(let list)?:
            return try list.map { one in
                guard case .object(let link) = one else { throw NotTheShape(why: "\(name) holds what is no link") }
                return Link(
                    source: try text(link, "source") ?? "", location: try text(link, "location") ?? "",
                    message: try text(link, "message") ?? "")
            }
        default: throw NotTheShape(why: "\(name) is no list of links")
        }
    }

    /// 「[Opus 5.5] A time as RFC 3339 writes one.」
    static func aTime(_ s: String) -> Bool {
        let b = Array(s.utf8)
        let shape = Array("0000-00-00T00:00:00".utf8)
        let zero = UInt8(ascii: "0")
        func digit(_ k: Int) -> Bool { k < b.count && b[k] >= zero && b[k] <= UInt8(ascii: "9") }
        func two(_ k: Int) -> Int { Int(b[k] - zero) * 10 + Int(b[k + 1] - zero) }
        guard b.count > shape.count else { return false }
        for (k, c) in shape.enumerated() where !(c == zero ? digit(k) : b[k] == c) { return false }
        let year = two(0) * 100 + two(2)
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [0, 31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        let month = two(5)
        guard month >= 1, month <= 12, two(8) >= 1, two(8) <= days[month] else { return false }
        guard two(11) <= 23, two(14) <= 59, two(17) <= 59 else { return false }
        var k = shape.count
        if b[k] == UInt8(ascii: ".") {
            k += 1
            let from = k
            while digit(k) { k += 1 }
            if k == from { return false }
        }
        guard k < b.count else { return false }
        if b[k] == UInt8(ascii: "Z") { return k + 1 == b.count }
        guard b[k] == UInt8(ascii: "+") || b[k] == UInt8(ascii: "-"), b.count == k + 6 else { return false }
        guard b[k + 3] == UInt8(ascii: ":"), digit(k + 1), digit(k + 2), digit(k + 4), digit(k + 5) else { return false }
        return two(k + 1) <= 23 && two(k + 4) <= 59
    }
}
