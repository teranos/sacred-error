import Foundation
import XCTest

@testable import SacredError

final class ExamplesTests: XCTestCase {
    private let here = Origin("here")

    private func held(_ kind: String) throws -> [String: String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("examples/\(kind)")
        var read: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".json") {
            let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            read[name] = text.hasSuffix("\n") ? String(text.dropLast()) : text
        }
        XCTAssertFalse(read.isEmpty, "no example was read")
        return read
    }

    private func json(_ text: String) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
    }

    private func crossed(_ e: SacredError) throws -> NSMutableDictionary {
        let text = String(decoding: try JSONEncoder().encode(e), as: UTF8.self)
        return NSMutableDictionary(dictionary: try json(text))
    }

    /// 「[Opus 5.5] An Error as error.proto has it, whichever shape it arrived in.」
    private func view(_ e: SacredError) -> NSDictionary {
        let v = NSMutableDictionary()
        v["id"] = e.id
        v["severity"] = "SEVERITY_" + e.severity.rawValue.uppercased()
        v["title"] = e.title
        v["surface"] = e.context.surface
        if SacredError.aTime(e.at) { v["at"] = e.at }
        if let code = e.code { v["code"] = ["domain": code.domain, "reason": code.reason] }
        for (name, list) in [("chain", e.chain), ("before", e.before), ("passed", e.passed)] where !list.isEmpty {
            v[name] = list.map { link in
                ["source": link.source, "location": link.location, "message": link.message].filter { !$0.value.isEmpty }
            }
        }
        if let region = e.context.region { v["region"] = region }
        if let at = e.context.anchor { v["anchor"] = ["x": at.x, "y": at.y].filter { $0.value != 0 } }
        if let path = e.path { v["path"] = path }
        if let raw = e.raw { v["raw"] = raw }
        if let call = e.ffiCall { v["call"] = call }
        return v
    }

    func testEveryExampleIsReadAndPassedOnWhole() throws {
        let all = try held("read")
        for (name, given) in all where !name.hasSuffix(".reads.json") {
            let e = try JSONDecoder().decode(SacredError.self, from: Data(given.utf8))
            let reads = try XCTUnwrap(all[name.replacingOccurrences(of: ".json", with: ".reads.json")])
            XCTAssertEqual(view(e.defined), try json(reads), name)
            XCTAssertEqual(try crossed(e), try json(given), name)

            let was = NSMutableDictionary(dictionary: try json(given))
            let hopped = e.pass("one more hop")
            let after = try crossed(hopped)
            let list = name.hasPrefix("new-") ? "passed" : "trace"
            var lines = try XCTUnwrap(after[list] as? [Any])
            let last = lines.removeLast()
            let said = (last as? [String: Any])?["message"] as? String ?? last as? String
            XCTAssertEqual(said, "one more hop")
            if list == "passed" {
                let location = try XCTUnwrap((last as? [String: Any])?["location"] as? String)
                XCTAssertTrue(location.contains("ExamplesTests"), location)
                XCTAssertEqual(hopped.passed.last?.message, "one more hop")
            }
            XCTAssertEqual(hopped.trace.last, "one more hop")
            XCTAssertEqual(lines as NSArray, (was[list] as? [Any] ?? []) as NSArray, name)
            was.removeObject(forKey: list)
            after.removeObject(forKey: list)
            XCTAssertEqual(after, was, "\(name): a hop changed more than its line")

            let placed = e.anchored(Anchor(x: 7, y: 8))
            XCTAssertEqual(placed.context.anchor, e.context.anchor ?? Anchor(x: 7, y: 8))
            let again = try JSONDecoder().decode(SacredError.self, from: try JSONEncoder().encode(placed))
            XCTAssertEqual(again.context.anchor, placed.context.anchor, "\(name): its place did not cross")
        }
    }

    func testAnOriginMakesTheNewShapeOnlyWhenToldTo() throws {
        var what = What(severity: .warn, context: Context(surface: "s"), title: "t", why: "w")
        XCTAssertNotNil(try crossed(here.make(what))["context"])
        let on = Origin("on", defined: true)
        let made = on.make(what)
        let out = try crossed(made)
        XCTAssertNil(out["context"])
        XCTAssertEqual(out["severity"] as? String, "SEVERITY_WARN")
        XCTAssertNotNil(out["at"])
        XCTAssertEqual(made.source, "on")
        XCTAssertEqual(made.why, "w")
        XCTAssertTrue(try XCTUnwrap(made.location).contains("ExamplesTests"))
        what.requiresReload = true
        XCTAssertTrue(on.make(what).requiresReload)
        what.code = Code(domain: "d", reason: "R")
        XCTAssertEqual(on.make(what).code, what.code)
        XCTAssertTrue(on.make(what).requiresReload)
        XCTAssertFalse(made.requiresReload)
        what.context.anchor = Anchor(x: .infinity, y: 1)
        XCTAssertNil(on.make(what).context.anchor)
    }

    func testEveryRefusedExampleIsKeptWhole() throws {
        for (name, given) in try held("refused") {
            let e = here.receive("peer", Data(given.utf8))
            XCTAssertEqual(e.title, "peer did not answer with an Error", name)
            XCTAssertEqual(e.raw, given, name)
        }
    }
}
