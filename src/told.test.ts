import { afterEach, beforeEach, expect, test } from "bun:test"
import { from } from "./error"
import { Told, type Storing } from "./told"

const here = from("c")
const broke = (title = "the peer is not held") => here.make({ severity: "error", context: { surface: "c" }, title, why: "" })

function inMemory() {
  const kept = new Map<string, unknown>()
  const storage: Storing & { alarm: number | null; kept: Map<string, unknown>; full: boolean } = {
    kept,
    alarm: null,
    full: false,
    get: async <T>(key: string) => kept.get(key) as T | undefined,
    put: async (key, value) => {
      if (storage.full) throw new Error("storage is full")
      kept.set(key, structuredClone(value))
    },
    delete: async (key) => kept.delete(key),
    list: async <T>({ prefix, limit }: { prefix: string; limit?: number }) =>
      new Map([...kept].filter(([key]) => key.startsWith(prefix)).sort(([a], [b]) => (a < b ? -1 : 1)).slice(0, limit)) as Map<string, T>,
    getAlarm: async () => storage.alarm,
    setAlarm: async (at) => void (storage.alarm = at),
  }
  return storage
}

const GOES = { node: "https://c@node.invalid/ix/sentry/1", dsn: "https://key@sentry.invalid/1", environment: "c-stack" }
const MINUTE = 60_000
let node: () => Response
let sentry: () => Response
let asked: { at: string; body: string }[]
let time: number
const now = () => time
const { fetch: fetching } = globalThis
const { error: saying } = console

beforeEach(() => {
  ;[node, sentry, asked, time] = [() => new Response(""), () => new Response(""), [], 1_798_000_000_000]
  console.error = () => {}
  globalThis.fetch = (async (at: string, init: { body: string }) => {
    const to = at.startsWith("https://node.invalid/") ? "node" : "sentry"
    asked.push({ at: to, body: init.body })
    return (to === "node" ? node : sentry)()
  }) as unknown as typeof fetch
})
afterEach(() => {
  globalThis.fetch = fetching
  console.error = saying
})

test("what the node has is let go of, whole and under its id", async () => {
  const storage = inMemory()
  const told = new Told(storage, GOES, now)
  const error = broke()
  await told.tell([error])
  const [, , event = ""] = (asked[0]?.body ?? "").split("\n")
  expect(asked.map((one) => one.at)).toEqual(["node"])
  expect(JSON.parse(event).contexts.sacred_error).toEqual(error.toJSON())
  expect(await told.standing()).toMatchObject({ waits: 0, node: { state: "up" }, sentry: null })
  expect(storage.alarm).toBeNull()
})

// "sentry 2000 errors per month is exhausted until 11 jan btw"
test("what neither takes waits until one does, and a full Sentry is asked nothing before it says", async () => {
  const storage = inMemory()
  node = () => {
    throw new Error("no route to the node")
  }
  sentry = () => new Response("quota", { status: 429, headers: { "Retry-After": "3600" } })
  const first = broke()
  await new Told(storage, GOES, now).tell([first, broke("another")])
  expect(asked.filter((one) => one.at === "sentry")).toHaveLength(0)
  expect(storage.alarm).toBe(time + MINUTE)

  time += 6 * MINUTE
  // 「[Opus 5.6] Another Durable Object of the same storage: the one before is gone.」
  const next = new Told(storage, GOES, now)
  await next.again()
  await next.again()
  expect(asked.filter((one) => one.at === "sentry")).toHaveLength(1)
  expect(await next.standing()).toMatchObject({ waits: 2, oldest: first.id, node: { state: "down" }, sentry: { state: "down", until: time + 3_600_000 } })

  node = () => new Response("")
  storage.alarm = null
  await next.again()
  expect(await next.standing()).toMatchObject({ waits: 0, node: { state: "up" } })
  expect(storage.alarm).toBeNull()
})

test("Sentry has it where the node did not take it for five minutes", async () => {
  const storage = inMemory()
  node = () => new Response("starting", { status: 503 })
  const told = new Told(storage, GOES, now)
  await told.tell([broke()])
  time += 5 * MINUTE
  await told.again()
  expect(asked.map((one) => one.at)).toEqual(["node", "node", "sentry"])
  expect((await told.standing()).waits).toBe(0)
})

test("one the node refuses is not in the way of the next", async () => {
  const storage = inMemory()
  node = () => new Response("starting", { status: 503 })
  sentry = () => new Response("quota", { status: 429 })
  const [first, second] = [broke("it does not read"), broke("another")]
  await new Told(storage, GOES, now).tell([first, second])
  node = () => new Response("", { status: asked.at(-1)?.body.includes(first.id) ? 400 : 200 })
  const told = new Told(storage, GOES, now)
  await told.again()
  expect(await told.standing()).toMatchObject({ waits: 1, oldest: first.id })
})

test("where storage takes nothing, it still leaves", async () => {
  const storage = inMemory()
  storage.full = true
  node = () => new Response("starting", { status: 503 })
  await new Told(storage, GOES, now).tell([broke()])
  expect(asked.map((one) => one.at)).toEqual(["node", "sentry"])
})
