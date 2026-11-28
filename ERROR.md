# The Sacred Error Axiom

## The axiom

**An Error is a first-class primitive — one typed value that crosses every
layer of the system unchanged.** It gets the architectural treatment any
entity gets: its own module, its own render path, its own CSS surface, its
own contract for how it crosses a boundary.

Errors are sacred. Never collapsed, dropped, swallowed or suppressed. They
land in front of the user, contextually, at the point of interaction.

## 「[Fable 5.2] What a layer does with an Error」

"sacred-error should be the main owner of what we see as an error, the way an end user would experience it."

"each step in the thread should only say their thing, nothing more"

"make it so the system cannot lie"

「[Fable 5.2] An Error's fields are closed in every half that makes one. A layer has three things it can do, and this repository is where each is done:」

1. 「[Fable 5.2] **Make** its own, where something broke. The layer names itself once as an origin and says what it alone knows: severity, where, what did not happen, what was said of it, the payload. The id, the time, the source and the line of code are filled in here. A make that leaves out where or what is itself the Error, at panic severity.」
2. 「[Fable 5.2] **Receive** one from the layer it asked. That layer's Error comes back as it was made. An answer that is not an Error is the receiving layer's own finding, "*asked* did not answer with an Error", with the answer whole as its raw. No layer makes another layer's Error for it.」
3. 「[Fable 5.2] **Pass** one on, adding one line to its trace that says what this hop did. Nothing else of it changes.」

| | make | receive | pass |
| --- | --- | --- | --- |
| Go | `From(name).Make(What{})` | `.Receive(asked, answered)` | `Pass(e, hop)` |
| Rust | `Origin::new(name, clock).make(What)` | `.receive(asked, answered)` | `e.pass(hop)` |
| TypeScript | `from(name).make(what)` | `.receive(asked, answered)` | `pass(e, hop)` |
| Swift | `Origin(name).make(What)` | `.receive(asked, answered)` | `e.pass(hop)` |
| D | `Origin(name, clock).make(What)` | `.receive(asked, answered)` | `pass(e, hop)` |

「[Fable 5.2] One more thing is added after an Error is made, by the surface that took the click and only where there is none yet: the cursor (`Anchored`, `anchored`).」

"please give sacred-error its D part so Weft can work on owning the changes required to Ground Code and other D software"

「[Fable 5.2] The D half is `d/sacred_error.d`. It builds under `-betterC`, as ground does: it uses no collector and no Phobos, reads and writes the JSON itself, and an Error owns its text until `release`. Its type is `SacredError`, as D's own `Error` is taken. It makes, receives and passes, and carries `code` and `path`; it does not yet write or receive A2UI's or A2A's error.」

「[Fable 5.2] `src/Error.elm` reads an Error's first eight fields and draws it. It does not make, receive or pass.」

## 「[Fable 5.2] An Error and A2UI's error」

"that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"

"would rather have that relationship be explicit"

"sacred needs to cohere with A2UI idea of presenting an error to the user"

「[Fable 5.2] The axiom lands an Error in front of the user at the point of interaction. A2UI is how an agent's interface presents things to a user, so an Error is written as A2UI's `error` message and received from one, with nothing reshaped by hand.」

