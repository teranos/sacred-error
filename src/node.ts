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

// "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
/**
 * 「[Opus 5.5] How an error the node did not take is held. The node is asked again every retry ms, and」
 * 「[Opus 5.5] Sentry gets the error once the node has not taken it for hold ms. A hold of 0 sends it to」
 * 「[Opus 5.5] Sentry at once: a Worker ends with its request, and nothing it holds would be asked again.」
 */
export type Holding = {
  retry: number
  hold: number
  /** 「[Opus 5.5] The time now, and a call made ms from now: a test moves both.」 */
  now?: () => number
  later?: (ms: number, call: () => void) => void
}

/**
 * 「[Opus 5.5] On 2026-12-11 the node restarted five times between 13:09 and 14:54, about 2 minutes the」
 * 「[Opus 5.5] longest, and each restart sent 28 to 96 errors to Sentry in 5 minutes. A restart is waited」
 * 「[Opus 5.5] out: the node is asked again every 15 seconds, for 5 minutes.」
 */
export const RESTART: Holding = { retry: 15_000, hold: 300_000 }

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
    let asking = false
    let waiting = false

    const taken = async (envelope: E): Promise<boolean> => {
      try {
        const answered = await toNode.send(envelope)
        return answered.statusCode !== undefined && answered.statusCode >= 200 && answered.statusCode < 300
      } catch {
        // 「[Opus 5.5] A node that cannot be reached is one that did not take it.」
        return false
      }
    }

    const askAgain = async () => {
      waiting = false
      if (asking) return
      asking = true
      try {
        // 「[Opus 5.5] Oldest first; the first the node does not take ends this round.」
        while (held.length > 0 && (await taken(held[0]!.envelope))) held.shift()
        const late = now() - holding.hold
        while (held.length > 0 && held[0]!.since <= late) await sentry.send(held.shift()!.envelope)
      } finally {
        asking = false
      }
      if (held.length > 0 && !waiting) {
        waiting = true
        later(holding.retry, () => void askAgain())
      }
    }

    return {
      ...sentry,
      send: async (envelope: E) => {
        if (!carriesAnError(envelope)) return sentry.send(envelope)
        if (held.length === 0 && (await taken(envelope))) return { statusCode: 200 }
        if (holding.hold <= 0) return sentry.send(envelope)
        held.push({ envelope, since: now() })
        if (!waiting && !asking) {
          waiting = true
          later(holding.retry, () => void askAgain())
        }
        return {}
      },
      // 「[Opus 5.5] A flush comes before the page or process may end: what is held goes to Sentry now.」
      flush: async (timeout?: number) => {
        while (held.length > 0) await sentry.send(held.shift()!.envelope)
        return (await Promise.all([toNode.flush(timeout), sentry.flush(timeout)])).every(Boolean)
      },
    }
  }
}
