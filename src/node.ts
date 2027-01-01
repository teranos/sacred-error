// "so what if that dsn is our own node, and it forwards?"
// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
//
// 「[Opus 5.5] An error leaves for the node first, and for Sentry when the node does not take it. What is」
// 「[Opus 5.5] not an error, a trace, a log line, a metric, goes to Sentry as it did. Any Sentry SDK's」
// 「[Opus 5.5] transport is made into one that does this, so the page and the Worker share it.」

/** 「[Opus 5.5] What of a transport is used here: what each Sentry SDK's own has.」 */
type Sending<E> = {
  send(envelope: E): PromiseLike<{ statusCode?: number }>
  flush(timeout?: number): PromiseLike<boolean>
}

/** 「[Opus 5.5] Where a DSN takes envelopes, with its key, as every Sentry SDK reads one.」 */
export function envelopeAt(dsn: string): string {
  const at = new URL(dsn)
  const segments = at.pathname.split("/").filter(Boolean)
  const project = segments.pop() ?? ""
  const path = segments.length > 0 ? `/${segments.join("/")}` : ""
  return `${at.protocol}//${at.host}${path}/api/${project}/envelope/?sentry_key=${at.username}&sentry_version=7`
}

/** 「[Opus 5.5] Whether an envelope carries an error: an event item.」 */
function carriesAnError(envelope: unknown): boolean {
  const items = (envelope as [unknown, Array<[{ type?: string }, unknown]>])[1] ?? []
  return items.some(([header]) => header?.type === "event")
}

import type { Store } from "./kept"

// "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
/**
 * 「[Opus 5.5] How an error the node did not take is held. The node is asked again every retry ms, and」
 * 「[Opus 5.5] Sentry gets the error once the node has not taken it for hold ms. A hold of 0 sends it to」
 * 「[Opus 5.5] Sentry at once: a Worker ends with its request, and nothing it holds would be asked again.」
 */
export type Holding = {
  retry: number
  hold: number
  /** 「[Opus 5.5] How long the node has to answer an ask: one it has not answered by then did not take it. 10 s if not said.」 */
  answer?: number | undefined
  /** 「[Opus 5.5] The time now, and a call made ms from now: a test moves both.」 */
  now?: () => number
  later?: (ms: number, call: () => void) => void
  /**
   * 「[Opus 5.5] Where what is held is kept past the page or process holding it. With one, a flush only offers」
   * 「[Opus 5.5] the node what is held once more and keeps the rest: what is held goes to Sentry by its age」
   * 「[Opus 5.5] alone, from here or from the next to load it. With none, a flush sends Sentry what the node」
   * 「[Opus 5.5] refuses, as nothing would be left holding it.」
   */
  store?: Store
}

/**
 * 「[Opus 5.5] On 2026-12-11 the node restarted five times between 13:09 and 14:54, about 2 minutes the」
 * 「[Opus 5.5] longest, and each restart sent 28 to 96 errors to Sentry in 5 minutes. A restart is waited」
 * 「[Opus 5.5] out: the node is asked again every 15 seconds, for 5 minutes.」
 */
export const RESTART: Holding = { retry: 15_000, hold: 300_000 }

/**
 * 「[Opus 5.5] How many sends are with the node at once. A browser's fetch transport takes 40 and keeps」
 * 「[Opus 5.5] 15 alive past a page's end; 10 stays under both.」
 */
export const ASKING = 10

/**
 * 「[Opus 5.5] Places for sends to one transport. admit takes one at once when one is free, so a send with」
 * 「[Opus 5.5] room goes in the same turn; else it waits, or is refused when every place is held by a send past」
 * 「[Opus 5.5] its deadline. release gives the place back when its send settles.」
 */
function places(most: number) {
  let pending = 0
  let late = 0
  const waiting: Array<(go: boolean) => void> = []
  const next = () => {
    while (waiting.length > 0) {
      if (pending < most) {
        pending++
        waiting.shift()?.(true)
      } else if (late >= most) waiting.shift()?.(false)
      else return
    }
  }
  return {
    admit(): boolean | Promise<boolean> {
      if (pending < most) {
        pending++
        return true
      }
      if (late >= most) return false
      return new Promise<boolean>((go) => waiting.push(go))
    },
    overdue() {
      late++
      next()
    },
    release(wasLate: boolean) {
      pending--
      if (wasLate) late--
      next()
    },
  }
}

const said = (what: string, why: unknown) => console.error(`sacred-error: ${what}`, why)

