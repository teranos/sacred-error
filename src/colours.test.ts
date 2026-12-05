// "why cant they be goverened by the same css essentially?"
import { describe, expect, test } from "bun:test"
import { readFileSync } from "fs"
import { join } from "path"
import { written } from "../colours"

describe("an Error's colours are said once", () => {
  // 「[Opus 5.5] Each half's colours are what colours.ts writes from colours.json, as they are now.」
  for (const [path, text] of Object.entries(written)) {
    test(`${path} is written from colours.json`, () => {
      expect(readFileSync(join(import.meta.dir, "..", path), "utf8")).toBe(text)
    })
  }
})
