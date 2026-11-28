//! Sacred Error primitive — see `ERROR.md` at the repository root.
//!
//! One typed value that crosses every layer of the system unchanged.
//!
//! "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
//! "make it so the system cannot lie"
//!
//! 「[Fable 5.2] An [`Error`]'s fields are closed. A layer can [`Origin::make`] its own」
//! 「[Fable 5.2] where something broke, [`Origin::receive`] one from the layer it asked,」
//! 「[Fable 5.2] and [`Error::pass`] one on with its line. No layer writes a field of」
//! 「[Fable 5.2] another layer's Error, because no layer writes a field at all.」

use std::sync::atomic::{AtomicU64, Ordering};

use serde::{Deserialize, Serialize};

/// 「[Fable 5.2] One typed Error, the same JSON in every half. `id` is its stable」
/// 「[Fable 5.2] identity, `context` where it happened, `title` what did not happen,」
/// 「[Fable 5.2] `why` what was said of it, `trace` what led up to it and then each hop」
/// 「[Fable 5.2] it passed through, `raw` the payload that failed, whole.」
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(try_from = "Wire", into = "Wire")]
pub struct Error {
    w: Wire,
}

/// 「[Fable 5.2] The Error as it crosses.」
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Wire {
    id: String,
    severity: Severity,
    context: Context,
    title: String,
    why: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    trace: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    raw: Option<String>,
    at: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    source: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    ffi_call: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    location: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    js_stack: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    raw_stderr: Option<String>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    requires_reload: bool,
}

impl Wire {
    /// 「[Fable 5.2] Why this is no Error, or `None` when it is one.」
    fn unmade(&self) -> Option<&'static str> {
        if self.id.is_empty() {
            Some("it has no id")
        } else if self.context.surface.is_empty() {
            Some("it does not say where it happened")
        } else if self.title.is_empty() {
            Some("it has no title")
        } else {
            None
        }
    }
}

impl TryFrom<Wire> for Error {
    type Error = &'static str;

    fn try_from(w: Wire) -> Result<Self, &'static str> {
        match w.unmade() {
            Some(why) => Err(why),
            None => Ok(Self { w }),
        }
    }
}

impl From<Error> for Wire {
    fn from(e: Error) -> Self {
        e.w
    }
}

/// 「[Fable 5.2] What its maker put there, read and never written.」
impl Error {
    #[must_use]
    pub fn id(&self) -> &str {
        &self.w.id
    }
    #[must_use]
    pub fn severity(&self) -> Severity {
        self.w.severity
    }
    #[must_use]
    pub fn context(&self) -> &Context {
        &self.w.context
    }
    #[must_use]
    pub fn title(&self) -> &str {
        &self.w.title
    }
    #[must_use]
    pub fn why(&self) -> &str {
        &self.w.why
    }
    #[must_use]
    pub fn trace(&self) -> &[String] {
        &self.w.trace
    }
    #[must_use]
    pub fn raw(&self) -> Option<&str> {
        self.w.raw.as_deref()
    }
    #[must_use]
    pub fn at(&self) -> &str {
        &self.w.at
    }
    #[must_use]
    pub fn source(&self) -> Option<&str> {
        self.w.source.as_deref()
    }
    #[must_use]
    pub fn ffi_call(&self) -> Option<&str> {
        self.w.ffi_call.as_deref()
    }
    #[must_use]
    pub fn location(&self) -> Option<&str> {
        self.w.location.as_deref()
    }
    #[must_use]
    pub fn js_stack(&self) -> Option<&str> {
        self.w.js_stack.as_deref()
    }
    #[must_use]
    pub fn raw_stderr(&self) -> Option<&str> {
        self.w.raw_stderr.as_deref()
    }
    #[must_use]
    pub fn requires_reload(&self) -> bool {
        self.w.requires_reload
    }

    // "each step in the thread should only say their thing, nothing more"
    // 「[Opus 5.5] A hop never makes a new Error out of one it received: it passes the same」
    // 「[Opus 5.5] Error on and adds one line to its trace, saying only what that hop did.」
    /// 「[Opus 5.5] The error as it came, with `hop` added to its trace. Nothing else changes.」
    #[must_use]
    pub fn pass(mut self, hop: impl Into<String>) -> Self {
        self.w.trace.push(hop.into());
        self
    }

