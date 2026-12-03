import { describe, expect, test } from "bun:test"
import { readdirSync, readFileSync } from "node:fs"
import { anchored, asA2A, decode, defined, from, pass, SacredError } from "./error"

const here = from("here")

const held = (kind: string): [string, string][] => {
  const names = readdirSync(`${import.meta.dir}/../examples/${kind}`).filter((name) => name.endsWith(".json"))
  expect(names.length).toBeGreaterThan(0)
  return names.map((name) => {
    const text = readFileSync(`${import.meta.dir}/../examples/${kind}/${name}`, "utf8")
    return [name, text.endsWith("\n") ? text.slice(0, -1) : text]
  })
}
const read = new Map(held("read"))

/** 「[Opus 5.5] An Error as error.proto has it, whichever shape it arrived in.」 */
function view(e: SacredError): Record<string, unknown> {
  const v: Record<string, unknown> = { id: e.id, severity: `SEVERITY_${e.severity.toUpperCase()}`, title: e.title, surface: e.context.surface }
  if (e.at.length > 1) v.at = e.at
  if (e.code) v.code = e.code
  for (const list of ["chain", "before", "passed"] as const) if (e[list].length) v[list] = e[list]
  if (e.context.region) v.region = e.context.region
  if (e.context.anchor) {
    const { x, y } = e.context.anchor
    v.anchor = { ...(x ? { x } : {}), ...(y ? { y } : {}) }
  }
  if (e.path !== undefined) v.path = e.path
  if (e.raw) v.raw = e.raw
  if (e.ffi_call) v.call = e.ffi_call
  return v
}

describe("every example is read and passed on whole", () => {
  for (const [name, given] of read) {
    if (name.endsWith(".reads.json")) continue
    test(name, () => {
      const e = decode(JSON.parse(given))
      expect(view(defined(e))).toEqual(JSON.parse(read.get(name.replace(".json", ".reads.json"))!))
      expect(JSON.parse(JSON.stringify(e))).toEqual(JSON.parse(given))

      const was = JSON.parse(given)
      const after = JSON.parse(JSON.stringify(pass(e, "one more hop")))
      const list = name.startsWith("new-") ? "passed" : "trace"
      const before = was[list] ?? []
      expect(after[list].length).toBe(before.length + 1)
      expect(after[list].slice(0, -1)).toEqual(before)
      const last = after[list].at(-1)
      expect(list === "passed" ? last.message : last).toBe("one more hop")
      if (list === "passed") expect(last.location).toContain("examples.test.ts")
      delete was[list]
      delete after[list]
      expect(after).toEqual(was)
      expect(JSON.parse(JSON.stringify(e))).toEqual(JSON.parse(given))
      expect(anchored(e, { x: 7, y: 8 }).context.anchor).toEqual(e.context.anchor ?? { x: 7, y: 8 })
    })
  }
})

describe("every refused example is kept whole", () => {
  for (const [name, given] of held("refused")) {
    test(name, () => {
      const e = here.receive("peer", given)
      expect(e.title).toBe("peer did not answer with an Error")
      expect(e.raw).toBe(given)
    })
  }
})

test("an Error of the proto crosses A2A whole", () => {
  const given = JSON.parse(read.get("new-full.json")!)
  expect(JSON.parse(JSON.stringify(here.receiveA2A("peer", JSON.stringify(asA2A(decode(given))))))).toEqual(given)
})

test("an origin makes the new shape only when told to", () => {
  const what = { severity: "warn", context: { surface: "s" }, title: "t", why: "w" } as const
  expect(JSON.parse(JSON.stringify(here.make(what))).context).toEqual({ surface: "s" })
  const on = from("on", { defined: true })
  const made = on.make(what)
  const crossed = JSON.parse(JSON.stringify(made))
  expect(crossed.context).toBeUndefined()
  expect(crossed.severity).toBe("SEVERITY_WARN")
  expect(crossed.chain[0].source).toBe("on")
  expect(made.why).toBe("w")
  expect(made.location).toContain("examples.test.ts")
  expect(on.make({ ...what, requires_reload: true }).requires_reload).toBe(true)
  const coded = on.make({ ...what, code: { domain: "d", reason: "R" }, requires_reload: true })
  expect(coded.code).toEqual({ domain: "d", reason: "R" })
  expect(coded.requires_reload).toBe(true)
  expect(made.requires_reload).toBe(false)
  const nowhere = on.make({ ...what, context: { surface: "s", anchor: { x: Infinity, y: 1 } } })
  expect(nowhere.title).toBe("t")
  expect(nowhere.context.anchor).toBeUndefined()
  expect(on.receive("peer", "<html>").title).toBe("peer did not answer with an Error")
})
