// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// "make it so the system cannot lie"
//
// 「[Opus 5.5] An Error the node did not take belongs to the person who saw it until something takes it, so it is」
// 「[Opus 5.5] kept on their device, not only in a page that a hidden tab, a closed one or a killed app ends. The」
// 「[Opus 5.5] next page of the same origin goes on with it, from the time it happened.」

/** 「[Opus 5.5] One held: what leaves, and when it happened, in ms since the epoch.」 */
export type Stored = { envelope: unknown; since: number }

/** 「[Opus 5.5] Where what is held is kept. save says which of what it was given are still this page's own.」 */
export type Store = {
  load(): Stored[]
  save(held: Stored[]): Stored[]
}

/** 「[Opus 5.5] What of the page's storage is used: localStorage has it.」 */
export type Keeping = Pick<Storage, "getItem" | "setItem" | "removeItem" | "key" | "length">

type Record_ = { node: string; at: number; held: Stored[] }

const PREFIX = "sacred-error:held:"

/** 「[Opus 5.5] An envelope that is plain JSON is kept; one with bytes in it, an attachment, is held only in the page.」 */
function plain(envelope: unknown): boolean {
  let bytes = false
  JSON.stringify(envelope, (_, value) => {
    if (value instanceof Uint8Array || value instanceof ArrayBuffer) bytes = true
    return value
  })
  return !bytes
}

/**
 * 「[Opus 5.5] Keeps what this page holds for node under a key of its own. Two pages of one origin share」
 * 「[Opus 5.5] storage: each keeps its own record, and takes over only one not written for longer than stale」
 * 「[Opus 5.5] ms, a page that is closed, or frozen. A frozen page that wakes finds its record taken, and lets」
 * 「[Opus 5.5] go of what was in it: one page sends each Error, never two.」
 */
export function keptIn(storage: Keeping, node: string, stale: number, now: () => number = Date.now): Store {
  const mine = `${PREFIX}${now().toString(36)}-${Math.random().toString(36).slice(2)}`
  /** 「[Opus 5.5] What was last written under mine: what another page has, if it took mine.」 */
  let written = new Set<Stored>()

  const read = (key: string): Record_ | undefined => {
    try {
      const said = storage.getItem(key)
      return said === null ? undefined : (JSON.parse(said) as Record_)
    } catch {
      return undefined
    }
  }

  return {
    load() {
      const taken: Stored[] = []
      const keys: string[] = []
      try {
        for (let i = 0; i < storage.length; i++) {
          const key = storage.key(i)
          if (key?.startsWith(PREFIX) && key !== mine) keys.push(key)
        }
      } catch {
        return []
      }
      for (const key of keys) {
        const record = read(key)
        if (record === undefined || record.node !== node || now() - record.at < stale) continue
        try {
          storage.removeItem(key)
        } catch {
          continue
        }
        taken.push(...record.held)
      }
      return taken.sort((a, b) => a.since - b.since)
    },
    save(held) {
      let own = held
      if (written.size > 0 && read(mine) === undefined) {
        // 「[Opus 5.5] Another page took this one's record: what was in it is that page's to send now.」
        own = held.filter((one) => !written.has(one))
      }
      const keeping = own.filter((one) => plain(one.envelope))
      try {
        if (keeping.length === 0) storage.removeItem(mine)
        else storage.setItem(mine, JSON.stringify({ node, at: now(), held: keeping } satisfies Record_))
        written = new Set(keeping)
      } catch {
        // 「[Opus 5.5] Storage that is full or refused: what is held stays held in the page, as before.」
      }
      return own
    },
  }
}
