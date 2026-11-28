import Foundation

// "that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"
// "would rather have that relationship be explicit"

/// 「[Fable 5.2] Whose word an A2A reason is.」
public let a2aDomain = "a2a-protocol.org"
/// 「[Fable 5.2] The A2A detail that names the reason and its domain.」
public let a2aErrorInfo = "type.googleapis.com/google.rpc.ErrorInfo"
/// 「[Fable 5.2] The A2A detail an Error rides in, whole, under `sacredErrorDetail`.」
public let a2aStruct = "type.googleapis.com/google.protobuf.Struct"
public let sacredErrorDetail = "sacredError"

extension SacredError {
    /// 「[Fable 5.2] The Error as A2A's error, as JSON」
    /// 「[Fable 5.2] (https://a2a-protocol.org/latest/specification/#332-error-handling):」
    /// 「[Fable 5.2] its title as the message, its code as the `ErrorInfo` detail, and the」
    /// 「[Fable 5.2] Error itself, whole, as a `Struct` detail. A2A names a reason for」
    /// 「[Fable 5.2] every error, and an Error made without a code is not given one.」
    public func asA2A() throws -> Data {
        guard let code else { throw HasNoCode(title: title, asked: "A2A's error names a reason") }
        let whole = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self))
        let said: [String: Any] = [
            "message": title,
            "details": [
                ["@type": a2aErrorInfo, "reason": code.reason, "domain": code.domain],
                ["@type": a2aStruct, sacredErrorDetail: whole],
            ],
        ]
        return try JSONSerialization.data(withJSONObject: said, options: [.sortedKeys])
    }
}

extension Origin {
    /// 「[Fable 5.2] The A2A error `asked` answered with. An Error inside its details」
    /// 「[Fable 5.2] comes back as it was made. Without one, the message and the」
    /// 「[Fable 5.2] `ErrorInfo`'s reason and domain are the other agent's; A2A's error has」
    /// 「[Fable 5.2] no id, time, place or severity, so those are this layer's: the why」
    /// 「[Fable 5.2] says it came as an A2A error, and it is kept whole as the raw. An」
    /// 「[Fable 5.2] answer that is not an A2A error is this layer's finding.」
    public func receiveA2A(_ asked: String, _ answered: Data, file: String = #fileID, line: Int = #line) -> SacredError {
        let whole = String(data: answered, encoding: .utf8) ?? notText + answered.base64EncodedString()
        var notOne: String
        do {
            guard let said = try JSONSerialization.jsonObject(with: answered) as? [String: Any] else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "it is no object"))
            }
            var info: [String: Any]?
            for detail in said["details"] as? [[String: Any]] ?? [] {
                let kind = detail["@type"] as? String
                if kind == a2aStruct, let inside = detail[sacredErrorDetail] {
                    do {
                        return try JSONDecoder().decode(
                            SacredError.self, from: JSONSerialization.data(withJSONObject: inside))
                    } catch {
                        throw DecodingError.dataCorrupted(
                            .init(codingPath: [], debugDescription: "the Error in its details is not one: \(error)"))
                    }
                }
                if kind == a2aErrorInfo { info = detail }
            }
            let message = said["message"] as? String ?? ""
            let reason = info?["reason"] as? String ?? ""
            let domain = info?["domain"] as? String ?? ""
            if message.isEmpty {
                notOne = "it has no message"
            } else if info == nil {
                notOne = "its details name no reason"
            } else if reason.isEmpty {
                notOne = "its ErrorInfo has no reason"
            } else if domain.isEmpty {
                notOne = "its ErrorInfo names no domain"
            } else {
                return make(
                    What(
                        severity: .error, context: Context(surface: asked), title: message,
                        why: "\(asked) said so as an A2A error", raw: whole,
                        code: Code(domain: domain, reason: reason)),
                    file: file, line: line)
            }
        } catch {
            notOne = String(describing: error)
        }
        return make(
            What(
                severity: .error, context: Context(surface: asked),
                title: "\(asked) did not answer with an A2A error", why: notOne, raw: whole),
            file: file, line: line)
    }
}
