import { startSpan } from "@sentry/cloudflare"
import { expect, test } from "bun:test"
import { NOTHING_OF_A_PERSON, fetched, options, withoutRoutine, worker } from "./cloudflare"
import type { Answered } from "./cloudflare"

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

// "Yeah, gets the same rule as the other two."
// 「[Opus 5.6] What a Worker sends of the requests it answered, asked of the SDK itself: only fetch is」
// 「[Opus 5.6] taken over, so what arrives is what Sentry would be sent. The SDK keeps one client for an」
// 「[Opus 5.6] isolate, so both cases ask one Worker.」
type Sent = { name: string; span_id: string; is_segment: boolean; attributes: Record<string, { value: unknown }> }
test("a request answered as always is not sent, with what is under it; any other is, by its route", async () => {
  const sent: Sent[] = []
  const counts: Array<[said: number, held: number]> = []
  const heard: Answered[] = []
  const waiting: Promise<unknown>[] = []
  const ctx = { waitUntil: (p: Promise<unknown>) => void waiting.push(p), passThroughOnException: () => {}, props: {} }
  const made = worker(
    () => ({
      dsn: "https://key@sentry.invalid/1",
      environment: "e",
      traces: 1,
      logs: false,
      route: (_method, path) => (path.startsWith("/row/") ? "/row/:id" : undefined),
      routine: (answered) => (heard.push(answered), answered.path === "/row/1" && answered.status === 200),
    }),
    {
      fetch: async (request: Request) => {
        await startSpan({ name: "under it" }, () => new Promise((done) => setTimeout(done, 1)))
        await new Promise((done) => setTimeout(done, 1))
        return new Response("", { status: new URL(request.url).searchParams.has("no") ? 401 : 200 })
      },
    },
  ) as { fetch(request: Request, env: object, ctx: object): Promise<Response> }
  const ask = (path: string) => made.fetch(new Request(`https://c.invalid${path}`), {}, ctx)
  const left = async () => {
    while (waiting.length > 0) await waiting.shift()
  }
  const paths = ["/row/1", "/row/1?no", "/row/2", "/else", "/row/1"]
  const wanted = () => {
    const requests = sent.filter((span) => span.is_segment)
    expect(requests.map((span) => `${span.attributes["url.path"]?.value} ${span.attributes["http.response.status_code"]?.value}: ${span.name}`).sort()).toEqual([
      "/else 200: GET",
      "/row/1 401: GET /row/:id",
      "/row/2 200: GET /row/:id",
    ])
    expect(requests.map((span) => span.attributes["http.route"]?.value).sort()).toEqual(["/row/:id", "/row/:id", undefined])
    expect(requests.map((span) => span.attributes["sentry.segment.name.source"]?.value).sort()).toEqual(["route", "route", "url"])
    const under = sent.filter((span) => !span.is_segment).map((span) => span.attributes["sentry.segment.id"]?.value)
    // 「[Opus 5.6] Every request sent has what is under it.」
    for (const request of requests) expect(under).toContain(request.span_id)
    return under
  }

  const fetching = globalThis.fetch
  globalThis.fetch = (async (_at: string | URL, init?: RequestInit) => {
    const lines = String(typeof init?.body === "string" ? init.body : new TextDecoder().decode(init?.body as Uint8Array)).split("\n")
    lines.forEach((line, i) => {
      if (!line.includes('"type":"span"')) return
      const { items } = JSON.parse(lines[i + 1]!)
      counts.push([JSON.parse(line).item_count, items.length])
      sent.push(...items)
    })
    return new Response("")
  }) as typeof fetch
  try {
    for (const path of paths) {
      await ask(path)
      await left()
    }
    expect(wanted()).toHaveLength(3)

    // 「[Opus 5.6] Asked at once, the SDK sends all it holds as the first of them is answered: what is under a」
    // 「[Opus 5.6] routine one not yet answered may have left by then. The request itself never does.」
    sent.length = 0
    await Promise.all(paths.map(ask))
    await left()
    wanted()
  } finally {
    globalThis.fetch = fetching
  }
  for (const [said, held] of counts) expect(said).toBe(held)

  const refused = heard.find((one) => one.status === 401)!
  expect(refused).toMatchObject({ method: "GET", path: "/row/1", failed: true })
  expect(refused.trace).toMatch(/^[0-9a-f]{32}$/)
  expect(refused.took).toBeGreaterThanOrEqual(1)
  expect(refused.took).toBeLessThan(1000)
})

test("a rule that throws loses nothing, and what is not a span is passed on as it came", async () => {
  const passed: unknown[] = []
  const make = () => ({ send: async (envelope: unknown) => (passed.push(envelope), {}), flush: async () => true })
  const transport = withoutRoutine(make as never, () => {
    throw new Error("the rule failed")
  })({} as never)
  const span = [{}, [[{ type: "span", item_count: 1 }, { items: [{ is_segment: true, span_id: "a", trace_id: "b", start_timestamp: 0, end_timestamp: 1, status: "ok", attributes: {} }] }]]]
  const error = [{}, [[{ type: "event" }, { message: "the peer is not held" }]]]
  await transport.send(span as never)
  await transport.send(error as never)
  expect(passed).toEqual([span, error])
})
