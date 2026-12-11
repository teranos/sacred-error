import { expect, test } from "bun:test"
import { nodeFirst } from "./node"

// "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
// 「[Opus 5.5] What nodeFirst does with what it holds, against a node and a Sentry that answer as each test says.」

type Envelope = [object, Array<[{ type: string }, string]>]
const anError = (title: string): Envelope => [{}, [[{ type: "event" }, title]]]
const NODE = "https://page@node.invalid/ix/sentry/1"

function aPair(node: (title: string) => Promise<number>, sentry: (title: string) => Promise<number> = async () => 200) {
  const toNode: string[] = []
  const toSentry: string[] = []
  const calls: Array<() => void> = []
  let clock = 0
  const make = (o: { url: string }) => ({
    send: async ([, [[, title]]]: Envelope) => {
      if (o.url.startsWith("https://node.invalid/")) {
        toNode.push(title)
        return { statusCode: await node(title) }
      }
      toSentry.push(title)
      return { statusCode: await sentry(title) }
    },
    flush: async () => true,
  })
  const sending = nodeFirst(make, NODE, {
    retry: 15_000,
    hold: 300_000,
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
  return { sending, toNode, toSentry, calls, step, settle, now: () => clock }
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
  const { sending, toNode, toSentry, calls, step, settle } = aPair(async () => {
    asked += 1
    // 「[Opus 5.5] A refused twice, B held behind it, then the next retry's ask for A waits while a flush takes both.」
    if (asked === 3) return new Promise<number>((r) => (answer = r))
    return asked <= 2 ? 503 : 200
  })
  await sending.send(anError("A"))
  await sending.send(anError("B"))
  await step()
  calls.shift()?.()
  await settle()
  expect(asked).toBe(3)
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
