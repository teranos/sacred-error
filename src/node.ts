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

/**
 * 「[Opus 5.5] The transport make would make, sending what carries an error to node first. Sentry gets」
 * 「[Opus 5.5] it when the node refuses it, answers nothing, or cannot be reached.」
 */
export function nodeFirst<O extends { url: string }, T extends Sending<E>, E>(make: (options: O) => T, node: string): (options: O) => T {
  const url = envelopeAt(node)
  return (options) => {
    const sentry = make(options)
    const toNode = make({ ...options, url })
    return {
      ...sentry,
      send: async (envelope: E) => {
        if (!carriesAnError(envelope)) return sentry.send(envelope)
        try {
          const answered = await toNode.send(envelope)
          if (answered.statusCode !== undefined && answered.statusCode >= 200 && answered.statusCode < 300) return answered
        } catch {
          // 「[Opus 5.5] A node that cannot be reached is one that did not take it: Sentry is next.」
        }
        return sentry.send(envelope)
      },
      flush: async (timeout?: number) => (await Promise.all([toNode.flush(timeout), sentry.flush(timeout)])).every(Boolean),
    }
  }
}
