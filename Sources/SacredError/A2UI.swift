import Foundation

// "that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"
// "would rather have that relationship be explicit"
// "sacred needs to cohere with A2UI idea of presenting an error to the user"

/// 「[Fable 5.2] Whose word an A2UI error's code is.」
public let a2uiDomain = "a2ui.org"

/// 「[Fable 5.2] The payload under A2UI v1.0's top-level `error` key」
/// 「[Fable 5.2] (https://a2ui.org/specification/v1.0-a2ui/#error). `surfaceId` and」
/// 「[Fable 5.2] `functionCallId` are mutually exclusive there, and so they are here.」
public struct A2UIError: Codable, Equatable, Sendable {
    public var code: String
    public var message: String
    public var surfaceId: String?
    public var functionCallId: String?
    public var path: String?

    public init(code: String, message: String, surfaceId: String? = nil, functionCallId: String? = nil, path: String? = nil) {
        self.code = code
        self.message = message
        self.surfaceId = surfaceId
        self.functionCallId = functionCallId
        self.path = path
    }
}

/// 「[Fable 5.2] Thrown when an Error made without a code is asked for as A2UI's error.」
public struct HasNoCode: Error, Equatable, Sendable, CustomStringConvertible {
    public let title: String
    public let asked: String
    public var description: String { "\"\(title)\" has no code, and \(asked)" }
}

extension SacredError {
    /// 「[Fable 5.2] The Error as A2UI's `error`: its code, its title as the message,」
    /// 「[Fable 5.2] where it happened as the surface or the call that failed, and its」
    /// 「[Fable 5.2] path. A2UI requires a code, and an Error made without one is not」
    /// 「[Fable 5.2] given one here.」
    public func asA2UI() throws -> A2UIError {
        guard let code else { throw HasNoCode(title: title, asked: "A2UI's error requires one") }
        return A2UIError(
            code: code.reason, message: title, surfaceId: ffiCall == nil ? context.surface : nil, functionCallId: ffiCall,
            path: path)
    }
}

extension Severity {
    /// 「[Fable 5.2] As A2UI's `ValidationResult` spells it: error, warning or info.」
    /// 「[Fable 5.2] A2UI has no panic, and a panic is an error there.」
    public var a2ui: String {
        switch self {
        case .warn: return "warning"
        case .info: return "info"
        case .error, .panic: return "error"
        }
    }

    /// 「[Fable 5.2] Reads A2UI's spelling. A label outside its three is not one.」
    public init?(a2ui label: String) {
        switch label {
        case "error": self = .error
        case "warning": self = .warn
        case "info": self = .info
        default: return nil
        }
    }
}

extension Origin {
    private struct Message: Decodable {
        var error: A2UIError?
    }

    /// 「[Fable 5.2] The A2UI `error` message `asked` answered with. Its code, message,」
    /// 「[Fable 5.2] surface, call and path are the renderer's. A2UI's error has no id,」
    /// 「[Fable 5.2] time or severity, so those are this layer's: the why says it came as」
    /// 「[Fable 5.2] an A2UI error, and the message is kept whole as the raw. An answer」
    /// 「[Fable 5.2] that is not an A2UI error is this layer's finding, as with `receive`.」
    public func receiveA2UI(_ asked: String, _ answered: Data, file: String = #fileID, line: Int = #line) -> SacredError {
        let whole = String(data: answered, encoding: .utf8) ?? notText + answered.base64EncodedString()
        let notOne: String
        do {
            let message = try JSONDecoder().decode(Message.self, from: answered)
            if let said = message.error {
                if said.code.isEmpty {
                    notOne = "its error has no code"
                } else if said.message.isEmpty {
                    notOne = "its error has no message"
                } else if said.surfaceId != nil && said.functionCallId != nil {
                    notOne = "its error names both a surface and a function call"
                } else {
                    return make(
                        What(
                            severity: .error, context: Context(surface: said.surfaceId ?? asked), title: said.message,
                            why: "\(asked) said so as an A2UI error", raw: whole, ffiCall: said.functionCallId,
                            code: Code(domain: a2uiDomain, reason: said.code), path: said.path),
                        file: file, line: line)
                }
            } else {
                notOne = "it has no error"
            }
        } catch {
            notOne = String(describing: error)
        }
        return make(
            What(
                severity: .error, context: Context(surface: asked),
                title: "\(asked) did not answer with an A2UI error", why: notOne, raw: whole),
            file: file, line: line)
    }
}
