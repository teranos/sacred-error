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
  /**
   * 「[Opus 5.6] The route a request is under, by its method and path: what its span is named by, and its」
   * 「[Opus 5.6] http.route. Undefined leaves the span named by its method alone, as the SDK names it.」
   */
  route?: (method: string, path: string) => string | undefined
  /** 「[Opus 5.6] Whether a request ended as it always does, asked once it ended: such a one is not sent.」 */
  routine?: (answered: Answered) => boolean
}

/** 「[Opus 5.6] A request a Worker or a Durable Object answered, as its span says once it ended.」 */
export type Answered = {
  /** 「[Opus 5.6] The trace's id, 32 hex digits, the same at every Worker the request went through.」 */
  trace: string
  method: string | undefined
  path: string | undefined
  status: number | undefined
  /** 「[Opus 5.6] As the SDK has it: thrown, or answered from 400.」 */
  failed: boolean
  /** 「[Opus 5.6] How long it took, in ms.」 */
  took: number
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

type SpanOut = {
  trace_id: string
  span_id: string
  start_timestamp: number
  end_timestamp: number
  status: string
  is_segment: boolean
  attributes?: Record<string, { value?: unknown } | undefined>
}
type Envelope = [unknown, Array<[{ type?: string; item_count?: number }, unknown]>]
type Make = (options: TransportOptions) => ReturnType<typeof fetched>

// "Yeah, gets the same rule as the other two."
/**
 * 「[Opus 5.6] The transport make would make, without the requests that ended as they always do, and」
 * 「[Opus 5.6] without what is under them. The SDK streams each span once it ended and asks nobody then whether」
 * 「[Opus 5.6] it is wanted: beforeSendTransaction is not called, and beforeSendSpan drops nothing. How a」
 * 「[Opus 5.6] request ended is first known here, in the envelope that carries its span.」
 *
 * 「[Opus 5.6] A span whose request is not in the same envelope is sent: how that one ended is not known. It is」
 * 「[Opus 5.6] so when another request at the same isolate ends first, as the SDK then sends all it holds. A rule」
 * 「[Opus 5.6] that throws drops nothing.」
 */
export function withoutRoutine(make: Make, routine: (answered: Answered) => boolean): Make {
  const isRoutine = (span: SpanOut): boolean => {
    const of = (key: string) => span.attributes?.[key]?.value
    const [method, path, status] = [of("http.request.method"), of("url.path"), of("http.response.status_code")]
    try {
      return routine({
        trace: span.trace_id,
        method: typeof method === "string" ? method : undefined,
        path: typeof path === "string" ? path : undefined,
        status: typeof status === "number" ? status : undefined,
        failed: span.status !== "ok",
        took: (span.end_timestamp - span.start_timestamp) * 1000,
      })
    } catch {
      return false
    }
  }
  return (options) => {
    const sends = make(options)
    return {
      ...sends,
      send: (envelope) => {
        const [header, items] = envelope as unknown as Envelope
        const left = items.flatMap((item): Envelope[1] => {
          const [about, held] = item
          const spans = (held as { items?: SpanOut[] } | undefined)?.items
          if (about.type !== "span" || !Array.isArray(spans)) return [item]
          const dropped = new Set(spans.filter((span) => span.is_segment && isRoutine(span)).map((span) => span.span_id))
          if (dropped.size === 0) return [item]
          const kept = spans.filter((span) => !dropped.has(span.span_id) && !dropped.has(String(span.attributes?.["sentry.segment.id"]?.value)))
          return kept.length === 0 ? [] : [[{ ...about, item_count: kept.length }, { ...(held as object), items: kept }]]
        })
        if (left.length === 0 && items.length > 0) return Promise.resolve({})
        return sends.send((left.every((item, at) => item === items[at]) && left.length === items.length ? envelope : [header, left]) as typeof envelope)
      },
    }
  }
}

/** 「[Opus 5.6] A request's span named by its route, as OpenTelemetry names one: the method, then http.route.」 */
function byRoute(route: (method: string, path: string) => string | undefined) {
  return Sentry.httpServerIntegration({
    onSpanCreated: (span, request) => {
      const at = route(request.method, new URL(request.url).pathname)
      if (at === undefined) return
      span.updateName(`${request.method} ${at}`)
      // 「[Opus 5.6] After the name: naming a span says its name is "custom".」
      span.setAttributes({ "http.route": at, "sentry.segment.name.source": "route" })
    },
  })
}

// "so what if that dsn is our own node, and it forwards?"
// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
export function options<Env>(reporting: Reporting<Env>) {
  return (env: Env) => {
    const r = reporting(env)
    const node = r.node?.trim() ?? ""
    const dsn = r.dsn?.trim() || node
    const first = node && dsn !== node ? nodeFirst(fetched, node) : undefined
    const transport = r.routine ? withoutRoutine(first ?? fetched, r.routine) : first
    return {
      dsn,
      environment: r.environment,
      tracesSampleRate: r.traces,
      // 「[Opus 5.5] The SDK sends logs unless each is dropped, and collects what a person sent unless told not to.」
      ...(r.logs ? {} : { beforeSendLog: () => null }),
      dataCollection: NOTHING_OF_A_PERSON,
      ...(r.route ? { integrations: [byRoute(r.route)] } : {}),
      ...(transport ? { transport } : {}),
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
