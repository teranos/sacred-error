import { describe, expect, test } from "bun:test"
import { A2A_DOMAIN, A2A_ERROR_INFO, A2UI_DOMAIN, a2uiSeverity, anchored, asA2A, asA2UI, decode, from, fromA2UISeverity, key, NotAnError, pass, SacredError, type Wire } from "./error"

/* The same JSON `lib.rs`'s round-trip test asserts against, byte for byte.
   If Rust changes what it writes, this is what fails. */
const fromRust = {
  id: "err-test-1",
  severity: "error",
  context: {
    surface: "rust-ffi",
    region: "deckbuilder",
    anchor: { x: 100.0, y: 50.0 },
  },
  title: "deck preset rejected",
  why: "preset[2].cards is empty",
  trace: ["build_preset_decks"],
  raw: '{"id":"x","cards":[]}',
  at: "1234us",
}

const here = from("here")

describe("what Rust writes, this reads", () => {
  test("every field arrives", () => {
    const e = decode(fromRust)
    expect(e.id).toBe("err-test-1")
    expect(e.severity).toBe("error")
    expect(e.context.surface).toBe("rust-ffi")
    expect(e.context.region).toBe("deckbuilder")
    expect(e.context.anchor).toEqual({ x: 100, y: 50 })
    expect(e.title).toBe("deck preset rejected")
    expect(e.why).toBe("preset[2].cards is empty")
    expect(e.trace).toEqual(["build_preset_decks"])
    expect(e.at).toBe("1234us")
  })

  test("what is received is what is passed on", () => {
    const received = here.receive("build_preset_decks", JSON.stringify(fromRust))
    expect(JSON.parse(JSON.stringify(received))).toEqual(fromRust)
  })

  test("the omitted fields stay omitted rather than becoming empty", () => {
    const e = decode({
      id: "x",
      severity: "info",
      context: { surface: "test" },
      title: "t",
      why: "w",
      at: "0us",
    })
    expect(e.context.region).toBeUndefined()
    expect(e.context.anchor).toBeUndefined()
    expect(e.trace).toBeUndefined()
    expect(e.raw).toBeUndefined()
    expect(e.requires_reload).toBe(false)
    expect(JSON.parse(JSON.stringify(e))).toEqual({ id: "x", severity: "info", context: { surface: "test" }, title: "t", why: "w", at: "0us" })
  })

  test("identity is the id, so one failure is one element", () => {
    expect(key(decode(fromRust))).toBe("err-test-1")
  })
})

describe("what it refuses", () => {
  /* The axiom: an unknown severity fails rather than quietly becoming Info.
     Rust refuses it, Elm refuses it, and so does this. */
  test("an unknown severity throws", () => {
    expect(() => decode({ ...fromRust, severity: "critical" })).toThrow(NotAnError)
  })

  test("a missing context throws", () => {
    const { context, ...without } = fromRust
    expect(() => decode(without)).toThrow(NotAnError)
  })

  test("an anchor with a string coordinate throws", () => {
    const bad = { ...fromRust, context: { surface: "s", anchor: { x: "100", y: 50 } } }
    expect(() => decode(bad)).toThrow(NotAnError)
  })

  test("null is not an error", () => {
    expect(() => decode(null)).toThrow(NotAnError)
  })

  // "make it so the system cannot lie"
  test("an Error is not constructed by hand", () => {
    const construct = SacredError as unknown as new (made: symbol, w: unknown) => SacredError
    expect(() => new construct(Symbol("made by sacred-error"), fromRust)).toThrow(NotAnError)
  })
})

// "make it so the system cannot lie"
describe("an answer that is no Error is this layer's finding", () => {
  const answers: Record<string, unknown> = {
    "a severity outside the set": '{"id":"x","severity":"mild","context":{"surface":"s"},"title":"t","why":"","at":"1"}',
    "another shape": '{"id":"ERR-1","error":"a runtime line opens only a plugin\'s route","timestamp":1}',
    "an id and nothing else": '{"id":"x"}',
    "an empty id": '{"id":"","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}',
    "a page": "<html><title>502: Bad gateway</title></html>",
    nothing: "",
  }
  for (const [name, answered] of Object.entries(answers)) {
    test(name, () => {
      const received = here.receive("laye /api/collected/release", answered)
      expect(received.title).toBe("laye /api/collected/release did not answer with an Error")
      expect(received.raw).toBe(answered as string)
      expect(received.source).toBe("here")
      expect(received.severity).toBe("error")
      expect(received.why).not.toBe("")
    })
  }

  test("an object that is not the shape is kept whole", () => {
    const received = here.receive("mycelia", { error: "no such session" })
    expect(received.raw).toBe('{"error":"no such session"}')
  })
})

