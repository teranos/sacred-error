import { expect, test } from "bun:test"
import { createTransport } from "@sentry/browser"
import { from } from "./error"
import { failed, flush, report, shown } from "./report"

test("no dsn, nothing leaves", () => {
  expect(report({ dsn: "  ", release: "r", environment: "e" })).toBe(false)
})

test("an Error leaves whole, and so does a failure that is not yet one", async () => {
  const sent: string[] = []
  const dsn = new URL("https://sentry.invalid/1")
  dsn.username = "key"
  expect(
    report({
      dsn: dsn.href,
      release: "r",
      environment: "e",
      transport: (o) =>
        createTransport(o, async (request) => {
          sent.push(String(request.body))
          return { statusCode: 200 }
        }),
    }),
  ).toBe(true)
  const error = from("page").make({ severity: "error", context: { surface: "vault", region: "notes", anchor: { x: 10, y: 20 } }, title: "the notes were not read", why: "the node is gone" })
  shown(error)
  failed("[page] it broke", "page", { at: 1 })
  await flush(2000)
  const all = sent.join("\n")
  expect(all).toContain('"anchor":{"x":10,"y":20}')
  expect(report({ dsn: "", release: "r", environment: "e" })).toBe(false)
  failed("[page] after the dsn was taken away", "page", {})
  await flush(200)
  expect(sent.join("\n")).not.toContain("taken away")
  expect(all).toContain("the notes were not read")
  expect(all).toContain("the node is gone")
  expect(all).toContain(error.id)
  expect(all).toContain("it broke")
})

// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
for (const node of [
  { named: "the node takes it", answer: 200, sentry: false },
  { named: "the node refuses it", answer: 503, sentry: true },
  { named: "the node cannot be reached", answer: 0, sentry: true },
]) {
  test(`an error goes to the node first: ${node.named}`, async () => {
    const toNode: string[] = []
    const toSentry: string[] = []
    const sentryDSN = new URL("https://sentry.invalid/1")
    sentryDSN.username = "key"
    const nodeDSN = new URL("https://node.invalid/ix/sentry/1")
    nodeDSN.username = "page"
    report({
      node: nodeDSN.href,
      dsn: sentryDSN.href,
      release: "r",
      environment: "e",
      transport: (o) =>
        createTransport(o, async (request) => {
          if (o.url.startsWith("https://node.invalid/ix/sentry/api/1/envelope/")) {
            toNode.push(String(request.body))
            if (node.answer === 0) throw new Error("no route to the node")
            return { statusCode: node.answer }
          }
          toSentry.push(String(request.body))
          return { statusCode: 200 }
        }),
    })
    shown(from("page").make({ severity: "error", context: { surface: "vault" }, title: "the notes were not read", why: "" }))
    await flush(2000)
    expect(toNode.join("\n")).toContain("the notes were not read")
    expect(toSentry.join("\n").includes("the notes were not read")).toBe(node.sentry)
    report({ dsn: "", release: "r", environment: "e" })
  })
}

