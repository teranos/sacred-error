// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// "make it so the system cannot lie"
//
// 「[Opus 5.5] An Error the node did not take belongs to the person who saw it until something takes it, so it is」
// 「[Opus 5.5] kept on their device, not only in a page that a hidden tab, a closed one or a killed app ends. The」
// 「[Opus 5.5] next page of the same origin goes on with it, from the time it happened.」

/** 「[Opus 5.5] One held: what leaves, and when it happened, in ms since the epoch.」 */
export type Stored = { envelope: unknown; since: number }

/**
 * 「[Opus 5.5] What load takes over, oldest first, and when it is next worth looking: the time the first record」
 * 「[Opus 5.5] it left, one another page still writes, has not been written for stale ms.」
 */
export type Loaded = { held: Stored[]; next?: number }

/** 「[Opus 5.5] Which of what save was given are still this page's own, and which of those it could not keep.」 */
export type Saved = { own: Stored[]; unkept: Stored[] }

/** 「[Opus 5.5] Where what is held is kept.」 */
export type Store = {
  load(): Loaded
  save(held: Stored[]): Saved
  /** 「[Opus 5.5] Calls changed when another page writes or takes a record, so an open page looks again.」 */
  watch?(changed: () => void): void
}

/** 「[Opus 5.5] What of the page's storage is used: localStorage has it.」 */
export type Keeping = Pick<Storage, "getItem" | "setItem" | "removeItem" | "key" | "length">

type Record_ = { node: string; at: number; held: Stored[] }

const PREFIX = "sacred-error:held:"

const said = (what: string, why: unknown) => console.error(`sacred-error: ${what}`, why)

/**
 * 「[Opus 5.5] An envelope that is plain JSON is kept; one with bytes in it, an attachment, or one JSON cannot」
 * 「[Opus 5.5] write, is held only in the page.」
 */
function plain(envelope: unknown): boolean {
  let bytes = false
  try {
    JSON.stringify(envelope, (_, value) => {
      if (value instanceof Uint8Array || value instanceof ArrayBuffer) bytes = true
      return value
    })
  } catch (why) {
    said("an Error JSON cannot write is held in this page alone", why)
    return false
  }
  return !bytes
}

/** 「[Opus 5.5] A record as one was written: anything else under the prefix is left where it is.」 */
function aRecord(said: unknown): said is Record_ {
  if (typeof said !== "object" || said === null) return false
  const { node, at, held } = said as Partial<Record_>
  return (
    typeof node === "string" &&
    typeof at === "number" &&
    Number.isFinite(at) &&
    Array.isArray(held) &&
    held.every((one) => typeof one === "object" && one !== null && typeof one.since === "number" && Number.isFinite(one.since))
  )
}

/**
 * 「[Opus 5.5] Keeps what this page holds for node under a key of its own. Two pages of one origin share」
 * 「[Opus 5.5] storage: each keeps its own record, and takes over only one not written for longer than stale」
 * 「[Opus 5.5] ms, a page that is closed, or frozen. A frozen page that wakes finds its record taken, and lets」
 * 「[Opus 5.5] go of what was in it: one page sends each Error, never two.」
 */
export function keptIn(
  storage: Keeping,
  node: string,
  stale: number,
  now: () => number = Date.now,
  // 「[Opus 5.5] How the page hears of another's write: the window's storage event, which says the key.」
  listen?: (heard: (key: string | null) => void) => void,
): Store {
  const mine = `${PREFIX}${now().toString(36)}-${Math.random().toString(36).slice(2)}`
  /** 「[Opus 5.5] What was last written under mine: what another page has, if it took mine.」 */
  let written = new Set<Stored>()

  // 「[Opus 5.5] "absent" only when storage said there is nothing under key; a read that failed, or a record」
  // 「[Opus 5.5] that is not one, is "unread", and nothing is taken or let go on it.」
  const read = (key: string): Record_ | "absent" | "unread" => {
    try {
      const said = storage.getItem(key)
      if (said === null) return "absent"
      const record: unknown = JSON.parse(said)
      return aRecord(record) ? record : "unread"
    } catch (why) {
      said(`${key} was not read`, why)
      return "unread"
    }
  }

  return {
    watch(changed) {
      listen?.((key) => {
        if (key === null || (key.startsWith(PREFIX) && key !== mine)) changed()
      })
    },
    load() {
      const taken: Stored[] = []
      const keys: string[] = []
      try {
        for (let i = 0; i < storage.length; i++) {
          const key = storage.key(i)
          if (key?.startsWith(PREFIX) && key !== mine) keys.push(key)
        }
      } catch (why) {
        said("what earlier pages held was not read", why)
        return { held: [] }
      }
      let next: number | undefined
      for (const key of keys) {
        const record = read(key)
        if (typeof record === "string" || record.node !== node) continue
        if (now() - record.at < stale) {
          next = Math.min(next ?? Number.POSITIVE_INFINITY, record.at + stale)
          continue
        }
        try {
          storage.removeItem(key)
        } catch (why) {
          said(`${key} was not taken over`, why)
          continue
        }
        taken.push(...record.held)
      }
      return { held: taken.sort((a, b) => a.since - b.since), ...(next === undefined ? {} : { next }) }
    },
    save(held) {
      let own = held
      if (written.size > 0 && read(mine) === "absent") {
        // 「[Opus 5.5] Another page took this one's record: what was in it is that page's to send now.」
        own = held.filter((one) => !written.has(one))
      }
      const keeping = own.filter((one) => plain(one.envelope))
      try {
        if (keeping.length === 0) storage.removeItem(mine)
        else storage.setItem(mine, JSON.stringify({ node, at: now(), held: keeping } satisfies Record_))
        written = new Set(keeping)
      } catch (why) {
        said("what is held was not kept past this page", why)
        // 「[Opus 5.5] Storage that is full or refused: nothing of own is kept, and the page says so.」
        return { own, unkept: own }
      }
      return { own, unkept: own.filter((one) => !keeping.includes(one)) }
    },
  }
}
