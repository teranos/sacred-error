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
  region?: string | undefined
  anchor?: Anchor | undefined
}

// "Stringly-typed envelopes. A failure crossing a layer boundary must be the `Error` type, not a free-form string."
/**
 * What a program reads of an Error: a reason, and the domain whose vocabulary
 * the reason is a word of. A2A's TASK_NOT_FOUND is a word of a2a-protocol.org;
 * a node's own refusal is a word of that node's.
 */
export type Code = { domain: string; reason: string }

/** Whose word an A2UI error's code is. */
export const A2UI_DOMAIN = "a2ui.org"
/** The code of an Error a person gets past by reloading the page. */
export const RELOAD: Code = { domain: "laye", reason: "RELOAD_REQUIRED" }
/** Whose word an A2A reason is. */
export const A2A_DOMAIN = "a2a-protocol.org"

/** The Error as it crosses: the JSON every half reads and writes. */
export type Wire = {
  id: string
  severity: Severity
  context: Context
  title: string
  why: string
  code?: Code | undefined
  path?: string | undefined
  trace?: string[] | undefined
  raw?: string | undefined
  at: string
  source?: string | undefined
  ffi_call?: string | undefined
  location?: string | undefined
  js_stack?: string | undefined
  raw_stderr?: string | undefined
  requires_reload?: boolean | undefined
}

/** One thing said, by whom, and from which line of code. */
export type Link = { source?: string | undefined; location?: string | undefined; message?: string | undefined }

/** An Error in the shape of proto/sacred/error/v1/error.proto, as it came. */
export type Given = { [member: string]: unknown }

type Links = { chain: Link[]; before: Link[]; passed: Link[] }

const MADE: unique symbol = Symbol("made by sacred-error")

/** One failure, whole. Read through its fields; written by nothing outside this module. */
export class SacredError {
  readonly #w: Wire
  // 「[Opus 5.5] An Error that arrived in the shape of error.proto leaves as it came: a member this」
  // 「[Opus 5.5] module does not read yet is still there. The wire beside it is how it reads.」
  readonly #given?: Given | undefined
  readonly #links?: Links | undefined

  /** Not for callers: an Error comes from `make`, `receive`, `decode` or `pass`. */
  constructor(made: typeof MADE, w: Wire, given?: Given, links?: Links) {
    if (made !== MADE) throw new NotAnError("a SacredError is made by an origin or received, not constructed")
    this.#w = w
    this.#given = given
    this.#links = links
  }

