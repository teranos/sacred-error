import { expect, test } from "bun:test"
import { type Keeping, keptIn, type Store } from "./kept"
import { nodeFirst } from "./node"

// "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
// 「[Opus 5.5] What nodeFirst does with what it holds, against a node and a Sentry that answer as each test says.」

type Envelope = [object, [[{ type: string }, string]]]
const anError = (title: string): Envelope => [{}, [[{ type: "event" }, title]]]
// 「[Opus 5.5] Made, not written: a key before a host reads as a mail address to the fixtures check.」
const NODE = (() => {
  const at = new URL("https://node.invalid/ix/sentry/1")
  at.username = "page"
  return at.href
})()

function aPair(
  node: (title: string) => Promise<number>,
  sentry: (title: string) => Promise<number> = async () => 200,
  answer?: number,
  store?: (now: () => number) => Store,
  start = 0,
) {
  const toNode: string[] = []
  const toSentry: string[] = []
  const calls: Array<() => void> = []
  let clock = start
  const make = (o: { url: string }) => ({
    send: async ([, [[, title]]]: Envelope) => {
      if (o.url.startsWith("https://node.invalid/")) {
        toNode.push(title)
        return { statusCode: await node(title) }
      }
      toSentry.push(title)
      return { statusCode: await sentry(title) }
    },
    flush: async (_timeout?: number) => true,
  })
  const sending = nodeFirst(make, NODE, {
    retry: 15_000,
    hold: 300_000,
    answer,
    ...(store ? { store: store(() => clock) } : {}),
    now: () => clock,
    later: (ms, call) =>
      void calls.push(() => {
        clock += ms
        call()
      }),
  })({ url: "https://sentry.invalid/api/1/envelope/" })
  const settle = async () => {
    for (let i = 0; i < 20; i++) await new Promise((r) => setTimeout(r, 1))
  }
  const step = async () => {
    calls.shift()?.()
    await settle()
  }
  return { sending, toNode, toSentry, calls, step, settle, now: () => clock, at: (ms: number) => void (clock = ms) }
}

test("a flush asks the node once more: one back before its retry takes what is held, and Sentry gets nothing", async () => {
  let up = false
  const { sending, toNode, toSentry, settle } = aPair(async () => (up ? 200 : 503))
  await sending.send(anError("A"))
  await settle()
  up = true
  expect(await sending.flush()).toBe(true)
  expect(toNode).toEqual(["A", "A"])
  expect(toSentry).toEqual([])
})

test("a flush waits for a first send still asking the node, and Sentry gets it when the node refuses", async () => {
  let answer: (status: number) => void = () => {}
  const { sending, toNode, toSentry } = aPair((title) =>
    title === "A" && toNode.length === 1 ? new Promise((r) => (answer = r)) : Promise.resolve(503),
  )
  void sending.send(anError("A"))
  const flushed = sending.flush()
  answer(503)
  expect(await flushed).toBe(true)
  expect(toNode).toEqual(["A", "A"])
  expect(toSentry).toEqual(["A"])
})

test("what the node takes after a flush took the one asked is not another taken off", async () => {
  let answer: (status: number) => void = () => {}
  let asked = 0
  const { sending, toNode, toSentry, calls, settle } = aPair(async () => {
    asked += 1
    // 「[Opus 5.5] A and B each refused as they come, then the retry's ask for A waits while a flush takes both.」
    if (asked === 3) return new Promise<number>((r) => (answer = r))
    return asked <= 2 || asked === 4 ? 503 : 200
  })
  await sending.send(anError("A"))
  await sending.send(anError("B"))
  calls.shift()?.()
  await settle()
  expect(asked).toBe(4)
  const flushed = sending.flush()
  answer(200)
  await flushed
  await settle()
  expect(toSentry).toEqual([])
  expect(toNode.filter((title) => title === "B").length).toBeGreaterThan(0)
})