| A2UI v1.0 | sacred-error | |
| --- | --- | --- |
| [`error.code`](https://a2ui.org/specification/v1.0-a2ui/#error), required | `code.reason` | the same string; received, its `code.domain` is `a2ui.org` |
| `error.message`, required | `title` | the same string |
| `error.surfaceId` | `context.surface` | when no function call failed |
| `error.functionCallId` | `ffi_call` | mutually exclusive with `surfaceId`, as in A2UI |
| `error.path`, in the [standard validation error format](https://a2ui.org/specification/v1.0-a2ui/#standard-validation-error-format) | `path` | a JSON pointer |
| `ValidationResult.severity`: `error`, `warning`, `info` | `severity`: `error`, `warn`, `info`, `panic` | `warn` is `warning` there; a `panic` is an `error` there |
| none | `id`, `at`, `source`, `location`, `why`, `trace`, `raw` | sacred-error says more |

| | written as A2UI's error | received from one |
| --- | --- | --- |
| Go | `e.AsA2UI()` | `From(name).ReceiveA2UI(asked, answered)` |
| Rust | `e.as_a2ui()` | `Origin::receive_a2ui(asked, answered)` |
| TypeScript | `asA2UI(e)` | `from(name).receiveA2UI(asked, answered)` |
| Swift | `e.asA2UI()` | `Origin(name).receiveA2UI(asked, answered)` |

「[Fable 5.2] A2UI requires a `code`. An Error made without one is not written as A2UI's error, and is not given a code to make it one.」

「[Fable 5.2] A2UI's error has no id, time or severity. One that is received gets this layer's id and time and the severity `error`; its `why` says it came as an A2UI error, and the message is kept whole as its `raw`.」

「[Fable 5.2] Where the two differ: A2UI leaves showing a failure to the user as "the adapter's choice" ([Failure Propagation & Recovery Rules](https://a2ui.org/specification/v1.0-a2ui/#3-failure-propagation--recovery-rules)). Here it is not a choice.」

## 「[Fable 5.2] An Error and A2A's error」

"that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"

"would rather have that relationship be explicit"

「[Fable 5.2] A2A is how one agent tells another that it failed ([Error Handling](https://a2a-protocol.org/latest/specification/#332-error-handling)). Its error carries structured details, so an Error crosses A2A whole inside them: what the other agent receives is the Error that was made, trace and all.」

| A2A | sacred-error | |
| --- | --- | --- |
| `ErrorInfo.reason`: `TASK_NOT_FOUND`, `INVALID_PARAMS`, `UNAUTHORIZED`, … | `code.reason` | the same string |
| `ErrorInfo.domain`: `a2a-protocol.org` | `code.domain` | whose word the reason is |
| the message, "a human-readable description of the error returned to clients" | `title` | the same string |
| a `Struct` detail, under `sacredError` | the Error, whole | every field, as it was made |
| none | where, id, time, severity, trace | sacred-error says more; they cross inside the `Struct` detail |

| | written as A2A's error | received from one |
| --- | --- | --- |
| Go | `e.AsA2A()` | `From(name).ReceiveA2A(asked, answered)` |
| Rust | `e.as_a2a()` | `Origin::receive_a2a(asked, answered)` |
| TypeScript | `asA2A(e)` | `from(name).receiveA2A(asked, answered)` |
| Swift | `e.asA2A()` | `Origin(name).receiveA2A(asked, answered)` |

「[Fable 5.2] A2A names a reason for every error. An Error made without a `code` is not written as A2A's error, and is not given one.」

「[Fable 5.2] An A2A error with no Error inside has no id, time, place or severity. Received, those are this layer's; its `why` says it came as an A2A error, and it is kept whole as its `raw`.」

「[Fable 5.2] Where the two differ: A2A's SDK names an error it does not recognise `INTERNAL_ERROR`. Here nothing unknown is given a name it did not have.」

## 「[Fable 5.2] What a code is」

"Stringly-typed envelopes. A failure crossing a layer boundary must be the `Error` type, not a free-form string."

「[Fable 5.2] A `code` is what a program reads of an Error, and it is two things: a `reason`, and the `domain` whose vocabulary the reason is a word of. `TASK_NOT_FOUND` is a word of `a2a-protocol.org`, `VALIDATION_FAILED` of `a2ui.org`, and a node's own refusal is a word of that node's. A code that is a bare string, or names no domain, is not the shape.」

## What the axiom forbids

1. **Silent drops.** No `Err _ -> (model, Cmd.none)`, no `.catch(() => {})`,
   no `let _ = result` on a `Result` that carries meaningful failure, no
   `unwrap_or_default` on a `Result`, no printing and continuing without the
   pipeline being told.
2. **Stringly-typed envelopes.** A failure crossing a layer boundary must be
   the `Error` type, not a free-form string. Strings rot; typed values
   type-check.
3. **Ad-hoc per-surface renders.** No bespoke "show this red" div in every
   component. The primitive's `view` is the one render path.
4. **Errors visible only in devtools.** Devtools are an admission of failure
   to surface.
5. **Errors without context.** An Error that does not say where it came from
   — which surface, which interaction, which payload — is unactionable.
   No `"decode failed"` without the field path and the raw input.

## What the axiom requires

1. 「[Fable 5.2] **One type.** `src/lib.rs`, `error.go`, `src/error.ts`, `Sources/SacredError`」
   「[Fable 5.2] and `d/sacred_error.d` in this repository are the same value, and the tests」
   「[Fable 5.2] on each side are what keep them agreeing. An unknown severity fails the」
   「[Fable 5.2] decode rather than defaulting, and so does an absent or empty id, surface」
   「[Fable 5.2] or title.」
2. **One render path.** `Error.view` is canonical. The log uses it, inline
   surfaces use it, the panic banner uses it. A new component that wants to
   show a failure imports it rather than rolling a div.
3. **Routed at every boundary.** Every port decoder, every `Result`
   propagation, every catch, every place that would otherwise print and move
   on goes through the pipeline.
4. **Contextual placement.** An Error declares its context at construction,
   and the renderer places it there.
5. **Stable identity.** Each Error has an id, scoped to a session. The same
   Error shown in the log and inline at its surface is keyed to the same DOM
   node, so a re-render moves it rather than rebuilding it.

## Visual contract

The render is **not a side panel, not a drawer, not a log line somebody has
to scroll to find**. It is an overlay anchored where the failure happened,
styled as a terminal diagnostic block.

**Position — the primary case is the cursor.** The mental model is *I click
on something, it doesn't work, error right there where my cursor is.* The
overlay opens at the cursor's position at the moment the failing action
fired, not at the surface's bounding box. The Error carries an `Anchor` in
its context, captured from the DOM `MouseEvent.clientX/clientY`. It flips
corner if it would clip off-screen.

**Position — the fallback.** A failure with no click behind it — an async
payload that fails to decode, a panic envelope — has no cursor. It anchors
at the surface's bounding box via `surface` and `region`. This is the
minority case.

**Ground**: dark red, `#2a0c0c` filled, `#4a1414` border. Saturated enough to
be impossible to miss without being unreadable. The CSS lives in
`Error.styles`, with the primitive, not in the page.

**Typography**: monospace, pre-wrapped, so multi-line stack content reads
the way it was written.

**Colour inside the block**: a severity ribbon down the left edge — info
`#88f`, warn `#fc6`, error `#f66`, panic `#f0f`. Field labels muted at
`#888`, the title in the severity colour, the cause chain at `#ddd`, and the
trace dimmed to `#aaa` and indented one level so the eye can skip it.

**Content**, in this order:

1. `error:` the one-line title.
2. `why:` the cause chain. For a decode failure, the path plus expected
   versus got. For an FFI failure, which call and which argument.
3. 「[Fable 5.2] `trace:` the chain leading up to it, drained at the moment of emission,」
   「[Fable 5.2] and after it one line for each hop it was passed through, in order.」
4. `dismiss [esc]`, small, bottom right.

**Dismissal** is a state transition, not a destroy. The same DOM element
stays, hidden, and the Error stays in the log — so it is recoverable.

This is the sole render for a live Error. A log view is a stripped
historical mirror, for tracing a session, not for attention.

## Consumers

「[Fable 5.2] A consumer names its origin once and has make, receive and pass. What stays the consumer's is the buffer it keeps its Errors in, and in Rust the clock it gives its origin, because a binary with no clock says so with an empty time and an invented one would be a lie.」