    /// 「[Fable 5.2] The error as it came, placed at the cursor, when it carries no」
    /// 「[Fable 5.2] cursor yet: what only the surface that took the click knows.」
    #[must_use]
    pub fn anchored(mut self, at: Anchor) -> Self {
        if self.w.context.anchor.is_none() {
            self.w.context.anchor = Some(at);
        }
        self
    }
}

/// 「[Fable 5.2] One layer that makes Errors: a binary, a plugin, a peer. It is named」
/// 「[Fable 5.2] once, with the clock it has, and every Error it makes carries that name」
/// 「[Fable 5.2] as its source. A binary with no clock gives one that returns an empty」
/// 「[Fable 5.2] string, because an invented time would be a lie.」
pub struct Origin {
    name: &'static str,
    clock: fn() -> String,
    made: AtomicU64,
}

/// 「[Fable 5.2] What the layer where it broke knows, and only that.」
#[derive(Clone, Debug)]
pub struct What {
    pub severity: Severity,
    pub context: Context,
    /// 「[Fable 5.2] What did not happen, as the person meets it.」
    pub title: String,
    /// 「[Fable 5.2] What was said of it: the cause's own words.」
    pub why: String,
    /// 「[Fable 5.2] The payload that failed, whole.」
    pub raw: Option<String>,
    pub ffi_call: Option<String>,
    /// 「[Fable 5.2] Where in the code, when it is not the line that calls `make`:」
    /// 「[Fable 5.2] a panic's own location.」
    pub location: Option<String>,
    pub js_stack: Option<String>,
    pub raw_stderr: Option<String>,
    pub requires_reload: bool,
}

impl What {
    /// 「[Fable 5.2] The four things every Error says.」
    pub fn new(
        severity: Severity,
        surface: impl Into<String>,
        title: impl Into<String>,
        why: impl Into<String>,
    ) -> Self {
        Self {
            severity,
            context: Context {
                surface: surface.into(),
                region: None,
                anchor: None,
            },
            title: title.into(),
            why: why.into(),
            raw: None,
            ffi_call: None,
            location: None,
            js_stack: None,
            raw_stderr: None,
            requires_reload: false,
        }
    }
}

impl Origin {
    /// 「[Fable 5.2] Names the layer and gives its clock.」
    #[must_use]
    pub const fn new(name: &'static str, clock: fn() -> String) -> Self {
        Self {
            name,
            clock,
            made: AtomicU64::new(0),
        }
    }

    /// 「[Fable 5.2] The Error of something that broke here. The id, the time, the」
    /// 「[Fable 5.2] source and the line of code that called are this crate's to say. A」
    /// 「[Fable 5.2] `What` that leaves out where or its title is itself what broke, and」
    /// 「[Fable 5.2] the Error says so at panic severity with what was given in its raw.」
    #[track_caller]
    pub fn make(&self, what: What) -> Error {
        // 「[Fable 5.2] Read here, not in a closure: a closure is not the caller.」
        let caller = std::panic::Location::caller().to_string();
        let at = (self.clock)();
        let n = self.made.fetch_add(1, Ordering::Relaxed) + 1;
        let given = format!("{what:?}");
        let mut w = Wire {
            id: if at.is_empty() {
                format!("{}-{n}", self.name)
            } else {
                format!("{}-{at}-{n}", self.name)
            },
            severity: what.severity,
            context: what.context,
            title: what.title,
            why: what.why,
            trace: Vec::new(),
            raw: what.raw,
            at,
            source: Some(self.name.to_string()),
            ffi_call: what.ffi_call,
            location: Some(what.location.unwrap_or(caller)),
            js_stack: what.js_stack,
            raw_stderr: what.raw_stderr,
            requires_reload: what.requires_reload,
        };
        if let Some(missing) = w.unmade() {
            w.raw = Some(given);
            w.why = missing.to_string();
            w.title = "an Error was made that is not one".to_string();
            w.severity = Severity::Panic;
            if w.context.surface.is_empty() {
                w.context.surface = self.name.to_string();
            }
        }
        Error { w }
    }