  get id(): string { return this.#w.id }
  get severity(): Severity { return this.#w.severity }
  get context(): Context {
    const { surface, region, anchor } = this.#w.context
    return { surface, region, anchor: anchor && { ...anchor } }
  }
  get title(): string { return this.#w.title }
  get why(): string { return this.#w.why }
  /** What a program reads of it, with whose word it is. */
  get code(): Code | undefined { return this.#w.code && { ...this.#w.code } }
  /** The JSON pointer to what failed: A2UI's `path`. */
  get path(): string | undefined { return this.#w.path }
  get trace(): string[] | undefined { return this.#w.trace && [...this.#w.trace] }
  get raw(): string | undefined { return this.#w.raw }
  get at(): string { return this.#w.at }
  get source(): string | undefined { return this.#w.source }
  get ffi_call(): string | undefined { return this.#w.ffi_call }
  get location(): string | undefined { return this.#w.location }
  get js_stack(): string | undefined { return this.#w.js_stack }
  get raw_stderr(): string | undefined { return this.#w.raw_stderr }
  get requires_reload(): boolean {
    if (!this.#links) return this.#w.requires_reload === true
    const code = this.#w.code
    if (code?.domain === RELOAD.domain && code.reason === RELOAD.reason) return true
    return this.#links.before.some((link) => link.source === "requires_reload" && link.message === "true" && !link.location)
  }

  /** Why: outermost first, root cause last. In the shape before, the why is one link. */
  get chain(): Link[] {
    if (this.#links) return this.#links.chain.map((link) => ({ ...link }))
    const { source, location, why } = this.#w
    const link = only({ source, location, message: why })
    return Object.keys(link).length ? [link] : []
  }
  /** What led up to it. The shape before does not say which of its trace came afterwards, so all of it is here. */
  get before(): Link[] {
    if (this.#links) return this.#links.before.map((link) => ({ ...link }))
    const lines: Link[] = (this.#w.trace ?? []).map((message) => only({ message }))
    if (this.#w.raw_stderr) lines.push({ source: "stderr", message: this.#w.raw_stderr })
    if (this.#w.js_stack) lines.push({ source: "js_stack", message: this.#w.js_stack })
    if (this.#w.at && !aTime(this.#w.at)) lines.push({ source: "at", message: this.#w.at })
    if (this.#w.requires_reload && this.#w.code) lines.push({ source: "requires_reload", message: "true" })
    return lines
  }
  /** Each layer it crossed afterwards. */
  get passed(): Link[] { return (this.#links?.passed ?? []).map((link) => ({ ...link })) }

  /** As it crosses, in the shape it arrived in. What is absent stays absent. */
  toJSON(): Wire | Given {
    if (this.#given) return structuredClone(this.#given)
    const out: Record<string, unknown> = {}
    for (const [field, value] of Object.entries(this.#w)) {
      if (value === undefined || value === false) continue
      if (Array.isArray(value) && value.length === 0) continue
      out[field] = field === "context" ? withoutAbsent(this.context) : Array.isArray(value) ? [...value] : field === "code" ? { ...(value as Code) } : value
    }
    return out as Wire
  }
}

function only(link: Link): Link {
  const out: Link = {}
  if (link.source) out.source = link.source
  if (link.location) out.location = link.location
  if (link.message) out.message = link.message
  return out
}

const PROTO_SEVERITIES = new Map<string, Severity>([
  ["SEVERITY_INFO", "info"],
  ["SEVERITY_WARN", "warn"],
  ["SEVERITY_ERROR", "error"],
  ["SEVERITY_PANIC", "panic"],
])

function object(from: unknown, what: string): Record<string, unknown> {
  if (typeof from !== "object" || from === null || Array.isArray(from)) throw new NotAnError(`${what} is not an object`)
  return from as Record<string, unknown>
}

function linksOf(from: Record<string, unknown>, field: string): Link[] {
  const list = from[field] ?? []
  if (!Array.isArray(list)) throw new NotAnError(`${field} is no list of links`)
  return list.map((one) => {
    const link = object(one, `what ${field} holds`)
    return only({ source: optionalStr(link, "source"), location: optionalStr(link, "location"), message: optionalStr(link, "message") })
  })
}

function axis(from: Record<string, unknown>, name: string): number {
  const value = from[name] ?? 0
  if (typeof value !== "number" || !Number.isFinite(value)) throw new NotAnError("anchor needs numeric x and y")
  return value
}

/** A time as RFC 3339 writes one. */
function aTime(s: string): boolean {
  const digit = (k: number) => s[k] !== undefined && s[k] >= "0" && s[k] <= "9"
  const two = (k: number) => Number(s.slice(k, k + 2))
  const shape = "0000-00-00T00:00:00"
  for (let k = 0; k < shape.length; k++) if (shape[k] === "0" ? !digit(k) : s[k] !== shape[k]) return false
  const year = Number(s.slice(0, 4))
  const month = two(5)
  const leap = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0)
  const most = [0, 31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month]
  if (!most || two(8) < 1 || two(8) > most || two(11) > 23 || two(14) > 59 || two(17) > 59) return false
  let k = shape.length
  if (s[k] === ".") {
    const start = ++k
    while (digit(k)) k++
    if (k === start) return false
  }
  if (s[k] === "Z") return k + 1 === s.length
  if ((s[k] !== "+" && s[k] !== "-") || s.length !== k + 6 || s[k + 3] !== ":") return false
  return [1, 2, 4, 5].every((d) => digit(k + d)) && two(k + 1) <= 23 && two(k + 4) <= 59
}

/** Reads the shape of error.proto. */
function readGiven(came: Record<string, unknown>): SacredError {
  const given = structuredClone(came)
  const severity = PROTO_SEVERITIES.get(str(given, "severity"))
  if (!severity) throw new NotAnError("it has no severity")
  const at = optionalStr(given, "at")
  if (at !== undefined && !aTime(at)) throw new NotAnError("at is not a time")
  const links: Links = { chain: linksOf(given, "chain"), before: linksOf(given, "before"), passed: linksOf(given, "passed") }
  const place = given["anchor"] === undefined || given["anchor"] === null ? undefined : object(given["anchor"], "anchor")
  const words = [...links.before, ...links.passed].map((link) => link.message ?? "")
  return new SacredError(
    MADE,
    {
      id: said(given, "id"),
      severity,
      context: {
        surface: said(given, "surface"),
        region: optionalStr(given, "region") || undefined,
        anchor: place && { x: axis(place, "x"), y: axis(place, "y") },
      },
      title: said(given, "title"),
      why: links.chain.map((link) => link.message ?? "").join(": "),
      code: code(given["code"]),
      path: optionalStr(given, "path"),
      trace: words.length ? words : undefined,
      raw: optionalStr(given, "raw"),
      at: at ?? "",
      source: links.chain[0]?.source,
      ffi_call: optionalStr(given, "call") || undefined,
      location: links.chain[0]?.location,
    },
    given,
    links,
  )
}

/** The error in the shape of error.proto, and itself when it is in it. What the shape has no field for stands in before. */
export function defined(error: SacredError): SacredError {
  if (!isWire(error.toJSON())) return error
  const given: Given = { id: error.id, severity: `SEVERITY_${error.severity.toUpperCase()}` }
  if (aTime(error.at)) given["at"] = error.at
  if (error.code) given["code"] = error.code
  else if (error.requires_reload) given["code"] = { ...RELOAD }
  given["title"] = error.title
  given["surface"] = error.context.surface
  if (error.chain.length) given["chain"] = error.chain
  if (error.before.length) given["before"] = error.before
  if (error.context.region) given["region"] = error.context.region
  const place = error.context.anchor
  if (place && Number.isFinite(place.x) && Number.isFinite(place.y)) given["anchor"] = place
  if (error.path !== undefined) given["path"] = error.path
  if (error.raw !== undefined) given["raw"] = error.raw
  if (error.ffi_call) given["call"] = error.ffi_call
  return readGiven(given)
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

function code(from: unknown): Code | undefined {
  if (from === undefined || from === null) return undefined
  if (typeof from !== "object") throw new NotAnError(`code is ${typeof from}, want a domain and a reason`)
  const said = from as Record<string, unknown>
  if (typeof said["domain"] !== "string" || said["domain"] === "") throw new NotAnError("its code names no domain")
  if (typeof said["reason"] !== "string" || said["reason"] === "") throw new NotAnError("its code has no reason")
  return { domain: said["domain"], reason: said["reason"] }
}

function anchor(from: unknown): Anchor | undefined {
  if (from === undefined || from === null) return undefined
  const at = from as Record<string, unknown>
  if (typeof at["x"] !== "number" || typeof at["y"] !== "number") {
    throw new NotAnError("anchor needs numeric x and y")
  }
  return { x: at["x"], y: at["y"] }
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

  if (!("context" in raw) && "surface" in raw) return readGiven(raw)

  const severity = str(raw, "severity")
  if (!SEVERITIES.includes(severity)) {
    throw new NotAnError(`severity "${severity}" is not one of ${SEVERITIES.join(", ")}`)
  }

  const context = raw["context"]
  if (typeof context !== "object" || context === null) {
    throw new NotAnError("context is missing")
  }
  const inside = context as Record<string, unknown>

  const trace = raw["trace"]
  if (trace !== undefined && !Array.isArray(trace)) {
    throw new NotAnError("trace is not an array")
  }

  return new SacredError(MADE, {
    id: said(raw, "id"),
    severity: severity as Severity,
    context: {
      surface: said(inside, "surface"),
      region: optionalStr(inside, "region"),
      anchor: anchor(inside["anchor"]),
    },
    title: said(raw, "title"),
    why: str(raw, "why"),
    code: code(raw["code"]),
    path: optionalStr(raw, "path"),
    trace: trace === undefined ? undefined : [...(trace as string[])],
    raw: optionalStr(raw, "raw"),
    at: str(raw, "at"),
    source: optionalStr(raw, "source"),
    ffi_call: optionalStr(raw, "ffi_call"),
    location: optionalStr(raw, "location"),
    js_stack: optionalStr(raw, "js_stack"),
    raw_stderr: optionalStr(raw, "raw_stderr"),
    requires_reload: raw["requires_reload"] === true,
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
  /** What a program reads of it, with whose word it is. */
  code?: Code | undefined
  /** The JSON pointer to what failed: A2UI's `path`. */
  path?: string | undefined
  /** The payload that failed, whole. */
  raw?: string | undefined
  ffi_call?: string | undefined
  /** Where in the code, when it is not the line that calls `make`. */
  location?: string | undefined
  js_stack?: string | undefined
  raw_stderr?: string | undefined
  requires_reload?: boolean | undefined
}

/** One layer that makes Errors: a page, a mod, a worker. Named once. */
export type Origin = {
  /** The Error of something that broke here. */
  make(what: What): SacredError
  /** What the layer this one asked answered with, when it failed. */
  receive(asked: string, answered: unknown): SacredError
  /** The A2UI `error` message the layer this one asked answered with. */
  receiveA2UI(asked: string, answered: unknown): SacredError
  /** The A2A error the layer this one asked answered with. */
  receiveA2A(asked: string, answered: unknown): SacredError
}

// 「[Fable 5.2] The id, the time, the source and the calling line are this module's to」
// 「[Fable 5.2] say. A What that leaves out where or its title is itself what broke, and」
// 「[Fable 5.2] the Error says so at panic severity with what was given kept in its raw.」
// 「[Fable 5.2] An answer that is not an Error is the receiving layer's own finding, with」
// 「[Fable 5.2] the answer whole as its raw. It never makes the other layer's Error for it.」
// "so it could be an id we later look up in QNTX Errors and sentry."
// 「[Opus 5.6] A print of what an Error says (FNV-1a, 32 bits), in its id: two programs of one name count」
// 「[Opus 5.6] from 1 each, and at one time made the same id for what are two Errors.」
function printOf(said: (string | undefined)[]): string {
  let print = 0x811c9dc5
  for (const byte of new TextEncoder().encode(said.join("\0"))) print = Math.imul(print ^ byte, 0x01000193)
  return (print >>> 0).toString(16).padStart(8, "0")
}

/** Names the layer. What it makes is in the shape of error.proto. */
export function from(name: string): Origin {
  let made = 0

  function make(what: What, caller: string | undefined): SacredError {
    const now = new Date()
    made += 1
    const w: Wire = {
      id: `${name}-${now.getTime()}-${made}-${printOf([what.context?.surface, what.context?.region ?? "", what.title, what.why, what.raw ?? "", what.js_stack ?? "", caller ?? ""])}`,
      severity: what.severity,
      context: { ...what.context, anchor: what.context.anchor && { ...what.context.anchor } },
      title: what.title,
      why: what.why,
      code: what.code && { ...what.code },
      path: what.path,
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
          : w.code && !w.code.domain
            ? "its code names no domain"
            : w.code && !w.code.reason
              ? "its code has no reason"
              : undefined
    if (missing) {
      w.code = undefined
      w.raw = JSON.stringify(what)
      w.why = missing
      w.title = "an Error was made that is not one"
      w.severity = "panic"
      if (!w.context.surface) w.context.surface = name
    }
    return defined(new SacredError(MADE, w))
  }

  // 「[Fable 5.2] What the renderer said is the renderer's. A2UI's error has no id, time」
  // 「[Fable 5.2] or severity, so those are this layer's: the why says it came as an A2UI」
  // 「[Fable 5.2] error, and the message is kept whole as the raw.」
  function receiveA2UI(asked: string, answered: unknown, caller: string | undefined): SacredError {
    let text: string
    try {
      text = typeof answered === "string" ? answered : JSON.stringify(answered) ?? String(answered)
    } catch (unwritten) {
      text = `${String(answered)} (${String(unwritten)})`
    }
    let notOne: string
    try {
      const message = (typeof answered === "string" ? JSON.parse(answered) : answered) as Record<string, unknown> | null
      const said = message === null || typeof message !== "object" ? undefined : (message["error"] as Record<string, unknown> | undefined)
      if (said === undefined || said === null || typeof said !== "object") notOne = "it has no error"
      else if (typeof said["code"] !== "string" || said["code"] === "") notOne = "its error has no code"
      else if (typeof said["message"] !== "string" || said["message"] === "") notOne = "its error has no message"
      else if (said["surfaceId"] !== undefined && said["functionCallId"] !== undefined) notOne = "its error names both a surface and a function call"
      else {
        return make(
          {
            severity: "error",
            context: { surface: typeof said["surfaceId"] === "string" ? said["surfaceId"] : asked },
            title: said["message"],
            why: `${asked} said so as an A2UI error`,
            code: { domain: A2UI_DOMAIN, reason: said["code"] },
            path: typeof said["path"] === "string" ? said["path"] : undefined,
            ffi_call: typeof said["functionCallId"] === "string" ? said["functionCallId"] : undefined,
            raw: text,
          },
          caller,
        )
      }
    } catch (unread) {
      notOne = unread instanceof Error ? unread.message : String(unread)
    }
    return make(
      { severity: "error", context: { surface: asked }, title: `${asked} did not answer with an A2UI error`, why: notOne, raw: text },
      caller,
    )
  }

  // 「[Fable 5.2] An Error inside an A2A error's details comes back as it was made. Without」
  // 「[Fable 5.2] one, the message and the ErrorInfo's reason and domain are the other agent's;」
  // 「[Fable 5.2] A2A's error has no id, time, place or severity, so those are this layer's.」
  function receiveA2A(asked: string, answered: unknown, caller: string | undefined): SacredError {
    let text: string
    try {
      text = typeof answered === "string" ? answered : JSON.stringify(answered) ?? String(answered)
    } catch (unwritten) {
      text = `${String(answered)} (${String(unwritten)})`
    }
    let notOne: string
    try {
      const said = (typeof answered === "string" ? JSON.parse(answered) : answered) as Record<string, unknown> | null
      if (said === null || typeof said !== "object") throw new NotAnError("it is no object")
      const details = Array.isArray(said["details"]) ? (said["details"] as Record<string, unknown>[]) : []
      let info: Record<string, unknown> | undefined
      for (const detail of details) {
        if (detail === null || typeof detail !== "object") continue
        if (detail["@type"] === A2A_STRUCT && SACRED_ERROR_DETAIL in detail) {
          try {
            return decode(detail[SACRED_ERROR_DETAIL])
          } catch (inside) {
            throw new NotAnError(`the Error in its details is not one: ${inside instanceof Error ? inside.message : String(inside)}`)
          }
        }
        if (detail["@type"] === A2A_ERROR_INFO) info = detail
      }
      if (typeof said["message"] !== "string" || said["message"] === "") notOne = "it has no message"
      else if (info === undefined) notOne = "its details name no reason"
      else if (typeof info["reason"] !== "string" || info["reason"] === "") notOne = "its ErrorInfo has no reason"
      else if (typeof info["domain"] !== "string" || info["domain"] === "") notOne = "its ErrorInfo names no domain"
      else {
        return make(
          {
            severity: "error",
            context: { surface: asked },
            title: said["message"],
            why: `${asked} said so as an A2A error`,
            code: { domain: info["domain"], reason: info["reason"] },
            raw: text,
          },
          caller,
        )
      }
    } catch (unread) {
      notOne = unread instanceof Error ? unread.message : String(unread)
    }
    return make(
      { severity: "error", context: { surface: asked }, title: `${asked} did not answer with an A2A error`, why: notOne, raw: text },
      caller,
    )
  }

  return {
    make: (what) => make(what, callerOf()),
    receiveA2UI: (asked, answered) => receiveA2UI(asked, answered, callerOf()),
    receiveA2A: (asked, answered) => receiveA2A(asked, answered, callerOf()),
    receive(asked, answered) {
      const caller = callerOf()
      try {
        return decode(typeof answered === "string" ? JSON.parse(answered) : answered)
      } catch (notOne) {
        // 「[Fable 5.2] What JSON cannot write (a cycle, a BigInt) is kept as the engine prints it.」
        let text: string
        try {
          text = typeof answered === "string" ? answered : JSON.stringify(answered) ?? String(answered)
        } catch (unwritten) {
          text = `${String(answered)} (${String(unwritten)})`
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
function callerOf(depth = 3): string | undefined {
  const frame = new Error().stack?.split("\n")[depth]?.trim()
  return frame ? frame.replace(/^at /, "") : undefined
}

// "each step in the thread should only say their thing, nothing more"
// 「[Opus 5.5] A hop never makes a new Error out of one it received: it passes the same」
// 「[Opus 5.5] Error on and adds one line to its trace, saying only what that hop did.」
function isWire(came: Wire | Given): came is Wire {
  return "context" in came
}

/** The error as it came, with `hop` added to its trace. Nothing else of it changes. */
export function pass(error: SacredError, hop: string): SacredError {
  const came = error.toJSON()
  if (!isWire(came)) {
    const location = callerOf(3)
    const passed = Array.isArray(came["passed"]) ? came["passed"] : []
    return readGiven({ ...came, passed: [...passed, { ...(location ? { location } : {}), message: hop }] })
  }
  return new SacredError(MADE, { ...came, trace: [...(came.trace ?? []), hop] })
}

// 「[Fable 5.2] Where the cursor was is what only the surface that took the click knows.」
/** The error as it came, placed at the cursor, when it carries no cursor yet. */
export function anchored(error: SacredError, at: Anchor): SacredError {
  if (error.context.anchor) return error
  const w = error.toJSON()
  if (!isWire(w)) return readGiven({ ...w, anchor: { ...at } })
  return new SacredError(MADE, { ...w, context: { ...w.context, anchor: { ...at } } })
}

// "that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"
// "would rather have that relationship be explicit"
// "sacred needs to cohere with A2UI idea of presenting an error to the user"

/** The payload under A2UI v1.0's top-level `error` key (https://a2ui.org/specification/v1.0-a2ui/#error). */
export type A2UIError = {
  code: string
  message: string
  surfaceId?: string
  functionCallId?: string
  path?: string
}

// 「[Fable 5.2] A2UI requires a code, and an Error made without one is not given one here.」
/**
 * The error as A2UI's `error`: its code, its title as the message, where it
 * happened as the surface or the call that failed, and its path.
 */
export function asA2UI(error: SacredError): A2UIError {
  if (!error.code) throw new NotAnError(`"${error.title}" has no code, and A2UI's error requires one`)
  const said: A2UIError = { code: error.code.reason, message: error.title }
  if (error.ffi_call) said.functionCallId = error.ffi_call
  else said.surfaceId = error.context.surface
  if (error.path !== undefined) said.path = error.path
  return said
}

/** A2UI's `ValidationResult` severities. */
export type A2UISeverity = "error" | "warning" | "info"

/** The severity as A2UI spells it. A2UI has no panic, and a panic is an error there. */
export function a2uiSeverity(severity: Severity): A2UISeverity {
  return severity === "warn" ? "warning" : severity === "info" ? "info" : "error"
}

/** Reads A2UI's spelling. A label outside its three is not one. */
export function fromA2UISeverity(label: string): Severity | undefined {
  return label === "error" ? "error" : label === "warning" ? "warn" : label === "info" ? "info" : undefined
}

// "would rather have that relationship be explicit"

/** The A2A detail that names the reason and its domain. */
export const A2A_ERROR_INFO = "type.googleapis.com/google.rpc.ErrorInfo"
/** The A2A detail an Error rides in, whole, under `SACRED_ERROR_DETAIL`. */
export const A2A_STRUCT = "type.googleapis.com/google.protobuf.Struct"
export const SACRED_ERROR_DETAIL = "sacredError"

/**
 * A2A's error as it is told to a client
 * (https://a2a-protocol.org/latest/specification/#332-error-handling): a
 * human-readable message, and typed details, each naming its `@type`.
 */
export type A2AError = { message: string; details: Record<string, unknown>[] }

// 「[Fable 5.2] A2A names a reason for every error, and an Error made without a code is not given one.」
/**
 * The error as A2A's error: its title as the message, its code as the
 * ErrorInfo detail, and the error itself, whole, as a Struct detail.
 */
export function asA2A(error: SacredError): A2AError {
  const code = error.code
  if (!code) throw new NotAnError(`"${error.title}" has no code, and A2A's error names a reason`)
  return {
    message: error.title,
    details: [
      { "@type": A2A_ERROR_INFO, reason: code.reason, domain: code.domain },
      { "@type": A2A_STRUCT, [SACRED_ERROR_DETAIL]: error.toJSON() },
    ],
  }
}