/**
 * 「[Opus 5.5] The transport make would make, sending what carries an error to node first. When the node」
 * 「[Opus 5.5] refuses it, answers nothing, or cannot be reached, it is held and the node asked again;」
 * 「[Opus 5.5] Sentry gets it when the node has not taken it within the hold, or on a flush.」
 */
export function nodeFirst<O extends { url: string }, T extends Sending<E>, E>(
  make: (options: O) => T,
  node: string,
  holding: Holding = { retry: 0, hold: 0 },
): (options: O) => T {
  const url = envelopeAt(node)
  const now = holding.now ?? Date.now
  const later = holding.later ?? ((ms: number, call: () => void) => void setTimeout(call, ms))
  return (options) => {
    const sentry = make(options)
    const toNode = make({ ...options, url })
    const held: Array<{ envelope: E; since: number }> = []
    /** 「[Opus 5.6] Why the node was last not reached.」 */
    let unreached: string | undefined
    // "make it structurally impossible, to drop this shit."
    // 「[Opus 5.6] Neither took it: it is said whole, where this runs, which is then the one place it is.」
    const lost = (envelope: E, why: unknown) =>
      console.error("neither the node nor Sentry took this Error", { envelope, sentry: String(why), node: unreached ?? "it did not take it" })
    /** 「[Opus 5.5] First sends still asking the node: a flush waits for them, as their refusals are held.」 */
    const sending = new Set<Promise<unknown>>()
    let asking = false
    let waiting = false
    /** 「[Opus 5.5] What the node took after its answer was no longer waited for: it is not sent again, to either.」 */
    const tookLate = new WeakSet<object>()
    const store = holding.store

    /** 「[Opus 5.5] What is held that the store could not keep: nothing past this page or process has it.」 */
    let unkept = new Set<object>()

    /** 「[Opus 5.5] Writes what is held to the store, and lets go of what another took from it.」 */
    const keep = () => {
      if (!store) return
      let saved: ReturnType<typeof store.save>
      try {
        saved = store.save(held)
      } catch (why) {
        said("what is held was not kept past this page", why)
        unkept = new Set(held)
        return
      }
      unkept = new Set(saved.unkept)
      if (saved.own.length !== held.length) held.splice(0, held.length, ...(saved.own as typeof held))
    }

    // 「[Opus 5.5] CodeRabbit on sacred-error #28: every one held asked at once overflowed the transport. A」
    // 「[Opus 5.5] browser's fetch transport takes 40 at a time and answers {} for the rest, unsent: read as a」
    // 「[Opus 5.5] refusal, those went to Sentry's transport, which overflowed too. At most ASKING sends are」
    // 「[Opus 5.5] with the node at a time, each until it settles; the rest wait their turn. When every one」
    // 「[Opus 5.5] with it is past its answer deadline, the node is not answering, and those waiting are not」
    // 「[Opus 5.5] sent: it did not take them.」
    const node_ = places(ASKING)
    // 「[Opus 5.5] Sends falling back to Sentry wait their turn the same way, so a burst past the hold does」
    // 「[Opus 5.5] not overflow its transport either.」
    const sentry_ = places(ASKING)

    // 「[Opus 5.5] A node that does not answer would hold every ask, and with it the hold, open. It has」
    // 「[Opus 5.5] holding.answer ms from when its send goes; after that it did not take it, and what it still」
    // 「[Opus 5.5] takes later is kept in tookLate, so it is neither asked again nor sent to Sentry. A Sentry」
    // 「[Opus 5.5] SDK's transport takes no signal to stop a send, so the ask is not stopped: when it is taken」
    // 「[Opus 5.5] after Sentry was already sent it, both have it.」
    const taken = (envelope: E): Promise<boolean> => {
      const admitted = node_.admit()
      if (admitted === true) return asked(envelope)
      if (admitted === false) return Promise.resolve(false)
      return admitted.then((yes) => (yes ? asked(envelope) : false))
    }
    const asked = (envelope: E): Promise<boolean> =>
      new Promise((answered) => {
        let waited = true
        const timer = setTimeout(() => {
          waited = false
          node_.overdue()
          answered(false)
        }, holding.answer ?? 10_000)
        const took = async () => {
          try {
            const sent = await toNode.send(envelope)
            return sent.statusCode !== undefined && sent.statusCode >= 200 && sent.statusCode < 300
          } catch (why) {
            // 「[Opus 5.5] A node that cannot be reached is one that did not take it.」
            unreached = String(why)
            return false
          }
        }
        void took().then((yes) => {
          clearTimeout(timer)
          node_.release(!waited)
          if (waited) answered(yes)
          else if (yes) tookLate.add(envelope as object)
        })
      })

    /** 「[Opus 5.5] Takes off held the one that was asked, wherever a flush has left it, and says if it was there.」 */
    const takeOff = (one: { envelope: E; since: number }): boolean => {
      const at = held.indexOf(one)
      if (at < 0) return false
      held.splice(at, 1)
      return true
    }

    // 「[Opus 5.5] Sentry not taking one does not stop what is held from being asked again. That one is lost, as」
    // 「[Opus 5.5] any send Sentry refuses is.」
    const toSentry = async (envelope: E): Promise<void> => {
      if (tookLate.has(envelope as object)) return
      const admitted = sentry_.admit()
      if (admitted !== true) await admitted
      try {
        await sentry.send(envelope)
      } catch (why) {
        lost(envelope, why)
      } finally {
        sentry_.release(false)
      }
    }

    // 「[Opus 5.5] CodeRabbit on sacred-error #28: one past its hold left held before Sentry's transport had a」
    // 「[Opus 5.5] place for it, so it was no longer kept, and a page closed while it waited lost it. It stays」
    // 「[Opus 5.5] held, and kept, until it has a place; meanwhile no round asks it, and a flush waits for it.」
    const leaving = new Set<object>()
    const falling = new Set<Promise<void>>()
    const fallBack = (one: { envelope: E; since: number }) => {
      leaving.add(one)
      const going = (async () => {
        const admitted = sentry_.admit()
        if (admitted !== true) await admitted
        try {
          if (!takeOff(one)) return
          keep()
          if (tookLate.has(one.envelope as object)) return
          await sentry.send(one.envelope)
        } catch (why) {
          lost(one.envelope, why)
        } finally {
          sentry_.release(false)
          leaving.delete(one)
        }
      })()
      falling.add(going)
      void going.then(() => falling.delete(going))
    }

    const askLater = () => {
      if (held.length === 0 || waiting || asking) return
      waiting = true
      later(holding.retry, () => void askAgain())
    }

    /** 「[Opus 5.5] The round of asking again now going, so a flush waits for what it is asking.」 */
    let round: Promise<void> = Promise.resolve()
    /** 「[Opus 5.5] Flushes still handing over, after their timeout too: a later flush waits for them as well.」 */
    const handoffs = new Set<Promise<boolean>>()

    const askAgain = (): Promise<void> => {
      waiting = false
      if (asking) return round
      asking = true
      round = askingAgain()
      return round
    }

    const askingAgain = async () => {
      try {
        keep()
        for (const one of held.filter((one) => tookLate.has(one.envelope as object))) takeOff(one)
        // 「[Opus 5.5] CodeRabbit on QNTX-Web #164: asked oldest first and ended at one still within its hold, one」
        // 「[Opus 5.5] the node would take waited behind one it refused. Every one held is asked, ASKING at a time; one it」
        // 「[Opus 5.5] refuses goes to Sentry once past its hold. So Sentry gets only what the node itself refused.」
        const asked = held.filter((one) => !leaving.has(one))
        const answers = await Promise.all(asked.map((one) => taken(one.envelope)))
        // 「[Opus 5.5] A page frozen while it asked may find, now, that another took its record and sent it.」
        keep()
        asked.forEach((one, at) => {
          if (!held.includes(one)) return
          if (answers[at]) takeOff(one)
          // 「[Opus 5.5] CodeRabbit on QNTX-Web #164: awaited, a send that never settled held every later one.」
          // 「[Opus 5.5] Not waited for here; a flush waits for it.」
          else if (one.since <= now() - holding.hold) fallBack(one)
        })
      } finally {
        asking = false
        keep()
        askLater()
      }
    }

    // 「[Opus 5.5] What an earlier page or process held and did not hand over is held here, from when it happened.」
    // 「[Opus 5.5] A record still being written is looked at again once it has not been for the hold: its page」
    // 「[Opus 5.5] may be closed by then, with this one still open.」
    const look = () => {
      if (!store) return
      let loaded: ReturnType<typeof store.load>
      try {
        loaded = store.load()
      } catch (why) {
        said("what an earlier page held was not read", why)
        return
      }
      if (loaded.held.length > 0) {
        held.push(...(loaded.held as typeof held))
        held.sort((a, b) => a.since - b.since)
        keep()
        askLater()
      }
      if (loaded.next !== undefined) lookAt(loaded.next)
    }
    /** 「[Opus 5.5] When the next look is set for, so a page that hears every write sets one, not one a write.」 */
    let looking: number | undefined
    const lookAt = (at: number) => {
      if (looking !== undefined && looking <= at) return
      looking = at
      later(Math.max(1, at - now()), () => {
        if (looking !== at) return
        looking = undefined
        look()
      })
    }
    look()
    // 「[Opus 5.5] CodeRabbit on QNTX-Web #164: a page open before another wrote its record never looked again.」
    store?.watch?.(look)

    /** 「[Opus 5.5] A flush with a store: the node is offered what is held once more, as a round, and what it」
     * 「[Opus 5.5] does not take stays held and kept.」 */
    const offering = async () => {
      try {
        for (const one of held.filter((one) => !leaving.has(one))) {
          if (tookLate.has(one.envelope as object) || (await taken(one.envelope))) takeOff(one)
        }
      } finally {
        asking = false
        keep()
        askLater()
      }
    }

    return {
      ...sentry,
      send: (envelope: E) => {
        if (!carriesAnError(envelope)) return sentry.send(envelope)
        const first = (async () => {
          // 「[Opus 5.5] CodeRabbit on QNTX-Web #164: asked only while nothing was held, one the node would take」
          // 「[Opus 5.5] waited behind one it refused. Each is asked as it comes.」
          if (await taken(envelope)) return { statusCode: 200 }
          if (holding.hold <= 0) return sentry.send(envelope)
          held.push({ envelope, since: now() })
          keep()
          askLater()
          return {}
        })()
        sending.add(first)
        first.then(
          () => sending.delete(first),
          () => sending.delete(first),
        )
        return first
      },
      // 「[Opus 5.5] A flush comes before the page or process may end, and when a tab is hidden: the node is」
      // 「[Opus 5.5] asked once more for what is held, first sends still asking included. With a store, what it」
      // 「[Opus 5.5] does not take is kept; without one, Sentry gets it now.」
      // 「[Opus 5.5] All within timeout: a node that does not answer does not hold the flush past it. What is」
      // 「[Opus 5.5] still being handed over then goes on, unwaited, and the flush says it did not all leave.」
      flush: async (timeout?: number) => {
        const started = Date.now()
        // 「[Opus 5.5] A round of asking again is waited for first: what it is asking the node is not asked」
        // 「[Opus 5.5] twice, and what it gets taken is not sent to Sentry.」
        const before = [...sending, round, ...handoffs, ...falling]
        const handing = (async () => {
          await Promise.allSettled(before)
          // 「[Opus 5.5] A round begun while this waited is waited for too. Nothing runs between this and the」
          // 「[Opus 5.5] splice below, so no round is asking what the flush takes.」
          // 「[Opus 5.5] CodeRabbit on sacred-error #28: what such a round sends Sentry is waited for as well, and」
          // 「[Opus 5.5] a round it lets begin, until neither goes.」
          while (asking || falling.size > 0) {
            await round.catch((why: unknown) => said("what is held was not asked again", why))
            await Promise.allSettled([...falling])
          }
          if (store) {
            asking = true
            round = offering()
            await round
            // 「[Opus 5.5] What the store could not keep would end with the page: it leaves now, as without one.」
            for (const one of held.filter((one) => unkept.has(one))) if (takeOff(one)) await toSentry(one.envelope)
            keep()
            return true
          }
          for (const one of held.splice(0)) {
            if (tookLate.has(one.envelope as object)) continue
            if (!(await taken(one.envelope))) await toSentry(one.envelope)
          }
          return true
        })()
        handoffs.add(handing)
        const handedOver = () => void handoffs.delete(handing)
        handing.then(handedOver, handedOver)
        let timer: ReturnType<typeof setTimeout> | undefined
        const handed =
          timeout === undefined
            ? await handing
            : await Promise.race([handing, new Promise<boolean>((r) => (timer = setTimeout(() => r(false), timeout)))])
        clearTimeout(timer)
        // 「[Opus 5.5] At least 1: Sentry reads a flush timeout of 0 as none.」
        const left = timeout === undefined ? undefined : Math.max(1, timeout - (Date.now() - started))
        return handed && (await Promise.all([toNode.flush(left), sentry.flush(left)])).every(Boolean)
      },
    }
  }
}