    /// 「[Fable 5.2] What the layer this one asked answered with, when it failed. The」
    /// 「[Fable 5.2] other layer's Error comes back as it made it. An answer that is not」
    /// 「[Fable 5.2] an Error is this layer's own finding: it says that `asked` did not」
    /// 「[Fable 5.2] answer with one and why not, and keeps the answer whole as its raw.」
    /// 「[Fable 5.2] It never makes the other layer's Error for it.」
    /// 「[Fable 5.2] The same, for an answer as it came off the wire. Bytes that are」
    /// 「[Fable 5.2] not UTF-8 are kept as base64 after [`NOT_TEXT`], every one of them.」
    #[track_caller]
    pub fn receive_bytes(&self, asked: &str, answered: &[u8]) -> Error {
        match std::str::from_utf8(answered) {
            Ok(text) => self.receive(asked, text),
            Err(not_text) => {
                let mut what = What::new(
                    Severity::Error,
                    asked,
                    format!("{asked} did not answer with an Error"),
                    not_text.to_string(),
                );
                what.raw = Some(format!("{NOT_TEXT}{}", base64(answered)));
                self.make(what)
            }
        }
    }

    #[track_caller]
    pub fn receive(&self, asked: &str, answered: &str) -> Error {
        match serde_json::from_str::<Error>(answered) {
            Ok(received) => received,
            Err(not_one) => {
                let mut what = What::new(
                    Severity::Error,
                    asked,
                    format!("{asked} did not answer with an Error"),
                    not_one.to_string(),
                );
                what.raw = Some(answered.to_string());
                self.make(what)
            }
        }
    }
}

/// 「[Fable 5.2] Marks a raw that was not UTF-8.」
pub const NOT_TEXT: &str = "not UTF-8, as base64: ";

fn base64(bytes: &[u8]) -> String {
    const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let n = (u32::from(chunk[0]) << 16)
            | (u32::from(chunk.get(1).copied().unwrap_or(0)) << 8)
            | u32::from(chunk.get(2).copied().unwrap_or(0));
        let sextet = |shift: u32| char::from(ALPHABET[((n >> shift) & 63) as usize]);
        out.push(sextet(18));
        out.push(sextet(12));
        out.push(if chunk.len() > 1 { sextet(6) } else { '=' });
        out.push(if chunk.len() > 2 { sextet(0) } else { '=' });
    }
    out
}

/// 「[Fable 5.2] Severity vocabulary, a closed set of four. An unknown label FAILS」
/// 「[Fable 5.2] decode in every half (axiom enforcement, no silent fallback).」
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Severity {
    Info,
    Warn,
    Error,
    Panic,
}

/// Where the failure happened. `surface` is required; `region` and
/// `anchor` are optional. `anchor` carries the cursor pixel position
/// 「[Fable 5.2] when the failure was click-triggered.」
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Context {
    pub surface: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub region: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub anchor: Option<Anchor>,
}

