// 「[Opus 5.5] elm make Examples.elm --output=build/examples.js, then: bun examples.mjs」
import assert from "node:assert"
import { readdirSync, readFileSync } from "node:fs"

const scope = {}
new Function(readFileSync(`${import.meta.dirname}/build/examples.js`, "utf8")).call(scope)
const { Elm } = scope
const held = (kind) =>
  readdirSync(`${import.meta.dirname}/../../examples/${kind}`)
    .filter((name) => name.endsWith(".json"))
    .map((name) => [name, readFileSync(`${import.meta.dirname}/../../examples/${kind}/${name}`, "utf8")])
const read = new Map(held("read"))
const given = [...read].filter(([name]) => !name.endsWith(".reads.json"))
const refused = held("refused")
assert(given.length && refused.length, "no example was read")

const said = await new Promise((resolve) => {
  Elm.Examples.init({ flags: [...given, ...refused] }).ports.said.subscribe(resolve)
})
for (const [name] of given) assert.deepStrictEqual(said[name], JSON.parse(read.get(name.replace(".json", ".reads.json"))), name)
for (const [name] of refused) assert.strictEqual(said[name], null, `${name} was read`)
console.log(`${given.length} read, ${refused.length} refused`)
