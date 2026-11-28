import Foundation
import XCTest

@testable import SacredError

// The same JSON lib.rs's round-trip test asserts against, byte for byte. If
// Rust changes what it writes, this is what fails.
private let fromRust = #"""
    {"id":"err-test-1","severity":"error","context":{"surface":"rust-ffi","region":"deckbuilder","anchor":{"x":100.0,"y":50.0}},"title":"deck preset rejected","why":"preset[2].cards is empty","trace":["build_preset_decks"],"raw":"{\"id\":\"x\",\"cards\":[]}","at":"1234us"}
    """#

private func decoded(_ json: String) throws -> SacredError {
    try JSONDecoder().decode(SacredError.self, from: Data(json.utf8))
}

private func object(_ error: SacredError) throws -> [String: Any] {
    let data = try JSONEncoder().encode(error)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

final class WhatRustWritesThisReads: XCTestCase {
    func testEveryFieldArrives() throws {
        let e = try decoded(fromRust)
        XCTAssertEqual(e.id, "err-test-1")
        XCTAssertEqual(e.severity, .error)
        XCTAssertEqual(e.context, Context(surface: "rust-ffi", region: "deckbuilder", anchor: Anchor(x: 100, y: 50)))
        XCTAssertEqual(e.title, "deck preset rejected")
        XCTAssertEqual(e.why, "preset[2].cards is empty")
        XCTAssertEqual(e.trace, ["build_preset_decks"])
        XCTAssertEqual(e.raw, #"{"id":"x","cards":[]}"#)
        XCTAssertEqual(e.at, "1234us")
        XCTAssertEqual(e.key, "err-test-1")
    }

    func testWhatItWritesRoundTrips() throws {
        let e = try decoded(fromRust)
        XCTAssertEqual(try JSONDecoder().decode(SacredError.self, from: JSONEncoder().encode(e)), e)
    }

    func testTheSourceFieldsKeepTheirSnakeCaseNames() throws {
        let e = SacredError(
            id: "err-panic-1", severity: .panic, context: Context(surface: "prompt"), title: "wasm trapped",
            why: "panicked at lib.rs:42:8", at: "9876us", source: "rust-panic", ffiCall: "tsot_apply_action",
            location: "src/lib.rs:42:8", rawStderr: "thread main panicked\n", requiresReload: true)
        let v = try object(e)
        XCTAssertEqual(v["source"] as? String, "rust-panic")
        XCTAssertEqual(v["ffi_call"] as? String, "tsot_apply_action")
        XCTAssertEqual(v["location"] as? String, "src/lib.rs:42:8")
        XCTAssertEqual(v["raw_stderr"] as? String, "thread main panicked\n")
        XCTAssertEqual(v["requires_reload"] as? Bool, true)
        XCTAssertNil(v["js_stack"], "an absent field is omitted")
    }

    func testWhatIsDefaultIsOmitted() throws {
        let v = try object(SacredError(id: "x", severity: .info, context: Context(surface: "test"), title: "t", why: "w", at: "0us"))
        for omitted in ["trace", "raw", "source", "ffi_call", "location", "js_stack", "raw_stderr", "requires_reload"] {
            XCTAssertNil(v[omitted], "\(omitted) should be omitted")
        }
        let context = try XCTUnwrap(v["context"] as? [String: Any])
        XCTAssertNil(context["region"])
        XCTAssertNil(context["anchor"])
    }
}

final class WhatItRefuses: XCTestCase {
    // The axiom: an unknown severity fails rather than quietly becoming info.
    // Rust refuses it, TypeScript refuses it, Elm refuses it, and so does this.
    func testAnUnknownSeverityFails() {
        XCTAssertThrowsError(try decoded(fromRust.replacingOccurrences(of: #""error""#, with: #""critical""#)))
    }

    func testAMissingContextFails() {
        XCTAssertThrowsError(try decoded(#"{"id":"x","severity":"info","title":"t","why":"w","at":"0us"}"#))
    }

    func testAnAnchorWithAStringCoordinateFails() {
        XCTAssertThrowsError(
            try decoded(#"{"id":"x","severity":"info","context":{"surface":"s","anchor":{"x":"100","y":50}},"title":"t","why":"w","at":"0us"}"#))
    }

    func testNullIsNotAnError() {
        XCTAssertThrowsError(try decoded("null"))
    }
}

// "make it so the system cannot lie"
final class WhatALayerDoesWithAnError: XCTestCase {
    private let here = Origin("here")

    func testWhatIsReceivedIsWhatIsPassedOn() throws {
        let received = here.receive("build_preset_decks", Data(fromRust.utf8))
        XCTAssertEqual(received, try decoded(fromRust))
    }

    func testAnAnswerThatIsNoErrorIsThisLayersFinding() {
        for answered in [
            #"{"id":"x","severity":"mild","context":{"surface":"s"},"title":"t","why":"","at":"1"}"#,
            #"{"id":"ERR-1","error":"a runtime line opens only a plugin's route","timestamp":1}"#,
            #"{"id":"x"}"#,
            #"{"id":"","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}"#,
            "<html><title>502: Bad gateway</title></html>",
            "",
        ] {
            let received = here.receive("the node /api/phones", Data(answered.utf8))
            XCTAssertEqual(received.title, "the node /api/phones did not answer with an Error")
            XCTAssertEqual(received.raw, answered, "the answer was not kept whole")
            XCTAssertEqual(received.source, "here", "the finding is not this layer's")
            XCTAssertEqual(received.severity, .error)
            XCTAssertFalse(received.why.isEmpty)
        }
    }

    func testAnAnswerThatIsNotTextIsKeptWhole() {
        let received = here.receive("peer", Data([0xff, 0xfe, 0x78]))
        XCTAssertEqual(received.raw, "not UTF-8, as base64: //54")
    }

    func testWhatIsMadeSaysWhoWhenAndWhere() {
        let what = What(severity: .warn, context: Context(surface: "island"), title: "the press was not sent", why: "the node did not answer")
        let first = here.make(what)
        let second = here.make(what)
        XCTAssertEqual(first.source, "here")
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertFalse(first.at.isEmpty)
        XCTAssertTrue(first.location?.contains("SacredErrorTests.swift") ?? false)
        XCTAssertTrue(first.trace.isEmpty)
    }

    func testAWhatThatSaysNothingIsItselfTheError() {
        let made = here.make(What(severity: .warn, context: Context(surface: ""), title: "", why: "the store is gone"))
        XCTAssertEqual(made.severity, .panic)
        XCTAssertEqual(made.title, "an Error was made that is not one")
        XCTAssertTrue(made.raw?.contains("the store is gone") ?? false, "what was given is not kept")
    }

    // "each step in the thread should only say their thing, nothing more"
    func testAHopAddsOnlyItsOwnLine() throws {
        let received = try decoded(fromRust)
        var want = received
        want.trace = ["build_preset_decks", "the app asked the node"]
        XCTAssertEqual(received.pass("the app asked the node"), want)
    }
}

// "sacred needs to cohere with A2UI idea of presenting an error to the user"
final class AnErrorAndA2UIsError: XCTestCase {
    private let here = Origin("here")

    func testAnErrorIsWrittenAsA2UIsError() throws {
        let made = here.make(
            What(
                severity: .error, context: Context(surface: "user_profile_card"),
                title: "Expected stringOrPath, got integer", why: "", code: Code(domain: a2uiDomain, reason: "VALIDATION_FAILED"),
                path: "/components/0/text"))
        // 「[Fable 5.2] The spec's own example, "Standard validation error format".」
        XCTAssertEqual(
            try made.asA2UI(),
            A2UIError(
                code: "VALIDATION_FAILED", message: "Expected stringOrPath, got integer", surfaceId: "user_profile_card",
                path: "/components/0/text"))
    }

    func testAnErrorWithNoCodeIsNotWrittenAsA2UI() {
        let made = here.make(What(severity: .error, context: Context(surface: "s"), title: "the store is gone", why: ""))
        XCTAssertThrowsError(try made.asA2UI()) { XCTAssertEqual(($0 as? HasNoCode)?.title, "the store is gone") }
    }

    func testAnA2UIErrorIsReceived() throws {
        // 「[Fable 5.2] The spec's own example, "error (Function Invocation Error)".」
        let answered =
            #"{"version":"1.0","error":{"code":"INVALID_FUNCTION_CALL","message":"Malformed callRendererFunction payload.","functionCallId":"delete_file_call_9"}}"#
        let received = here.receiveA2UI("the renderer", Data(answered.utf8))
        XCTAssertEqual(received.code, Code(domain: "a2ui.org", reason: "INVALID_FUNCTION_CALL"))
        XCTAssertEqual(received.title, "Malformed callRendererFunction payload.")
        XCTAssertEqual(received.ffiCall, "delete_file_call_9")
        XCTAssertEqual(received.why, "the renderer said so as an A2UI error")
        XCTAssertEqual(received.raw, answered)
        XCTAssertEqual(received.source, "here")
        XCTAssertEqual(
            try received.asA2UI(),
            A2UIError(
                code: "INVALID_FUNCTION_CALL", message: "Malformed callRendererFunction payload.",
                functionCallId: "delete_file_call_9"))
    }

    func testWhatIsNoA2UIErrorIsThisLayersFinding() {
        for answered in [
            #"{"version":"1.0","action":{}}"#,
            #"{"error":{"message":"m"}}"#,
            #"{"error":{"code":"VALIDATION_FAILED","message":""}}"#,
            #"{"error":{"code":"c","message":"m","surfaceId":"s","functionCallId":"f"}}"#,
            "<html>",
            #"{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}"#,
        ] {
            let received = here.receiveA2UI("the renderer", Data(answered.utf8))
            XCTAssertEqual(received.title, "the renderer did not answer with an A2UI error")
            XCTAssertEqual(received.raw, answered)
            XCTAssertFalse(received.why.isEmpty)
        }
    }

    func testSeverityInA2UIsSpelling() {
        XCTAssertEqual(Severity.warn.a2ui, "warning")
        XCTAssertEqual(Severity.panic.a2ui, "error")
        for label in ["error", "warning", "info"] {
            XCTAssertEqual(Severity(a2ui: label)?.a2ui, label)
        }
        XCTAssertNil(Severity(a2ui: "warn"))
    }

    func testCodeAndPathCrossWithTheRest() throws {
        let made = here.make(
            What(
                severity: .warn, context: Context(surface: "reach:grant"), title: "the line was refused", why: "",
                code: Code(domain: "qntx", reason: "not_allowed"), path: "/path"))
        let received = here.receive("peer", try JSONEncoder().encode(made))
        XCTAssertEqual(received.code, Code(domain: "qntx", reason: "not_allowed"))
        XCTAssertEqual(received.path, "/path")
    }
}

// "would rather have that relationship be explicit"
final class AnErrorAndA2AsError: XCTestCase {
    private let here = Origin("here")

    func testAnErrorCrossesA2AWhole() throws {
        let made = Origin("kapteyn").make(
            What(
                severity: .warn, context: Context(surface: "reach:grant"), title: "the line was refused",
                why: "the vault is ROOT's in the compiled table", code: Code(domain: "qntx", reason: "not_allowed"),
                path: "/path")
        ).pass("q carried it to kapteyn")
        let said = try made.asA2A()
        let read = try XCTUnwrap(JSONSerialization.jsonObject(with: said) as? [String: Any])
        XCTAssertEqual(read["message"] as? String, "the line was refused")
        let info = try XCTUnwrap((read["details"] as? [[String: Any]])?.first)
        XCTAssertEqual(info["reason"] as? String, "not_allowed")
        XCTAssertEqual(info["domain"] as? String, "qntx")
        XCTAssertEqual(here.receiveA2A("kapteyn", said), made, "what was received is not what was made")
    }

    func testAnErrorWithNoCodeIsNotWrittenAsA2A() {
        let made = here.make(What(severity: .error, context: Context(surface: "s"), title: "the store is gone", why: ""))
        XCTAssertThrowsError(try made.asA2A()) { XCTAssertEqual(($0 as? HasNoCode)?.title, "the store is gone") }
    }

    func testAnA2AErrorIsReceived() {
        // 「[Fable 5.2] The reason and domain as a2a-go writes them (errordetails, ErrorInfo).」
        let answered =
            #"{"message":"task not found","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","domain":"a2a-protocol.org","reason":"TASK_NOT_FOUND"}]}"#
        let received = here.receiveA2A("the agent at kapteyn", Data(answered.utf8))
        XCTAssertEqual(received.code, Code(domain: a2aDomain, reason: "TASK_NOT_FOUND"))
        XCTAssertEqual(received.title, "task not found")
        XCTAssertEqual(received.why, "the agent at kapteyn said so as an A2A error")
        XCTAssertEqual(received.raw, answered)
        XCTAssertEqual(received.source, "here")
    }

    func testWhatIsNoA2AErrorIsThisLayersFinding() {
        for answered in [
            #"{"details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","domain":"a2a-protocol.org","reason":"TASK_NOT_FOUND"}]}"#,
            #"{"message":"task not found"}"#,
            #"{"message":"m","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"TASK_NOT_FOUND"}]}"#,
            #"{"message":"m","details":[{"@type":"type.googleapis.com/google.protobuf.Struct","sacredError":{"id":"x"}}]}"#,
            "<html>",
        ] {
            let received = here.receiveA2A("the agent", Data(answered.utf8))
            XCTAssertEqual(received.title, "the agent did not answer with an A2A error")
            XCTAssertEqual(received.raw, answered)
            XCTAssertFalse(received.why.isEmpty)
        }
    }

    func testACodeThatIsHalfACodeIsNotTheShape() {
        for code in [#""not_allowed""#, #"{"reason":"not_allowed"}"#, #"{"domain":"qntx","reason":""}"#] {
            let answered =
                #"{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","code":"# + code + "}"
            XCTAssertEqual(here.receive("peer", Data(answered.utf8)).title, "peer did not answer with an Error", code)
        }
    }
}
