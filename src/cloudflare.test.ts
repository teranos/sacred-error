import { expect, test } from "bun:test"
import { NOTHING_OF_A_PERSON, options } from "./cloudflare"

test("a Worker collects nothing of a person, and logs only when asked", () => {
  const made = (logs: boolean) => options(() => ({ dsn: "d", environment: "e", traces: 1, logs }))({})
  expect(made(true).dataCollection).toEqual(NOTHING_OF_A_PERSON)
  expect(made(true)).not.toHaveProperty("beforeSendLog")
  expect(made(false)).toHaveProperty("beforeSendLog")
})
