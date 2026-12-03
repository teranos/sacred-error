// 「[Opus 5.5] A Worker's reporting, and a Durable Object's: the DSN is handed here, and the Worker wraps」
// 「[Opus 5.5] itself in what is returned. What it sends is as @sentry/cloudflare sends it.」

import * as Sentry from "@sentry/cloudflare"

/** 「[Opus 5.5] How a Worker reports, read from what it is bound to.」 */
export type Reporting<Env> = (env: Env) => { dsn: string | undefined; environment: string; traces: number; logs: boolean }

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

export function options<Env>(reporting: Reporting<Env>) {
  return (env: Env) => {
    const r = reporting(env)
    return {
      dsn: r.dsn,
      environment: r.environment,
      tracesSampleRate: r.traces,
      // 「[Opus 5.5] The SDK sends logs unless each is dropped, and collects what a person sent unless told not to.」
      ...(r.logs ? {} : { beforeSendLog: () => null }),
      dataCollection: NOTHING_OF_A_PERSON,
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