test("Sentry refusing an expired one does not stop the rest from being asked again", async () => {
  const { sending, toNode, toSentry, calls, step, now } = aPair(
    async () => 503,
    async (title) => {
      if (title === "A") throw new Error("Sentry is not reached")
      return 200
    },
  )
  await sending.send(anError("A"))
  // 「[Opus 5.5] B arrives later, so it is still within its hold when A is not.」
  for (let i = 0; i < 10; i++) await step()
  await sending.send(anError("B"))
  while (calls.length > 0 && now() <= 600_000) await step()
  expect(toSentry).toEqual(["A", "B"])
  expect(toNode.at(-1)).toBe("B")
  expect(calls.length).toBe(0)
})

// 「[Opus 5.5] CodeRabbit on QNTX-Web #164: "While a send can remain pending, later Errors are not retried against the node and are not sent to Sentry."」
test("a send to Sentry that never settles does not stop the rest from being asked again", async () => {
  const { sending, toNode, toSentry, calls, step, now } = aPair(
    async () => 503,
    async (title) => (title === "A" ? new Promise<number>(() => {}) : 200),
  )
  await sending.send(anError("A"))
  for (let i = 0; i < 10; i++) await step()
  await sending.send(anError("B"))
  while (calls.length > 0 && now() <= 600_000) await step()
  expect(toSentry).toEqual(["A", "B"])
  expect(toNode.at(-1)).toBe("B")
  expect(calls.length).toBe(0)
})

// 「[Opus 5.5] CodeRabbit on QNTX-Web #164: "With 31 Errors queued together and a node that accepts requests but never answers, the last Sentry fallback arrives about 10 minutes after queueing instead of the intended 5."」
test("what is past its hold is asked together once the oldest is refused, not one answer deadline after another", async () => {
  const { sending, toSentry, calls, step } = aPair(() => new Promise<number>(() => {}), undefined, 50)
  for (let i = 0; i < 20; i++) void sending.send(anError(`E${i}`))
  await new Promise((r) => setTimeout(r, 100))
  let first = 0
  const until = Date.now() + 4000
  while (toSentry.length < 20 && Date.now() < until) {
    if (calls.length > 0) await step()
    else await new Promise((r) => setTimeout(r, 5))
    if (toSentry.length > 0 && first === 0) first = Date.now()
  }
  expect(toSentry.length).toBe(20)
  // 「[Opus 5.5] One after another, 19 more answer deadlines of 50 ms each: 950 ms.」
  expect(Date.now() - first).toBeLessThan(400)
})

test("a flush keeps to its timeout when the node does not answer, and says it did not all leave", async () => {
  let answered = 0
  const { sending, settle } = aPair(() => {
    answered += 1
    // 「[Opus 5.5] Refused once, then never answered.」
    return answered === 1 ? Promise.resolve(503) : new Promise<number>(() => {})
  })
  await sending.send(anError("A"))
  await settle()
  const started = Date.now()
  expect(await sending.flush(100)).toBe(false)
  expect(Date.now() - started).toBeLessThan(1000)
})

// 「[Opus 5.5] CodeRabbit on QNTX-Web #164: "If the node connection remains pending beyond five minutes, reachable Sentry still receives no Error."」
test("a node that never answers does not hold the hold open: Sentry gets the Error once it is 5 minutes old", async () => {
  const { sending, toNode, toSentry, calls, step } = aPair(() => new Promise<number>(() => {}), undefined, 5)
  await sending.send(anError("A"))
  while (calls.length > 0 && toSentry.length === 0) await step()
  expect(toSentry).toEqual(["A"])
  // 「[Opus 5.5] Asked again each retry until 10 sends to it are pending past their deadline: then it is not」
  // 「[Opus 5.5] answering, and nothing more is sent to it until one settles.」
  expect(toNode.length).toBe(10)
})

test("what the node takes after it was no longer waited for is neither asked again nor sent to Sentry", async () => {
  let answer: (status: number) => void = () => {}
  const { sending, toNode, toSentry, calls, step, settle } = aPair(
    () => (toNode.length === 1 ? new Promise((r) => (answer = r)) : Promise.resolve(503)),
    undefined,
    5,
  )
  await sending.send(anError("A"))
  answer(200)
  await settle()
  while (calls.length > 0) await step()
  expect(await sending.flush()).toBe(true)
  expect(toNode).toEqual(["A"])
  expect(toSentry).toEqual([])
})

