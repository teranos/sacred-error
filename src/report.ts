// 「[Opus 5.5] A page's errors leave here and nowhere else: the DSN is handed to report, the client is」
// 「[Opus 5.5] made here, and the page holds neither. The page's log lines, metrics and traces leave on」
// 「[Opus 5.5] the same client.」

import * as Sentry from "@sentry/browser"
import type { SacredError, Severity } from "./error"
import { keptIn, type Store } from "./kept"
import { type Holding, nodeFirst, RESTART } from "./node"

/** 「[Opus 5.5] How a page reports. An empty dsn reports nothing.」 */
export type Reporting = {
  /**
   * 「[Opus 5.5] The node that keeps every error. Its errors go there first, and to dsn when the node」
   * 「[Opus 5.5] does not take them. With no dsn, the node alone.」
   */
  node?: string
  dsn: string
  release: string
  environment: string
  /** 「[Opus 5.5] Whether a trace is kept; none given, no trace is made.」 */
  sampleTrace?: () => boolean
  /** 「[Opus 5.5] Takes the place of sending, for a test.」 */
  transport?: Sentry.BrowserOptions["transport"]
  /** 「[Opus 5.5] How an error the node did not take waits for it: a restart's length, unless a test says.」 */
  holding?: Holding
}

/** 「[Opus 5.5] Starts the client. It says whether anything leaves.」 */
export function report(r: Reporting): boolean {
  // 「[Opus 5.5] CodeRabbit on sacred-error #28: a client disabled or replaced kept its storage listener, and」
  // 「[Opus 5.5] could still take another page's record and send it. The one before stops looking.」
  retire?.()
  retire = undefined
  const node = r.node?.trim() ?? ""
  const dsn = r.dsn.trim() || node
  if (!dsn) {
    // 「[Opus 5.5] A client started before is ended: an empty dsn reports nothing.」
    Sentry.getCurrentScope().setClient(undefined)
    return false
  }
  const sample = r.sampleTrace
  Sentry.init({
    dsn,
    release: r.release,
    environment: r.environment,
    sendDefaultPii: false,
    // 「[Opus 5.5] Deep enough that an Error leaves whole, its anchor with it.」
    normalizeDepth: 6,
    ...(node && dsn !== node
      ? { transport: nodeFirst(r.transport ?? Sentry.makeFetchTransport, node, kept(node, r.holding ?? RESTART)) }
      : r.transport
        ? { transport: r.transport }
        : {}),
    ...(sample
      ? {
          integrations: [Sentry.browserTracingIntegration({ enableLongAnimationFrame: true })],
          tracesSampler: (context) => context.parentSampled ?? sample(),
        }
      : {}),
  })
  return true
}

// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
/**
 * 「[Opus 5.5] A page keeps what it holds in its origin's localStorage, so a hidden tab, a closed one or a」
 * 「[Opus 5.5] killed app does not end it: the next page goes on with it. A record no page has written for」
 * 「[Opus 5.5] 2 minutes, or the hold if shorter, is one whose page is gone. Where localStorage cannot be used, nothing is kept.」
 */
const TAKEN_AFTER = 120_000

function kept(node: string, holding: Holding): Holding {
  if (holding.store || holding.hold <= 0) return holding
  let store: Store | undefined
  try {
    const storage = globalThis.localStorage
    void storage.length
    // 「[Opus 5.5] CodeRabbit on QNTX-Web #164: taken over only once unwritten for the hold, a closed page's」
    // 「[Opus 5.5] Error waited up to a second hold. A page that holds anything writes its record each retry, and」
    // 「[Opus 5.5] a hidden one at least once a minute, so one unwritten for 2 minutes is a closed or frozen page;」
    // 「[Opus 5.5] a frozen one that wakes finds it taken and lets go of it.」
    let retired = false
    let listening: ((event: Event) => void) | undefined
    const kept = keptIn(storage, node, Math.min(holding.hold, TAKEN_AFTER), Date.now, (heard) => {
      listening = (event) => heard((event as StorageEvent).key)
      globalThis.addEventListener?.("storage", listening)
    })
    // 「[Opus 5.5] Retired, it takes no other page's record; what this client already holds it still keeps.」
    store = {
      load: () => (retired ? { held: [] } : kept.load()),
      save: (held) => kept.save(held),
      watch: (changed) => kept.watch?.(() => retired || changed()),
    }
    retire = () => {
      retired = true
      if (listening) globalThis.removeEventListener?.("storage", listening)
    }
  } catch (why) {
    console.error("sacred-error: this page keeps nothing past itself", why)
    store = undefined
  }
  return store ? { ...holding, store } : holding
}

/** 「[Opus 5.5] Ends the current client's looking at other pages' records.」 */
let retire: (() => void) | undefined

const LEVEL: Record<Severity, Sentry.SeverityLevel> = { info: "info", warn: "warning", error: "error", panic: "fatal" }

/** 「[Opus 5.5] Reports the Error a person was shown, whole.」 */
export function shown(error: SacredError): void {
  const { surface, region } = error.context
  Sentry.captureMessage(error.title, {
    level: LEVEL[error.severity],
    tags: { error_id: error.id, surface, ...(region ? { region } : {}), "sacred.shown": "true" },
    fingerprint: [surface, region ?? "", error.title],
    contexts: { sacred_error: error.toJSON() as unknown as Record<string, unknown> },
  })
}

/** 「[Opus 5.5] Reports a failure that is not yet an Error: what was thrown, or the words said of it.」 */
export function failed(what: Error | string, context: string, extra: Record<string, unknown>): void {
  if (typeof what === "string") Sentry.captureMessage(what, { tags: { context }, extra, level: "error" })
  else Sentry.captureException(what, { tags: { context }, extra })
}

export type Attributes = Record<string, string | number | boolean>

/** 「[Opus 5.5] One log line, leaving.」 */
export function line(level: "info" | "warn" | "error", message: string, attributes: Attributes): void {
  Sentry.logger[level](message, attributes)
}

/** 「[Opus 5.5] What is measured, leaving.」 */
export const measured = {
  count: (name: string, value: number, unit: string | undefined, attributes: Attributes): void =>
    Sentry.metrics.count(name, value, { ...(unit ? { unit } : {}), attributes }),
  distribution: (name: string, value: number, unit: string, attributes: Attributes): void =>
    Sentry.metrics.distribution(name, value, { unit, attributes }),
}

/** 「[Opus 5.5] Waits for what was reported to leave.」 */
export function flush(ms: number): Promise<boolean> {
  return Promise.resolve(Sentry.flush(ms))
}
