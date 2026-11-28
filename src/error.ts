/**
 * 「[Fable 5.2] The Sacred Error, in TypeScript: the same value `lib.rs`, `error.go` and」
 * 「[Fable 5.2] the Swift package read and write, and the tests beside it pin the contract.」
 */

// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// "make it so the system cannot lie"
//
// 「[Fable 5.2] A SacredError is closed. A layer can make its own where something broke」
// 「[Fable 5.2] (`from(name).make`), receive one from the layer it asked (`.receive`), and」
// 「[Fable 5.2] pass one on with its line (`pass`). An object written by hand is not one.」

/** A closed set of four. */
export type Severity = "info" | "warn" | "error" | "panic"

const SEVERITIES: readonly string[] = ["info", "warn", "error", "panic"]

/** Where the cursor was when the failing action fired, when a click fired it. */
export type Anchor = { x: number; y: number }

/** Where it happened, which is what decides where it is drawn. */
export type Context = {
  surface: string
  region?: string
  anchor?: Anchor
}

/** The Error as it crosses: the JSON every half reads and writes. */
export type Wire = {
  id: string
  severity: Severity
  context: Context
  title: string
  why: string
  trace?: string[]
  raw?: string
  at: string
  source?: string
  ffi_call?: string
  location?: string
  js_stack?: string
  raw_stderr?: string
  requires_reload?: boolean
}

const MADE: unique symbol = Symbol("made by sacred-error")

/** One failure, whole. Read through its fields; written by nothing outside this module. */
export class SacredError {
  readonly #w: Wire

  /** Not for callers: an Error comes from `make`, `receive`, `decode` or `pass`. */
  constructor(made: typeof MADE, w: Wire) {
    if (made !== MADE) throw new NotAnError("a SacredError is made by an origin or received, not constructed")
    this.#w = w
  }

