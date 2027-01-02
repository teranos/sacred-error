// 「[Opus 5.5] A Worker's reporting, and a Durable Object's: the DSN is handed here, and the Worker wraps」
// 「[Opus 5.5] itself in what is returned. What it sends is as @sentry/cloudflare sends it.」

import * as Sentry from "@sentry/cloudflare"
import type { SacredError, Severity } from "./error"
import { nodeFirst } from "./node"

export { Told, type Goes, type Standing, type Storing } from "./told"

/** 「[Opus 5.5] How a Worker reports, read from what it is bound to.」 */
export type Reporting<Env> = (env: Env) => {
  /**
   * 「[Opus 5.5] The node that keeps every error. Its errors go there first, and to dsn when the node」
   * 「[Opus 5.5] does not take them.」
   */
  node?: string
  dsn: string | undefined
  environment: string
  traces: number
  logs: boolean
}

export const NOTHING_OF_A_PERSON = {
  userInfo: false,
  cookies: false,
  httpHeaders: false,
  httpBodies: [],
  urlQueryParams: false,
  graphQL: { document: false, variables: false },
  genAI: { inputs: false, outputs: false },
  mcp: { inputs: false, outputs: false },
  databaseQueryData: false,
  queues: false,
  stackFrameVariables: false,
} satisfies Sentry.CloudflareOptions["dataCollection"]

// "Kinda dumb right?"
/**
 * 「[Opus 5.6] The spans @sentry/cloudflare makes of each call to a Durable Object's storage: not sent. Each says」
 * 「[Opus 5.6] only which method was called, by no key, and 0 ms: 985,549 of laye's in 30 days, 0 ms in all.」
 * 「[Opus 5.6] The whole origin: a text would match in part, and take the spans of its SQL, which say what was asked.」
 */
export const STORAGE_SPANS = { attributes: { "sentry.origin": /^auto\.db\.cloudflare\.durable_object$/ } }

type TransportOptions = Parameters<typeof Sentry.createTransport>[0] & { url: string; headers?: Record<string, string> }

/**
 * 「[Opus 5.5] A send that answers once the other end has: @sentry/cloudflare's own holds each send until the」
 * 「[Opus 5.5] request ends and answers at once, so whether the node took an error is not known when it is sent.」
 */
export function fetched(options: TransportOptions) {
  const sends = Sentry.createTransport(options, async (request) => {
    const answered = await fetch(options.url, { method: "POST", body: request.body as BodyInit, ...(options.headers ? { headers: options.headers } : {}) })
    // 「[Opus 5.6] Read so the connection is let go of. Whether it was taken is the status, which is known.」
    await answered.text().catch((why: unknown) => console.error("sacred-error: an answer was not read to its end", answered.status, why))
    return {
      statusCode: answered.status,
      headers: {
        "x-sentry-rate-limits": answered.headers.get("X-Sentry-Rate-Limits"),
        "retry-after": answered.headers.get("Retry-After"),
      },
    }
  })
  return { ...sends, flush: (ms?: number) => within(ms, sends.flush()) }
}

// "What is even Duration"
// "what wakes it ?"
/**
 * 「[Opus 5.6] A flush that is over once everything left. The SDK's own (promisebuffer drain) leaves its timer」
 * 「[Opus 5.6] running beside it, and a Durable Object is awake, and paid for, while a timer runs: laye's C sent」
 * 「[Opus 5.6] what it had within 43 ms, and stayed awake 2 seconds for each request (2026-12-28).」
 */
async function within(ms: number | undefined, leaving: PromiseLike<boolean>): Promise<boolean> {
  if (!ms) return leaving
  let timer: ReturnType<typeof setTimeout> | undefined
  const over = new Promise<boolean>((said) => (timer = setTimeout(() => said(false), ms)))
  try {
    return await Promise.race([leaving, over])
  } finally {
    clearTimeout(timer)
  }
}

// "so what if that dsn is our own node, and it forwards?"
// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
export function options<Env>(reporting: Reporting<Env>) {
  return (env: Env) => {
    const r = reporting(env)
    const node = r.node?.trim() ?? ""
    const dsn = r.dsn?.trim() || node
    return {
      dsn,
      environment: r.environment,
      tracesSampleRate: r.traces,
      ignoreSpans: [STORAGE_SPANS],
      // 「[Opus 5.5] The SDK sends logs unless each is dropped, and collects what a person sent unless told not to.」
      ...(r.logs ? {} : { beforeSendLog: () => null }),
      dataCollection: NOTHING_OF_A_PERSON,
      ...(node && dsn !== node ? { transport: nodeFirst(fetched, node) } : {}),
    } satisfies Sentry.CloudflareOptions
  }
}

/** 「[Opus 5.5] A plain Worker handler, reporting.」 */
export function worker<Env>(reporting: Reporting<Env>, handler: object): object {
  return Sentry.withSentry(options(reporting) as never, handler as never) as object
}

/** 「[Opus 5.5] A plain Durable Object class, reporting.」 */
export function durableObject<Env, C>(reporting: Reporting<Env>, held: C): C {
  return Sentry.instrumentDurableObjectWithSentry(options(reporting) as never, held as never) as C
}

const LEVEL: Record<Severity, Sentry.SeverityLevel> = { info: "info", warn: "warning", error: "error", panic: "fatal" }

/** 「[Opus 5.5] Reports the Error a Worker answered with, whole, as a page reports the one it showed.」 */
export function shown(error: SacredError): void {
  const { surface, region } = error.context
  Sentry.captureMessage(error.title, {
    level: LEVEL[error.severity],
    tags: { error_id: error.id, surface, ...(region ? { region } : {}), "sacred.shown": "true" },
    fingerprint: [surface, region ?? "", error.title],
    contexts: { sacred_error: error.toJSON() as unknown as Record<string, unknown> },
  })
}