// 「[Opus 5.5] CodeRabbit on #26: "If `askAgain()` is already awaiting A at `src/node.ts:135`, this line sends A again."」
test("a flush during a round of asking again waits for it: what the round gets taken is not asked again nor sent to Sentry", async () => {
  let answer: (status: number) => void = () => {}
  const { sending, toNode, toSentry, calls } = aPair(() =>
    toNode.length === 2 ? new Promise((r) => (answer = r)) : Promise.resolve(503),
  )
  await sending.send(anError("A"))
  calls.shift()?.()
  const flushed = sending.flush()
  answer(200)
  expect(await flushed).toBe(true)
  expect(toNode).toEqual(["A", "A"])
  expect(toSentry).toEqual([])
})

// 「[Opus 5.5] CodeRabbit on #26: "If that flush times out, a second flush sees an empty queue and no tracked first sends."」
test("a flush after one that ran out of time waits for what that one is still handing over", async () => {
  let answer: (status: number) => void = () => {}
  const { sending, toNode, toSentry } = aPair(() =>
    // 「[Opus 5.5] A and B refused as they come; the flush's ask for A is not answered in time.」
    toNode.length === 3 ? new Promise((r) => (answer = r)) : Promise.resolve(503),
  )
  await sending.send(anError("A"))
  await sending.send(anError("B"))
  expect(await sending.flush(1)).toBe(false)
  const again = sending.flush()
  answer(503)
  expect(await again).toBe(true)
  expect(toSentry).toEqual(["A", "B"])
})

// 「[Opus 5.5] CodeRabbit on #26: "There is still a race if a retry starts while `flush()` waits for a first send."」
test("a round of asking again begun while a flush waits for a first send is waited for too", async () => {
  const answers: Array<(status: number) => void> = []
  const { sending, toNode, toSentry, calls, settle } = aPair(() => new Promise((r) => answers.push(r)))
  void sending.send(anError("A"))
  void sending.send(anError("B"))
  await settle()
  answers[0]?.(503)
  await settle()
  const flushed = sending.flush()
  await settle()
  // 「[Opus 5.5] The round begins while B's first send still asks, so it asks A alone.」
  calls.shift()?.()
  await settle()
  answers[1]?.(503)
  await settle()
  answers[2]?.(200)
  await settle()
  answers[3]?.(503)
  expect(await flushed).toBe(true)
  // 「[Opus 5.5] The flush, once the round that got A taken is done, asks B once more.」
  expect(toNode).toEqual(["A", "B", "A", "B"])
  expect(toSentry).toEqual(["B"])
})

// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// 「[Opus 5.5] With a store: a hidden tab, a closed page and a killed app send nothing early; the age is all.」

function aStorage(): Keeping {
  const kept = new Map<string, string>()
  return {
    getItem: (key) => kept.get(key) ?? null,
    setItem: (key, value) => void kept.set(key, value),
    removeItem: (key) => void kept.delete(key),
    key: (i) => [...kept.keys()][i] ?? null,
    get length() {
      return kept.size
    },
  }
}

test("a flush with a store, as when a tab is hidden, offers the node once more and keeps what it refuses: Sentry gets nothing", async () => {
  const storage = aStorage()
  const { sending, toNode, toSentry } = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 300_000, now))
  await sending.send(anError("A"))
  expect(await sending.flush()).toBe(true)
  expect(toNode).toEqual(["A", "A"])
  expect(toSentry).toEqual([])
  expect(storage.length).toBe(1)
})