describe("what a layer makes", () => {
  test("says who, when and where", () => {
    const first = here.make({ severity: "warn", context: { surface: "approve" }, title: "the press was not sent", why: "mycelia's socket is gone" })
    const second = here.make({ severity: "warn", context: { surface: "approve" }, title: "the press was not sent", why: "" })
    expect(first.source).toBe("here")
    expect(first.id).not.toBe(second.id)
    expect(first.at).not.toBe("")
    expect(first.location).toContain("error.test.ts")
    expect(first.trace).toBeUndefined()
  })

  test("a What that says nothing is itself the error", () => {
    const made = here.make({ severity: "warn", context: { surface: "" }, title: "", why: "the store is gone" })
    expect(made.severity).toBe("panic")
    expect(made.title).toBe("an Error was made that is not one")
    expect(made.raw).toContain("the store is gone")
  })
})

// "each step in the thread should only say their thing, nothing more"
test("a hop adds only its own line", () => {
  const received = decode({ id: "err-1", severity: "warn", context: { surface: "reach" }, title: "the line was refused", why: "it is ROOT's", trace: ["kapteyn refused it"], at: "2026-11-28T12:00:00Z" })
  const passed = pass(received, "q carried it to kapteyn")
  expect(passed.toJSON()).toEqual({ ...received.toJSON(), trace: ["kapteyn refused it", "q carried it to kapteyn"] })
  expect(received.trace).toEqual(["kapteyn refused it"])
})

test("the cursor is added where there was none, and never moved", () => {
  const placed = anchored(here.make({ severity: "error", context: { surface: "painter" }, title: "the partition was not written", why: "" }), { x: 40, y: 60 })
  expect(placed.context.anchor).toEqual({ x: 40, y: 60 })
  expect(anchored(placed, { x: 1, y: 1 }).context.anchor).toEqual({ x: 40, y: 60 })
})

// "make it so the system cannot lie"
describe("nothing outside changes an Error after it is made", () => {
  test("the array it was decoded from", () => {
    const trace = ["kapteyn refused it"]
    const e = decode({ ...fromRust, trace })
    trace.push("added afterwards")
    expect(e.trace).toEqual(["kapteyn refused it"])
  })

  test("the array it was written out as", () => {
    const e = decode(fromRust)
    ;(e.toJSON() as Wire).trace?.push("added afterwards")
    expect(e.trace).toEqual(["build_preset_decks"])
  })

  test("the cursor its maker still holds", () => {
    const anchor = { x: 40, y: 60 }
    const e = here.make({ severity: "error", context: { surface: "painter", anchor }, title: "the partition was not written", why: "" })
    anchor.x = 999
    expect(e.context.anchor).toEqual({ x: 40, y: 60 })
  })
})

test("an answer JSON cannot write is still received, as this layer's finding", () => {
  const cycle: Record<string, unknown> = {}
  cycle["self"] = cycle
  expect(here.receive("mycelia", cycle).title).toBe("mycelia did not answer with an Error")
  expect(here.receive("mycelia", { n: 1n }).title).toBe("mycelia did not answer with an Error")
})

// "sacred needs to cohere with A2UI idea of presenting an error to the user"
describe("an Error and A2UI's error", () => {
  test("an Error is written as A2UI's error", () => {
    const made = here.make({ severity: "error", context: { surface: "user_profile_card" }, title: "Expected stringOrPath, got integer", why: "", code: { domain: A2UI_DOMAIN, reason: "VALIDATION_FAILED" }, path: "/components/0/text" })
    // The spec's own example, "Standard validation error format".
    expect({ error: asA2UI(made) }).toEqual({ error: { code: "VALIDATION_FAILED", surfaceId: "user_profile_card", path: "/components/0/text", message: "Expected stringOrPath, got integer" } })
  })

  test("an Error with no code is not written as A2UI", () => {
    expect(() => asA2UI(here.make({ severity: "error", context: { surface: "s" }, title: "the store is gone", why: "" }))).toThrow("the store is gone")
  })

  test("an A2UI error is received", () => {
    // The spec's own example, "error (Function Invocation Error)".
    const answered = '{"version":"1.0","error":{"code":"INVALID_FUNCTION_CALL","message":"Malformed callRendererFunction payload.","functionCallId":"delete_file_call_9"}}'
    const received = here.receiveA2UI("the renderer", answered)
    expect(received.code).toEqual({ domain: "a2ui.org", reason: "INVALID_FUNCTION_CALL" })
    expect(received.title).toBe("Malformed callRendererFunction payload.")
    expect(received.ffi_call).toBe("delete_file_call_9")
    expect(received.why).toBe("the renderer said so as an A2UI error")
    expect(received.raw).toBe(answered)
    expect(received.source).toBe("here")
    expect(asA2UI(received)).toEqual({ code: "INVALID_FUNCTION_CALL", message: "Malformed callRendererFunction payload.", functionCallId: "delete_file_call_9" })
  })

  const notOne: Record<string, string> = {
    "no error": '{"version":"1.0","action":{}}',
    "no code": '{"error":{"message":"m"}}',
    "no message": '{"error":{"code":"VALIDATION_FAILED"}}',
    "both ids": '{"error":{"code":"c","message":"m","surfaceId":"s","functionCallId":"f"}}',
    "not JSON": "<html>",
    "a sacred one": '{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}',
  }
  for (const [name, answered] of Object.entries(notOne)) {
    test(`what is no A2UI error is this layer's finding: ${name}`, () => {
      const received = here.receiveA2UI("the renderer", answered)
      expect(received.title).toBe("the renderer did not answer with an A2UI error")
      expect(received.raw).toBe(answered)
      expect(received.why).not.toBe("")
    })
  }

  test("severity in A2UI's spelling", () => {
    expect(a2uiSeverity("warn")).toBe("warning")
    expect(a2uiSeverity("panic")).toBe("error")
    for (const label of ["error", "warning", "info"] as const) expect(a2uiSeverity(fromA2UISeverity(label)!)).toBe(label)
    expect(fromA2UISeverity("warn")).toBeUndefined()
  })

  test("code and path cross with the rest", () => {
    const made = here.make({ severity: "warn", context: { surface: "reach:grant" }, title: "the line was refused", why: "", code: { domain: "qntx", reason: "not_allowed" }, path: "/path" })
    const received = here.receive("peer", JSON.stringify(made))
    expect(received.code).toEqual({ domain: "qntx", reason: "not_allowed" })
    expect(received.path).toBe("/path")
  })
})

