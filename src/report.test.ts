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
    shown(from("page").make({ severity: "error", context: { surface: "vault" }, title: "the notes were not read" }))
    await flush(2000)
    expect(toNode.join("\n")).toContain("the notes were not read")
    expect(toSentry.join("\n").includes("the notes were not read")).toBe(node.sentry)
    report({ dsn: "", release: "r", environment: "e" })
  })
}