test("a page killed while holding: the next page asks the node, and a node back by then takes it, Sentry nothing", async () => {
  const storage = aStorage()
  const first = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 300_000, now))
  await first.sending.send(anError("A"))
  // 「[Opus 5.5] The first page is gone: nothing of it runs again. The next loads after the hold.」
  const next = aPair(async () => 200, undefined, undefined, (now) => keptIn(storage, NODE, 300_000, now), 300_000)
  await next.step()
  expect(next.toNode).toEqual(["A"])
  expect(next.toSentry).toEqual([])
  expect(first.toSentry).toEqual([])
  expect(storage.length).toBe(0)
})

test("a page killed while holding, and the node still gone: Sentry gets it once, 5 minutes after it happened", async () => {
  const storage = aStorage()
  const first = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 120_000, now))
  await first.sending.send(anError("A"))
  // 「[Opus 5.5] The next page loads 2 minutes later, when the first has been quiet long enough to be taken.」
  const next = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 120_000, now), 120_000)
  while (next.calls.length > 0 && next.toSentry.length === 0) await next.step()
  expect(next.toSentry).toEqual(["A"])
  expect(next.now()).toBe(300_000)
  expect(first.toSentry).toEqual([])
  expect(storage.length).toBe(0)
})

test("a flush with a store that is full sends Sentry what the node refuses: nothing would be left holding it", async () => {
  const storage = aStorage()
  const full: Keeping = {
    ...storage,
    setItem: () => {
      throw new Error("QuotaExceededError")
    },
    key: storage.key,
    get length() {
      return storage.length
    },
  }
  const { sending, toNode, toSentry } = aPair(async () => 503, undefined, undefined, (now) => keptIn(full, NODE, 300_000, now))
  await sending.send(anError("A"))
  expect(await sending.flush()).toBe(true)
  expect(toNode).toEqual(["A", "A"])
  expect(toSentry).toEqual(["A"])
})

test("a page that stays open takes what a page closed after it opened held, once that record is quiet for the hold", async () => {
  const storage = aStorage()
  const first = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 300_000, now))
  await first.sending.send(anError("A"))
  // 「[Opus 5.5] The next page opens a minute later, while the first's record is fresh; the first is then gone.」
  const next = aPair(async () => 200, undefined, undefined, (now) => keptIn(storage, NODE, 300_000, now), 60_000)
  await next.settle()
  expect(next.toNode).toEqual([])
  while (next.calls.length > 0 && next.toNode.length === 0) await next.step()
  expect(next.toNode).toEqual(["A"])
  expect(next.toSentry).toEqual([])
  expect(storage.length).toBe(0)
})

test("a page frozen while it asks, whose record another took meanwhile, does not send that one to Sentry too", async () => {
  const storage = aStorage()
  let answer: (status: number) => void = () => {}
  let asks = 0
  const first = aPair(
    () => (++asks === 2 ? new Promise((r) => (answer = r)) : Promise.resolve(503)),
    undefined,
    600_000,
    (now) => keptIn(storage, NODE, 300_000, now),
  )
  await first.sending.send(anError("A"))
  // 「[Opus 5.5] Its retry asks, and the page freezes there: the ask is not answered.」
  void first.step()
  await first.settle()
  expect(asks).toBe(2)
  // 「[Opus 5.5] Its record was last written at 15 s; the next page opens once that is 5 minutes old, and takes it.」
  const next = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 300_000, now), 400_000)
  await next.step()
  expect(next.toNode).toEqual(["A"])
  // 「[Opus 5.5] The first wakes past the hold, and its ask is refused.」
  first.at(400_000)
  answer(503)
  await first.settle()
  expect(first.toSentry).toEqual([])
})

// 「[Opus 5.5] CodeRabbit on QNTX-Web #164: "When the refused error and a later error expire in the same round, the」
// 「[Opus 5.5] later error goes to Sentry by age alone." Each is offered the node before Sentry gets it.」
test("one that waited behind a refused one is asked before Sentry gets it, and the node may take it", async () => {
  const { sending, toNode, toSentry, calls, step } = aPair(async (title) => (title === "A" ? 503 : 200))
  await sending.send(anError("A"))
  await sending.send(anError("B"))
  while (calls.length > 0 && toSentry.length === 0) await step()
  expect(toSentry).toEqual(["A"])
  // 「[Opus 5.5] B is asked as it comes, and taken, not held behind A.」
  expect(toNode.slice(0, 2)).toEqual(["A", "B"])
  expect(toSentry).not.toContain("B")
})