// "would rather have that relationship be explicit"
describe("an Error and A2A's error", () => {
  test("an Error crosses A2A whole", () => {
    const made = pass(
      from("kapteyn").make({ severity: "warn", context: { surface: "reach:grant" }, title: "the line was refused", why: "the vault is ROOT's in the compiled table", code: { domain: "qntx", reason: "not_allowed" }, path: "/path" }),
      "q carried it to kapteyn",
    )
    const said = asA2A(made)
    expect(said.message).toBe("the line was refused")
    expect(said.details[0]).toEqual({ "@type": A2A_ERROR_INFO, reason: "not_allowed", domain: "qntx" })
    expect(here.receiveA2A("kapteyn", JSON.stringify(said)).toJSON()).toEqual(made.toJSON())
  })

  test("an Error with no code is not written as A2A", () => {
    expect(() => asA2A(here.make({ severity: "error", context: { surface: "s" }, title: "the store is gone", why: "" }))).toThrow("the store is gone")
  })

  test("an A2A error is received", () => {
    // The reason and domain as a2a-go writes them (errordetails, ErrorInfo).
    const answered = '{"message":"task not found","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","domain":"a2a-protocol.org","reason":"TASK_NOT_FOUND"}]}'
    const received = here.receiveA2A("the agent at kapteyn", answered)
    expect(received.code).toEqual({ domain: A2A_DOMAIN, reason: "TASK_NOT_FOUND" })
    expect(received.title).toBe("task not found")
    expect(received.why).toBe("the agent at kapteyn said so as an A2A error")
    expect(received.raw).toBe(answered)
    expect(received.source).toBe("here")
  })

  const notOne: Record<string, string> = {
    "no message": '{"details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","domain":"a2a-protocol.org","reason":"TASK_NOT_FOUND"}]}',
    "no reason named": '{"message":"task not found"}',
    "a reason, no domain": '{"message":"m","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"TASK_NOT_FOUND"}]}',
    "an Error that is not one": '{"message":"m","details":[{"@type":"type.googleapis.com/google.protobuf.Struct","sacredError":{"id":"x"}}]}',
    "not JSON": "<html>",
  }
  for (const [name, answered] of Object.entries(notOne)) {
    test(`what is no A2A error is this layer's finding: ${name}`, () => {
      const received = here.receiveA2A("the agent", answered)
      expect(received.title).toBe("the agent did not answer with an A2A error")
      expect(received.raw).toBe(answered)
      expect(received.why).not.toBe("")
    })
  }

  test("a code that is half a code is not the shape", () => {
    for (const code of ['"not_allowed"', '{"reason":"not_allowed"}', '{"domain":"qntx","reason":""}']) {
      const answered = `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","code":${code}}`
      expect(here.receive("peer", answered).title).toBe("peer did not answer with an Error")
    }
  })

  test("the code its maker still holds is not the Error's", () => {
    const code = { domain: "qntx", reason: "not_allowed" }
    const made = here.make({ severity: "warn", context: { surface: "s" }, title: "t", why: "", code })
    code.reason = "changed afterwards"
    expect(made.code).toEqual({ domain: "qntx", reason: "not_allowed" })
  })
})

// "so it could be an id we later look up in QNTX Errors and sentry."
test("two programs of one name do not make one id for two Errors", () => {
  const made = (title: string) => from("laye").make({ severity: "error", context: { surface: "laye" }, title, why: "" }).id
  const [one, two] = [made("etcd did not answer"), made("NATS did not answer")]
  const print = (id: string) => id.split("-").at(-1)
  expect(print(one)).toHaveLength(8)
  expect(print(one)).not.toBe(print(two))
})