/// Pixel position where the click happened. Captured from
/// `MouseEvent.clientX/Y` on the JS side.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Anchor {
    pub x: f64,
    pub y: f64,
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    fn no_clock() -> String {
        String::new()
    }

    static HERE: Origin = Origin::new("here", no_clock);

    #[test]
    fn severity_serializes_lowercase_strings_matching_elm_decoder() {
        assert_eq!(serde_json::to_string(&Severity::Info).unwrap(), "\"info\"");
        assert_eq!(serde_json::to_string(&Severity::Warn).unwrap(), "\"warn\"");
        assert_eq!(
            serde_json::to_string(&Severity::Error).unwrap(),
            "\"error\""
        );
        assert_eq!(
            serde_json::to_string(&Severity::Panic).unwrap(),
            "\"panic\""
        );
    }

    // 「[Fable 5.2] The same JSON `error.test.ts` and the Swift tests read, byte for byte.」
    fn from_rust() -> Value {
        json!({
            "id": "err-test-1",
            "severity": "error",
            "context": {"surface": "rust-ffi", "region": "deckbuilder", "anchor": {"x": 100.0, "y": 50.0}},
            "title": "deck preset rejected",
            "why": "preset[2].cards is empty",
            "trace": ["build_preset_decks"],
            "raw": "{\"id\":\"x\",\"cards\":[]}",
            "at": "1234us"
        })
    }

    #[test]
    fn what_is_received_is_what_is_passed_on() {
        let received = HERE.receive("build_preset_decks", &from_rust().to_string());
        assert_eq!(received.id(), "err-test-1");
        assert_eq!(received.title(), "deck preset rejected");
        assert_eq!(received.context().region.as_deref(), Some("deckbuilder"));
        assert_eq!(serde_json::to_value(&received).unwrap(), from_rust());
    }

    #[test]
    fn source_fields_round_trip_and_absent_ones_stay_absent() {
        let mut wire = from_rust();
        wire["source"] = json!("rust-panic");
        wire["ffi_call"] = json!("tsot_apply_action");
        wire["location"] = json!("src/lib.rs:42:8");
        wire["raw_stderr"] = json!("thread main panicked\n");
        wire["requires_reload"] = json!(true);
        let e: Error = serde_json::from_value(wire.clone()).unwrap();
        assert_eq!(e.ffi_call(), Some("tsot_apply_action"));
        assert!(e.requires_reload());
        let out = serde_json::to_value(&e).unwrap();
        assert_eq!(out, wire);
        assert!(out.get("js_stack").is_none(), "None field omitted");
    }

    // "make it so the system cannot lie"
    #[test]
    fn an_answer_that_is_no_error_is_this_layers_finding() {
        for answered in [
            r#"{"id":"x","severity":"mild","context":{"surface":"s"},"title":"t","why":"","at":"1"}"#,
            r#"{"id":"ERR-1","error":"a runtime line opens only a plugin's route","timestamp":1}"#,
            r#"{"id":"x"}"#,
            r#"{"id":"","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}"#,
            "<html><title>502: Bad gateway</title></html>",
            "",
        ] {
            let received = HERE.receive("QNTX /auth/laye/reach", answered);
            assert_eq!(
                received.title(),
                "QNTX /auth/laye/reach did not answer with an Error"
            );
            assert_eq!(
                received.raw(),
                Some(answered),
                "the answer was not kept whole"
            );
            assert_eq!(
                received.source(),
                Some("here"),
                "the finding is not this layer's"
            );
            assert_eq!(received.severity(), Severity::Error);
            assert!(!received.why().is_empty());
        }
    }

    #[test]
    fn what_is_made_says_who_and_where() {
        let made_at = line!() + 1;
        let first = HERE.make(What::new(
            Severity::Warn,
            "collected",
            "what waits was not read",
            "etcd answered 503",
        ));
        let second = HERE.make(What::new(
            Severity::Warn,
            "collected",
            "what waits was not read",
            "",
        ));
        assert_eq!(first.source(), Some("here"));
        assert_ne!(first.id(), second.id());
        assert_eq!(first.at(), "", "a time was invented");
        let said = first.location().unwrap();
        assert!(
            said.starts_with(&format!("{}:{made_at}:", file!())),
            "it says it was made at {said}, and it was made at {}:{made_at}",
            file!()
        );
        assert!(first.trace().is_empty());
    }

    #[test]
    fn a_what_that_says_nothing_is_itself_the_error() {
        let made = HERE.make(What::new(Severity::Warn, "", "", "the store is gone"));
        assert_eq!(made.severity(), Severity::Panic);
        assert_eq!(made.title(), "an Error was made that is not one");
        assert!(
            made.raw().unwrap().contains("the store is gone"),
            "what was given is not kept"
        );
    }

    // "each step in the thread should only say their thing, nothing more"
    #[test]
    fn a_hop_adds_only_its_own_line() {
        let received = HERE.make(What::new(
            Severity::Warn,
            "reach",
            "the line was refused",
            "it is ROOT's",
        ));
        let mut want = serde_json::to_value(&received).unwrap();
        want["trace"] = json!(["q carried it to kapteyn"]);
        let passed = received.pass("q carried it to kapteyn");
        assert_eq!(serde_json::to_value(&passed).unwrap(), want);
    }

    #[test]
    fn the_cursor_is_added_where_there_was_none_and_never_moved() {
        let placed = HERE
            .make(What::new(
                Severity::Error,
                "painter",
                "the partition was not written",
                "",
            ))
            .anchored(Anchor { x: 40.0, y: 60.0 });
        assert_eq!(placed.context().anchor, Some(Anchor { x: 40.0, y: 60.0 }));
        let again = placed.anchored(Anchor { x: 1.0, y: 1.0 });
        assert_eq!(again.context().anchor, Some(Anchor { x: 40.0, y: 60.0 }));
    }

    #[test]
    fn an_answer_that_is_not_text_is_kept_whole() {
        let received = HERE.receive_bytes("peer", &[0xff, 0xfe, b'x']);
        assert_eq!(received.title(), "peer did not answer with an Error");
        assert_eq!(received.raw(), Some("not UTF-8, as base64: //54"));
        assert_eq!(HERE.receive_bytes("peer", b"plain").raw(), Some("plain"));
    }

    #[test]
    fn unknown_severity_label_fails_decode() {
        let result: Result<Severity, _> = serde_json::from_str("\"unknown\"");
        assert!(
            result.is_err(),
            "unknown severity label must fail decode (axiom)"
        );
    }
}