  get id(): string { return this.#w.id }
  get severity(): Severity { return this.#w.severity }
  get context(): Context {
    const { surface, region, anchor } = this.#w.context
    return { surface, region, anchor: anchor && { ...anchor } }
  }
  get title(): string { return this.#w.title }
  get why(): string { return this.#w.why }
  get trace(): string[] | undefined { return this.#w.trace && [...this.#w.trace] }
  get raw(): string | undefined { return this.#w.raw }
  get at(): string { return this.#w.at }
  get source(): string | undefined { return this.#w.source }
  get ffi_call(): string | undefined { return this.#w.ffi_call }
  get location(): string | undefined { return this.#w.location }
  get js_stack(): string | undefined { return this.#w.js_stack }
  get raw_stderr(): string | undefined { return this.#w.raw_stderr }
  get requires_reload(): boolean { return this.#w.requires_reload === true }

  /** As it crosses. What is absent stays absent. */
  toJSON(): Wire {
    const out: Record<string, unknown> = {}
    for (const [field, value] of Object.entries(this.#w)) {
      if (value === undefined || value === false) continue
      if (Array.isArray(value) && value.length === 0) continue
      out[field] = field === "context" ? withoutAbsent(this.context) : Array.isArray(value) ? [...value] : value
    }
    return out as Wire
  }
}

function withoutAbsent(context: Context): Context {
  const out: Context = { surface: context.surface }
  if (context.region !== undefined) out.region = context.region
  if (context.anchor !== undefined) out.anchor = context.anchor
  return out
}

/** Thrown when a payload claiming to be an Error is not one. */
export class NotAnError extends Error {
  constructor(readonly why: string) {
    super(`not a sacred error: ${why}`)
  }
}

function str(from: Record<string, unknown>, field: string): string {
  const value = from[field]
  if (typeof value !== "string") throw new NotAnError(`${field} is ${typeof value}, want string`)
  return value
}

function said(from: Record<string, unknown>, field: string): string {
  const value = str(from, field)
  if (value === "") throw new NotAnError(`${field} is empty`)
  return value
}

function optionalStr(from: Record<string, unknown>, field: string): string | undefined {
  const value = from[field]
  if (value === undefined || value === null) return undefined
  if (typeof value !== "string") throw new NotAnError(`${field} is ${typeof value}, want string`)
  return value
}

function anchor(from: unknown): Anchor | undefined {
  if (from === undefined || from === null) return undefined
  const at = from as Record<string, unknown>
  if (typeof at.x !== "number" || typeof at.y !== "number") {
    throw new NotAnError("anchor needs numeric x and y")
  }
  return { x: at.x, y: at.y }
}

/**
 * Read one off the wire. An unknown severity throws rather than defaulting —
 * a failure that arrives mislabelled is worse than one that arrives loudly
 * 「[Fable 5.2] broken, and every half refuses the same way.」
 */
export function decode(payload: unknown): SacredError {
  if (typeof payload !== "object" || payload === null) {
    throw new NotAnError(`payload is ${payload === null ? "null" : typeof payload}`)
  }
  const raw = payload as Record<string, unknown>

  const severity = str(raw, "severity")
  if (!SEVERITIES.includes(severity)) {
    throw new NotAnError(`severity "${severity}" is not one of ${SEVERITIES.join(", ")}`)
  }

  const context = raw.context
  if (typeof context !== "object" || context === null) {
    throw new NotAnError("context is missing")
  }
  const inside = context as Record<string, unknown>

  const trace = raw.trace
  if (trace !== undefined && !Array.isArray(trace)) {
    throw new NotAnError("trace is not an array")
  }

  return new SacredError(MADE, {
    id: said(raw, "id"),
    severity: severity as Severity,
    context: {
      surface: said(inside, "surface"),
      region: optionalStr(inside, "region"),
      anchor: anchor(inside.anchor),
    },
    title: said(raw, "title"),
    why: str(raw, "why"),
    trace: trace === undefined ? undefined : [...(trace as string[])],
    raw: optionalStr(raw, "raw"),
    at: str(raw, "at"),
    source: optionalStr(raw, "source"),
    ffi_call: optionalStr(raw, "ffi_call"),
    location: optionalStr(raw, "location"),
    js_stack: optionalStr(raw, "js_stack"),
    raw_stderr: optionalStr(raw, "raw_stderr"),
    requires_reload: raw.requires_reload === true,
  })
}

/** Stable identity, so one failure is one element wherever it is drawn. */
export function key(error: SacredError): string {
  return error.id
}

/** What the layer where it broke knows, and only that. */
export type What = {
  severity: Severity
  context: Context
  /** What did not happen, as the person meets it. */
  title: string
  /** What was said of it: the cause's own words. */
  why: string
  /** The payload that failed, whole. */
  raw?: string
  ffi_call?: string
  /** Where in the code, when it is not the line that calls `make`. */
  location?: string
  js_stack?: string
  raw_stderr?: string
  requires_reload?: boolean
}

/** One layer that makes Errors: a page, a mod, a worker. Named once. */
export type Origin = {
  /** The Error of something that broke here. */
  make(what: What): SacredError
  /** What the layer this one asked answered with, when it failed. */
  receive(asked: string, answered: unknown): SacredError
}

// 「[Fable 5.2] The id, the time, the source and the calling line are this module's to」
// 「[Fable 5.2] say. A What that leaves out where or its title is itself what broke, and」
// 「[Fable 5.2] the Error says so at panic severity with what was given kept in its raw.」
// 「[Fable 5.2] An answer that is not an Error is the receiving layer's own finding, with」
// 「[Fable 5.2] the answer whole as its raw. It never makes the other layer's Error for it.」
/** Names the layer. */
export function from(name: string): Origin {
  let made = 0

  function make(what: What, caller: string | undefined): SacredError {
    const now = new Date()
    made += 1
    const w: Wire = {
      id: `${name}-${now.getTime()}-${made}`,
      severity: what.severity,
      context: { ...what.context, anchor: what.context.anchor && { ...what.context.anchor } },
      title: what.title,
      why: what.why,
      raw: what.raw,
      at: now.toISOString(),
      source: name,
      ffi_call: what.ffi_call,
      location: what.location ?? caller,
      js_stack: what.js_stack,
      raw_stderr: what.raw_stderr,
      requires_reload: what.requires_reload === true,
    }
    const missing = !SEVERITIES.includes(w.severity)
      ? "it has no severity"
      : !w.context.surface
        ? "it does not say where it happened"
        : !w.title
          ? "it has no title"
          : undefined
    if (missing) {
      w.raw = JSON.stringify(what)
      w.why = missing
      w.title = "an Error was made that is not one"
      w.severity = "panic"
      if (!w.context.surface) w.context.surface = name
    }
    return new SacredError(MADE, w)
  }

  return {
    make: (what) => make(what, callerOf()),
    receive(asked, answered) {
      const caller = callerOf()
      try {
        return decode(typeof answered === "string" ? JSON.parse(answered) : answered)
      } catch (notOne) {
        // 「[Fable 5.2] What JSON cannot write (a cycle, a BigInt) is kept as the engine prints it.」
        let text: string
        try {
          text = typeof answered === "string" ? answered : JSON.stringify(answered) ?? String(answered)
        } catch {
          text = String(answered)
        }
        return make(
          {
            severity: "error",
            context: { surface: asked },
            title: `${asked} did not answer with an Error`,
            why: notOne instanceof Error ? notOne.message : String(notOne),
            raw: text,
          },
          caller,
        )
      }
    },
  }
}

/** The frame that called into this module, as the engine wrote it. */
function callerOf(): string | undefined {
  const frame = new Error().stack?.split("\n")[3]?.trim()
  return frame ? frame.replace(/^at /, "") : undefined
}

// "each step in the thread should only say their thing, nothing more"
// 「[Opus 5.5] A hop never makes a new Error out of one it received: it passes the same」
// 「[Opus 5.5] Error on and adds one line to its trace, saying only what that hop did.」
/** The error as it came, with `hop` added to its trace. Nothing else of it changes. */
export function pass(error: SacredError, hop: string): SacredError {
  const w = error.toJSON()
  return new SacredError(MADE, { ...w, trace: [...(w.trace ?? []), hop] })
}

// 「[Fable 5.2] Where the cursor was is what only the surface that took the click knows.」
/** The error as it came, placed at the cursor, when it carries no cursor yet. */
export function anchored(error: SacredError, at: Anchor): SacredError {
  const w = error.toJSON()
  if (w.context.anchor) return error
  return new SacredError(MADE, { ...w, context: { ...w.context, anchor: { ...at } } })
}
