// "the most serious rule in my codebase keeps getting shafted everywhere."
// "make it structurally impossible, to drop this shit."
// "it could be an id we later look up in QNTX Errors and sentry"
//
// 「[Opus 5.6] A Worker ends with its request, and what it was still sending ends with it. So an Error is kept」
// 「[Opus 5.6] in a Durable Object's storage before it is sent, and let go of once the node or Sentry has it.」

import { decode, type SacredError, type Severity } from "./error"
import { envelopeAt } from "./node"

/** 「[Opus 5.6] Where Errors go: the node first, and Sentry where the node does not take one.」 */
export type Goes = { node?: string | undefined; dsn?: string | undefined; environment: string }

/** 「[Opus 5.6] What of a Durable Object's storage is used: DurableObjectStorage has it.」 */
export type Storing = {
  get<T>(key: string): Promise<T | undefined>
  put<T>(key: string, value: T): Promise<void>
  delete(key: string): Promise<boolean>
  list<T>(options: { prefix: string; limit?: number; startAfter?: string; reverse?: boolean }): Promise<Map<string, T>>
  getAlarm(): Promise<number | null>
  setAlarm(at: number): Promise<void>
}

// "connectivity is state btw."
/** 「[Opus 5.6] Whether one of them takes Errors, since when, and why not. Times are in ms since 1970.」 */
export type Standing = { state: "up" | "down"; since: number; why?: string; until?: number }

/** 「[Opus 5.6] refused: this one, and another may be taken. silent: none is, for now.」 */
type Took = "taken" | "refused" | "silent"

type Waits = { error: unknown; since: number }

const WAITS = "sacred-error:waits:"
const STANDS = "sacred-error:stands:"
/** 「[Opus 5.6] The last one asked at the last waking, where more waited behind it.」 */
const UP_TO = "sacred-error:up-to"
const A_MINUTE = 60_000
const AN_HOUR = 60 * A_MINUTE
/** 「[Opus 5.6] The most asked at one waking. The rest are asked at the next.」 */
const AT_ONCE = 50
/** 「[Opus 5.6] How long either has to answer. One that has not by then did not take it.」 */
const ANSWERS_WITHIN = 10_000

const LEVEL: Record<Severity, string> = { info: "info", warn: "warning", error: "error", panic: "fatal" }

// 「[Opus 5.6] The same Error is the same event, however often it is sent: whoever has it already knows it.」
async function eventId(id: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(id))
  return [...new Uint8Array(digest).slice(0, 16)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}

/** 「[Opus 5.6] The envelope an Error leaves in, as every Sentry SDK writes one.」 */
export async function enveloped(error: SacredError, environment: string, since: number): Promise<string> {
  const { surface, region } = error.context
  const event_id = await eventId(error.id)
  const event = {
    event_id,
    timestamp: since / 1000,
    platform: "javascript",
    level: LEVEL[error.severity],
    environment,
    message: error.title,
    tags: { error_id: error.id, surface, ...(region ? { region } : {}) },
    fingerprint: [surface, region ?? "", error.title],
    contexts: { sacred_error: error.toJSON() },
  }
  return [{ event_id, sent_at: new Date(since).toISOString() }, { type: "event" }, event].map((line) => JSON.stringify(line)).join("\n")
}

/** 「[Opus 5.6] The Errors of a Worker: each is kept until something that keeps them has it.」 */
export class Told {
  constructor(
    private readonly storage: Storing,
    private readonly goes: Goes,
    private readonly now: () => number = Date.now,
  ) {}

  /** 「[Opus 5.6] What storage did not keep and neither took: here, for as long as this is.」 */
  private unkept: Array<{ error: SacredError; since: number }> = []

  /** 「[Opus 5.6] Kept, said whole in the log, and sent.」 */
  async tell(errors: SacredError[]): Promise<void> {
    for (const error of errors) {
      console.error(JSON.stringify(error))
      const since = this.now()
      const key = `${WAITS}${String(since).padStart(15, "0")}:${error.id}`
      let kept = true
      try {
        await this.storage.put<Waits>(key, { error: error.toJSON(), since })
      } catch (why) {
        // 「[Opus 5.6] Storage that takes nothing is itself what broke. The Error is offered now, to either.」
        kept = false
        console.error(JSON.stringify({ title: "an Error was not kept before it was sent", error_id: error.id, why: String(why) }))
      }
      const took = await this.offered(error, since, kept ? 5 * A_MINUTE : 0)
      if (took === "taken" && kept) await this.storage.delete(key)
      if (took !== "taken" && !kept) {
        // 「[Opus 5.6] Nothing past this process has it: the log does, whole.」
        console.error(JSON.stringify({ title: "neither storage, the node nor Sentry took this Error", error }))
        this.unkept.push({ error, since })
      }
    }
    await this.wakes()
  }

  /** 「[Opus 5.6] What still waits is offered again, oldest first, until neither answers.」 */
  async again(): Promise<void> {
    // 「[Opus 5.6] One that did not answer is not asked of the rest: each would wait for it.」
    const silent = new Set<"node" | "sentry">()
    for (const one of this.unkept.splice(0)) {
      if ((await this.offered(one.error, one.since, 0, silent)) !== "taken") this.unkept.push(one)
    }
    // 「[Opus 5.6] Those neither will have stay, and are not asked at every waking before the ones behind them.」
    const startAfter = await this.storage.get<string>(UP_TO)
    const page = await this.storage.list<Waits>({ prefix: WAITS, limit: AT_ONCE, ...(startAfter ? { startAfter } : {}) })
    let upTo: string | undefined
    for (const [key, { error, since }] of page) {
      const took = await this.offered(decode(error), since, 5 * A_MINUTE, silent)
      if (took === "silent") break
      if (took === "taken") await this.storage.delete(key)
      upTo = key
    }
    if (page.size === AT_ONCE && upTo) await this.storage.put(UP_TO, upTo)
    else if (startAfter && page.size < AT_ONCE) await this.storage.delete(UP_TO)
    await this.wakes()
  }

