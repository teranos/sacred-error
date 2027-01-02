import { startSpan } from "@sentry/cloudflare"
import { expect, test } from "bun:test"
import { durableObject } from "./cloudflare"

// "Kinda dumb right?"
// 「[Opus 5.6] What a Durable Object sends, asked of the SDK itself: only fetch is taken over.」
test("a Durable Object's calls to its storage are not sent as spans; its request, its SQL and what else is under it are", async () => {
  const sent: { name: string; attributes: Record<string, { value: unknown } | undefined> }[] = []
  const asked: string[] = []
  const waiting: Promise<unknown>[] = []
  const storage = {
    get: async (key: string) => (asked.push(`get ${key}`), "kept"),
    put: async (key: string) => void asked.push(`put ${key}`),
    list: async () => (asked.push("list"), new Map()),
    getAlarm: async () => (asked.push("getAlarm"), null),
    sql: { databaseSize: 0, exec: (query: string) => (asked.push(query), { toArray: () => [] }) },
  }
  class Held {
    constructor(private ctx: { storage: typeof storage }) {}
    async fetch(): Promise<Response> {
      const { storage } = this.ctx
      const kept = await storage.get("a")
      await storage.put("a")
      await storage.list()
      await storage.getAlarm()
      storage.sql.exec("SELECT 1")
      await startSpan({ name: "under it" }, async () => storage.get("b"))
      return new Response(kept)
    }
  }
  const fetching = globalThis.fetch
  globalThis.fetch = (async (_at: string | URL, init?: RequestInit) => {
    const body = init?.body
    const lines = (typeof body === "string" ? body : new TextDecoder().decode(body as Uint8Array)).split("\n")
    lines.forEach((line, i) => {
      if (line.includes('"type":"span"')) sent.push(...JSON.parse(lines[i + 1]!).items)
    })
    return new Response("")
  }) as typeof fetch
  try {
    const Made = durableObject(() => ({ dsn: "https://key@sentry.invalid/1", environment: "e", traces: 1, logs: false }), Held)
    const ctx = { storage, waitUntil: (p: Promise<unknown>) => void waiting.push(p), id: { toString: () => "one" } }
    const held = new (Made as unknown as new (ctx: object, env: object) => { fetch(request: Request): Promise<Response> })(ctx, {})
    expect(await (await held.fetch(new Request("https://c.invalid/peer"))).text()).toBe("kept")
    while (waiting.length > 0) await waiting.shift()
  } finally {
    globalThis.fetch = fetching
  }
  expect(asked).toEqual(["get a", "put a", "list", "getAlarm", "SELECT 1", "get b"])
  const origins = sent.map((span) => span.attributes["sentry.origin"]?.value)
  expect(origins).not.toContain("auto.db.cloudflare.durable_object")
  // 「[Opus 5.6] What is asked of its SQL is sent: that span says what was asked.」
  expect(origins).toContain("auto.db.cloudflare.durable_object_sql")
  expect(sent).toHaveLength(3)
})
