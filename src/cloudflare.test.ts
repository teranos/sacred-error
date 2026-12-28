import { expect, test } from "bun:test"
import { NOTHING_OF_A_PERSON, fetched, options } from "./cloudflare"

test("a Worker collects nothing of a person, and logs only when asked", () => {
  const made = (logs: boolean) => options(() => ({ dsn: "d", environment: "e", traces: 1, logs }))({})
  expect(made(true).dataCollection).toEqual(NOTHING_OF_A_PERSON)
  expect(made(true)).not.toHaveProperty("beforeSendLog")
  expect(made(false)).toHaveProperty("beforeSendLog")
})

// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
for (const node of [
  { named: "the node takes it", answer: 200, sentry: false },
  { named: "the node refuses it", answer: 503, sentry: true },
  { named: "the node cannot be reached", answer: 0, sentry: true },
]) {
  test(`a Worker's error goes to the node first: ${node.named}`, async () => {
    const asked: string[] = []
    const fetching = globalThis.fetch
    globalThis.fetch = (async (at: string | URL) => {
      asked.push(String(at))
      if (String(at).startsWith("https://node.invalid/")) {
        if (node.answer === 0) throw new Error("no route to the node")
        return new Response("", { status: node.answer })
      }
      return new Response("", { status: 200 })
    }) as typeof fetch
    try {
      const sentryDSN = new URL("https://sentry.invalid/1")
      sentryDSN.username = "key"
      const nodeDSN = new URL("https://node.invalid/ix/sentry/1")
      nodeDSN.username = "c"
      const made = options(() => ({ node: nodeDSN.href, dsn: sentryDSN.href, environment: "e", traces: 0, logs: false }))({})
      expect(made.dsn).toBe(sentryDSN.href)
      const transport = made.transport!({ url: "https://sentry.invalid/api/1/envelope/?sentry_key=key", recordDroppedEvent: () => {} } as never)
      const envelope = [{}, [[{ type: "event" }, { message: "the peer is not held" }]]]
      await transport.send(envelope as never)
      expect(asked[0]).toStartWith("https://node.invalid/ix/sentry/api/1/envelope/?sentry_key=c")
      expect(asked.some((at) => at.startsWith("https://sentry.invalid/"))).toBe(node.sentry)
    } finally {
      globalThis.fetch = fetching
    }
  })
}

test("a Worker with only a node sends to the node, as its DSN", () => {
  const made = options(() => ({ node: "https://c@node.invalid/ix/sentry/1", dsn: undefined, environment: "e", traces: 0, logs: false }))({})
  expect(made.dsn).toBe("https://c@node.invalid/ix/sentry/1")
  expect(made).not.toHaveProperty("transport")
})

// "what wakes it ?"
// 「[Opus 5.6] A timer left running keeps a Durable Object awake, and awake is what is paid for.」
for (const sent of [
  { named: "everything left", hangs: false },
  { named: "one is not answered", hangs: true },
]) {
  test(`a flush leaves no timer running: ${sent.named}`, async () => {
    const running = new Set<unknown>()
    const { fetch: fetching, setTimeout: starting, clearTimeout: clearing } = globalThis
    globalThis.fetch = (() => (sent.hangs ? new Promise(() => {}) : Promise.resolve(new Response("")))) as unknown as typeof fetch
    globalThis.setTimeout = ((then: () => void, ms: number) => {
      const timer: unknown = starting(() => (running.delete(timer), then()), ms)
      running.add(timer)
      return timer
    }) as typeof setTimeout
    globalThis.clearTimeout = ((timer: never) => (running.delete(timer), clearing(timer))) as typeof clearTimeout
    try {
      const transport = fetched({ url: "https://sentry.invalid/api/1/envelope/", recordDroppedEvent: () => {} })
      void transport.send([{}, [[{ type: "event" }, { message: "the peer is not held" }]]] as never)
      expect(await transport.flush(50)).toBe(!sent.hangs)
      expect(running.size).toBe(0)
    } finally {
      Object.assign(globalThis, { fetch: fetching, setTimeout: starting, clearTimeout: clearing })
    }
  })
}