  /** "nothing you create is a black box" */
  async standing(): Promise<{ waits: number; oldest: string | null; node: Standing | null; sentry: Standing | null }> {
    const waits = [...(await this.storage.list<Waits>({ prefix: WAITS })).values()]
    return {
      waits: waits.length + this.unkept.length,
      oldest: (waits[0]?.error as { id?: string } | undefined)?.id ?? this.unkept[0]?.error.id ?? null,
      node: (await this.storage.get<Standing>(`${STANDS}node`)) ?? null,
      sentry: (await this.storage.get<Standing>(`${STANDS}sentry`)) ?? null,
    }
  }

  // "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
  /** 「[Opus 5.6] Sentry is offered one only once the node has not taken it for hold ms: a restart is waited out.」 */
  private async offered(error: SacredError, since: number, hold: number, silent = new Set<"node" | "sentry">()): Promise<Took> {
    const envelope = await enveloped(error, this.goes.environment, since)
    const { node, dsn } = this.goes
    const asked = async (who: "node" | "sentry", dsn: string): Promise<Took> => {
      if (silent.has(who)) return "silent"
      const took = await this.takes(who, dsn, envelope)
      if (took === "silent") silent.add(who)
      return took
    }
    const atNode = node?.trim() ? await asked("node", node.trim()) : null
    if (atNode === "taken" || !dsn?.trim()) return atNode ?? "silent"
    if (atNode && this.now() - since < hold) return atNode
    const atSentry = await asked("sentry", dsn.trim())
    // 「[Opus 5.6] Refused by either, it is this one: the next may be taken.」
    return atSentry === "taken" ? "taken" : atNode === "refused" ? "refused" : atSentry
  }

  private async takes(who: "node" | "sentry", dsn: string, envelope: string): Promise<Took> {
    const was = await this.stood(who)
    // "sentry 2000 errors per month is exhausted until 11 jan btw"
    // 「[Opus 5.6] One that said how long it takes nothing is not asked before then.」
    if (was?.until && was.until > this.now()) return "silent"
    let why: string
    let until: number | undefined
    let took: Took = "silent"
    try {
      const answered = await fetch(envelopeAt(dsn), {
        method: "POST",
        body: envelope,
        headers: { "Content-Type": "application/x-sentry-envelope" },
        signal: AbortSignal.timeout(ANSWERS_WITHIN),
      })
      // 「[Opus 5.6] Whether it was taken is the status: what is said beside it may not arrive.」
      const said = await answered.text().catch((unread: unknown) => `(what it said was not read: ${unread})`)
      if (answered.ok) {
        if (was?.state !== "up") await this.stands(who, { state: "up", since: this.now() })
        return "taken"
      }
      if (answered.status >= 400 && answered.status < 500 && answered.status !== 429) took = "refused"
      why = `it answered ${answered.status}: ${said.slice(0, 300)}`
      const after = Number(answered.headers.get("Retry-After"))
      if (after > 0) until = this.now() + after * 1000
    } catch (unreached) {
      why = String(unreached)
    }
    if (was?.state !== "down" || was.why !== why || until !== undefined) {
      const since = was?.state === "down" ? was.since : this.now()
      await this.stands(who, { state: "down", since, why, ...(until === undefined ? {} : { until }) })
    }
    return took
  }

  /** 「[Opus 5.6] Not read, it is said, and it is asked as if it had never been.」 */
  private async stood(who: string): Promise<Standing | undefined> {
    try {
      return await this.storage.get<Standing>(`${STANDS}${who}`)
    } catch (why) {
      console.error(JSON.stringify({ title: `how the ${who} stands was not read`, why: String(why) }))
      return undefined
    }
  }

  /** 「[Opus 5.6] How one stands is looked at, and decides nothing but when it is asked: not kept, it is said.」 */
  private async stands(who: string, standing: Standing): Promise<void> {
    try {
      await this.storage.put(`${STANDS}${who}`, standing)
    } catch (why) {
      console.error(JSON.stringify({ title: `how the ${who} stands was not kept`, standing, why: String(why) }))
    }
  }

  // "awful polling cancer built into everything"
  /**
   * 「[Opus 5.6] While one waits, its Durable Object wakes for it: each minute for the first five, which a restart」
   * 「[Opus 5.6] takes, then each hour. With none waiting nothing wakes.」
   */
  private async wakes(): Promise<void> {
    const [latest] = (await this.storage.list<Waits>({ prefix: WAITS, limit: 1, reverse: true })).values()
    const since = Math.max(latest?.since ?? 0, this.unkept.at(-1)?.since ?? 0)
    if (since === 0) return
    const more = (await this.storage.get(UP_TO)) !== undefined
    const at = this.now() + (more || this.now() - since < 6 * A_MINUTE ? A_MINUTE : AN_HOUR)
    const asked = await this.storage.getAlarm()
    if (asked === null || asked > at) await this.storage.setAlarm(at)
  }
}