// 「[Opus 5.5] CodeRabbit on QNTX-Web #164: "An Error the node would accept can therefore wait until the oldest Error's hold expires."」
test("one the node refused once and takes later is taken at the next retry, not after the one before it is past its hold", async () => {
  let bAsked = 0
  const { sending, toNode, toSentry, step, now } = aPair(async (title) => {
    if (title === "A") return 503
    bAsked += 1
    return bAsked === 1 ? 503 : 200
  })
  await sending.send(anError("A"))
  await sending.send(anError("B"))
  await step()
  expect(now()).toBe(15_000)
  expect(toNode.filter((title) => title === "B")).toEqual(["B", "B"])
  expect(toSentry).toEqual([])
})

// 「[Opus 5.5] CodeRabbit on QNTX-Web #164: "A page that opens before another page of the same origin saves a refused Error never reads that record."」
test("a page open before another wrote its record hears of it, and takes it once that record is quiet", async () => {
  const storage = aStorage()
  const heard: Array<(key: string | null) => void> = []
  const listen = (call: (key: string | null) => void) => void heard.push(call)
  // 「[Opus 5.5] The open page starts first, with nothing stored; the other writes a record after, then is gone.」
  const open = aPair(async () => 200, undefined, undefined, (now) => keptIn(storage, NODE, 120_000, now, listen))
  await open.settle()
  expect(open.calls.length).toBe(0)
  const closed = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 120_000, now))
  await closed.sending.send(anError("A"))
  for (const call of heard) call(storage.key(0))
  expect(open.calls.length).toBe(1)
  // 「[Opus 5.5] Another write heard sets no second look.」
  for (const call of heard) call(storage.key(0))
  expect(open.calls.length).toBe(1)
  while (open.calls.length > 0 && open.toNode.length === 0) await open.step()
  expect(open.toNode).toEqual(["A"])
  expect(open.now()).toBe(135_000)
  expect(open.toSentry).toEqual([])
  expect(storage.length).toBe(0)
})

// 「[Opus 5.5] CodeRabbit on sacred-error #28: "With 96 persisted errors already past their hold, this starts 96 asks before any response settles. In `@sentry/browser` 10.73.0, the default fetch transport admits 40 requests. Overflow returns `{}` without sending a request."」
test("96 held past their hold, a node back and a transport that takes 40 at a time: the node gets all 96, Sentry none", async () => {
  const storage = aStorage()
  const first = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 120_000, now))
  for (let i = 0; i < 96; i++) await first.sending.send(anError(`E${i}`))
  // 「[Opus 5.5] As @sentry/browser's fetch transport: past 40 in flight it answers {}, and sends nothing.」
  let inFlight = 0
  const took: string[] = []
  const next = aPair(
    async (title) => {
      if (inFlight >= 40) return undefined as unknown as number
      inFlight++
      await new Promise((r) => setTimeout(r, 2))
      inFlight--
      took.push(title)
      return 200
    },
    undefined,
    undefined,
    (now) => keptIn(storage, NODE, 120_000, now),
    300_000,
  )
  await next.step()
  for (let i = 0; i < 50 && took.length < 96; i++) await next.settle()
  expect(new Set(took).size).toBe(96)
  expect(next.toSentry).toEqual([])
})

// 「[Opus 5.5] CodeRabbit on sacred-error #28: "At Line 156, the answer deadline releases a place without cancelling the node request. If 40 requests remain pending, later asks can still overflow the node transport and return `{}` without a request."」
test("a node that never answers has at most 10 sends pending, and Sentry gets every Error once past its hold", async () => {
  let pending = 0
  let most = 0
  const { sending, toSentry, calls, step } = aPair(
    () => {
      pending++
      most = Math.max(most, pending)
      return new Promise<number>(() => {})
    },
    undefined,
    5,
  )
  for (let i = 0; i < 30; i++) await sending.send(anError(`E${i}`))
  while (calls.length > 0 && toSentry.length < 30) await step()
  expect(most).toBeLessThanOrEqual(10)
  expect(new Set(toSentry).size).toBe(30)
})