// "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
// 「[Opus 5.5] A node that restarts is waited out: the error is held, the node asked again, and Sentry gets」
// 「[Opus 5.5] it only when the node stays gone past the hold.」
for (const restart of [
  { named: "the node is back after 2 minutes", downFor: 120_000, sentry: false },
  { named: "the node is gone for 6 minutes", downFor: 360_000, sentry: true },
]) {
  test(`a restart is waited out: ${restart.named}`, async () => {
    let clock = 0
    const calls: Array<{ at: number; call: () => void }> = []
    const toNode: string[] = []
    const toSentry: string[] = []
    const sentryDSN = new URL("https://sentry.invalid/1")
    sentryDSN.username = "key"
    const nodeDSN = new URL("https://node.invalid/ix/sentry/1")
    nodeDSN.username = "page"
    report({
      node: nodeDSN.href,
      dsn: sentryDSN.href,
      release: "r",
      environment: "e",
      holding: { retry: 15_000, hold: 300_000, now: () => clock, later: (ms, call) => void calls.push({ at: clock + ms, call }) },
      transport: (o) =>
        createTransport(o, async (request) => {
          if (o.url.startsWith("https://node.invalid/ix/sentry/api/1/envelope/")) {
            toNode.push(String(request.body))
            return { statusCode: clock < restart.downFor ? 503 : 200 }
          }
          toSentry.push(String(request.body))
          return { statusCode: 200 }
        }),
    })
    shown(from("page").make({ severity: "error", context: { surface: "rooms" }, title: "the room was not read", why: "" }))
    // 「[Opus 5.5] The client sends on its own time: wait until the node was asked and the error held.」
    for (let i = 0; i < 100 && calls.length === 0; i++) await new Promise((r) => setTimeout(r, 10))
    expect(toNode.length).toBe(1)
    expect(toSentry.join("\n").includes("the room was not read")).toBe(false)
    // 「[Opus 5.5] Seven minutes pass, a retry at a time.」
    while (calls.length > 0 && clock <= 420_000) {
      const next = calls.shift()!
      clock = next.at
      next.call()
      for (let i = 0; i < 20; i++) await new Promise((r) => setTimeout(r, 1))
    }
    expect(toNode.length).toBeGreaterThan(1)
    expect(toNode.at(-1)).toContain("the room was not read")
    expect(toSentry.join("\n").includes("the room was not read")).toBe(restart.sentry)
    expect(calls.length).toBe(0)
    report({ dsn: "", release: "r", environment: "e" })
  })
}

// 「[Opus 5.5] CodeRabbit on sacred-error #28: "After `report()` disables the client with an empty DSN, or replaces it, the old node-first client keeps its storage listener and its `look` callback."」
test("a client ended by an empty dsn takes no other page's record when that page writes", async () => {
  const kept = new Map<string, string>()
  const storage = {
    getItem: (key: string) => kept.get(key) ?? null,
    setItem: (key: string, value: string) => void kept.set(key, value),
    removeItem: (key: string) => void kept.delete(key),
    key: (i: number) => [...kept.keys()][i] ?? null,
    get length() {
      return kept.size
    },
  }
  const had = Object.getOwnPropertyDescriptor(globalThis, "localStorage")
  Object.defineProperty(globalThis, "localStorage", { value: storage, configurable: true })
  try {
    const toNode: string[] = []
    const sentryDSN = new URL("https://sentry.invalid/1")
    sentryDSN.username = "key"
    const nodeDSN = new URL("https://node.invalid/ix/sentry/1")
    nodeDSN.username = "page"
    report({
      node: nodeDSN.href,
      dsn: sentryDSN.href,
      release: "r",
      environment: "e",
      transport: (o) =>
        createTransport(o, async (request) => {
          if (o.url.startsWith("https://node.invalid/")) toNode.push(String(request.body))
          return { statusCode: 200 }
        }),
    })
    report({ dsn: "", release: "r", environment: "e" })
    // 「[Opus 5.5] Another page's record, quiet for longer than a takeover waits, and the event that it was written.」
    const key = "sacred-error:held:another"
    kept.set(
      key,
      JSON.stringify({
        node: nodeDSN.href,
        at: Date.now() - 600_000,
        held: [{ envelope: [{}, [[{ type: "event" }, { message: "from another page" }]]], since: Date.now() - 600_000 }],
      }),
    )
    const heard = new Event("storage") as Event & { key: string }
    Object.defineProperty(heard, "key", { value: key })
    globalThis.dispatchEvent(heard)
    for (let i = 0; i < 20; i++) await new Promise((r) => setTimeout(r, 5))
    expect(toNode.join("\n").includes("from another page")).toBe(false)
    expect(kept.has(key)).toBe(true)
  } finally {
    if (had) Object.defineProperty(globalThis, "localStorage", had)
    else delete (globalThis as { localStorage?: unknown }).localStorage
  }
})
