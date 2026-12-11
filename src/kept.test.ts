import { expect, test } from "bun:test"
import { type Keeping, keptIn, type Stored } from "./kept"

// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// 「[Opus 5.5] What pages of one origin keep, against a storage they share, as localStorage is.」

function aStorage(): Keeping & { keys(): string[] } {
  const kept = new Map<string, string>()
  return {
    getItem: (key) => kept.get(key) ?? null,
    setItem: (key, value) => void kept.set(key, value),
    removeItem: (key) => void kept.delete(key),
    key: (i) => [...kept.keys()][i] ?? null,
    get length() {
      return kept.size
    },
    keys: () => [...kept.keys()],
  }
}

const NODE = "node"
const anError = (title: string): unknown => [{}, [[{ type: "event" }, { message: title }]]]
const titles = (held: Stored[]) =>
  held.map((one) => ((one.envelope as [object, [[object, { message: string }]]])[1][0][1]).message)

test("what a page held is taken by the next page once the first has been quiet for the hold, from when it happened", () => {
  const storage = aStorage()
  let clock = 1_000
  const first = keptIn(storage, NODE, 300_000, () => clock)
  first.save([{ envelope: anError("A"), since: 900 }])
  clock += 300_000
  const next = keptIn(storage, NODE, 300_000, () => clock)
  const loaded = next.load()
  expect(titles(loaded)).toEqual(["A"])
  expect(loaded[0]?.since).toBe(900)
  expect(storage.keys()).toEqual([])
})

test("a page does not take what another page still writes", () => {
  const storage = aStorage()
  let clock = 1_000
  const first = keptIn(storage, NODE, 300_000, () => clock)
  first.save([{ envelope: anError("A"), since: 900 }])
  clock += 299_999
  expect(keptIn(storage, NODE, 300_000, () => clock).load()).toEqual([])
})

test("a page whose record was taken lets go of what was in it, and keeps what it held after", () => {
  const storage = aStorage()
  let clock = 1_000
  const first = keptIn(storage, NODE, 300_000, () => clock)
  const a = { envelope: anError("A"), since: 900 }
  first.save([a])
  clock += 300_000
  expect(titles(keptIn(storage, NODE, 300_000, () => clock).load())).toEqual(["A"])
  const b = { envelope: anError("B"), since: clock }
  expect(titles(first.save([a, b]))).toEqual(["B"])
  clock += 300_000
  expect(titles(keptIn(storage, NODE, 300_000, () => clock).load())).toEqual(["B"])
})

test("what is kept for another node is left to it", () => {
  const storage = aStorage()
  let clock = 1_000
  keptIn(storage, "another", 300_000, () => clock).save([{ envelope: anError("A"), since: 900 }])
  clock += 300_000
  expect(keptIn(storage, NODE, 300_000, () => clock).load()).toEqual([])
  expect(storage.keys().length).toBe(1)
})

test("an envelope with bytes in it is held only in the page, and nothing held leaves no record", () => {
  const storage = aStorage()
  const page = keptIn(storage, NODE, 300_000, () => 1_000)
  const bytes = { envelope: [{}, [[{ type: "attachment" }, new Uint8Array([1])]]], since: 900 }
  expect(page.save([bytes])).toEqual([bytes])
  expect(storage.keys()).toEqual([])
})