// 「[Opus 5.5] CodeRabbit on sacred-error #28: "At Line 231, fallback sends start together. If 96 expired errors need fallback and Sentry's first 40 requests remain pending, the other 56 can overflow its transport too."」
test("96 past their hold that the node refuses all reach a Sentry transport that takes 40 at a time", async () => {
  const storage = aStorage()
  const first = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 120_000, now))
  for (let i = 0; i < 96; i++) await first.sending.send(anError(`E${i}`))
  let inFlight = 0
  const took: string[] = []
  const next = aPair(
    async () => 503,
    async (title) => {
      if (inFlight >= 40) return undefined as unknown as number
      inFlight++
      await new Promise((r) => setTimeout(r, 2))
      inFlight--
      took.push(title)
      return 200
    },
    undefined,
    (now) => keptIn(storage, NODE, 120_000, now),
    300_000,
  )
  await next.step()
  for (let i = 0; i < 50 && took.length < 96; i++) await next.settle()
  expect(new Set(took).size).toBe(96)
})

// 「[Opus 5.5] CodeRabbit on sacred-error #28: "At Line 251, fallback errors leave `held` before they get a Sentry place. `keep()` then removes them from storage."」
test("one past its hold still waiting for a place with Sentry stays kept, so a page closed then does not lose it", async () => {
  const storage = aStorage()
  const first = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 120_000, now))
  for (let i = 0; i < 30; i++) await first.sending.send(anError(`E${i}`))
  const next = aPair(
    async () => 503,
    () => new Promise<number>(() => {}),
    undefined,
    (now) => keptIn(storage, NODE, 120_000, now),
    300_000,
  )
  await next.step()
  await next.settle()
  // 「[Opus 5.5] 10 went to Sentry, which never answers; 20 wait for a place, and the page is closed now.」
  expect(next.toSentry.length).toBe(10)
  const kept = [...Array(storage.length).keys()].flatMap((i) => JSON.parse(storage.getItem(storage.key(i) ?? "") ?? "{}").held ?? [])
  expect(kept.length).toBe(20)
})

// 「[Opus 5.5] CodeRabbit on sacred-error #28: "At Line 364, `flush()` snapshots `falling` before it waits for the」
// 「[Opus 5.5] retry round." A flush called while a round asks the node waits for what that round then sends Sentry,」
// 「[Opus 5.5] and does not say all left before it has.」
test("a flush called while a round asks waits for the Sentry sends that round starts", async () => {
  const storage = aStorage()
  const first = aPair(async () => 503, undefined, undefined, (now) => keptIn(storage, NODE, 120_000, now))
  for (let i = 0; i < 30; i++) await first.sending.send(anError(`E${i}`))
  const refuse: Array<() => void> = []
  let open: () => void = () => {}
  const gate = new Promise<void>((r) => (open = r))
  const next = aPair(
    () => new Promise<number>((r) => refuse.push(() => r(503))),
    async () => {
      await gate
      return 200
    },
    undefined,
    (now) => keptIn(storage, NODE, 120_000, now),
    300_000,
  )
  next.calls.shift()?.()
  await next.settle()
  expect(refuse.length).toBeGreaterThan(0)
  let flushedAs: boolean | undefined
  const flushed = next.sending.flush().then((all) => (flushedAs = all))
  while (refuse.length > 0) {
    refuse.splice(0).forEach((r) => r())
    await next.settle()
  }
  expect(next.toSentry.length).toBe(10)
  expect(flushedAs).toBeUndefined()
  open()
  await flushed
  expect(flushedAs).toBe(true)
  expect(next.toSentry.length).toBe(30)
})
