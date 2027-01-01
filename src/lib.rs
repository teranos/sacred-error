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

#[cfg(feature = "report")]
mod node;
#[cfg(feature = "report")]
pub mod report;

mod end;
pub use end::{kept_by, Keeper};
#[cfg(not(target_arch = "wasm32"))]
pub use end::says;

use std::sync::atomic::{AtomicU64, Ordering};

use serde::{Deserialize, Serialize};

/// 「[Fable 5.2] One typed Error, the same JSON in every half. `id` is its stable」
/// 「[Fable 5.2] identity, `context` where it happened, `title` what did not happen,」
/// 「[Fable 5.2] `why` what was said of it, `trace` what led up to it and then each hop」
/// 「[Fable 5.2] it passed through, `raw` the payload that failed, whole.」
///
/// 「[Opus 5.6] The last of it to go reports it (`end.rs`), so it is not lost where it is let go of.」
#[must_use = "an Error is answered with, passed on or shown"]
#[derive(Clone, Debug)]
pub struct Error {
    w: Box<Wire>,
    /// 「[Opus 5.5] Of an Error that arrived in the shape of error.proto; `w` is how it reads.」
    given: Option<Box<given::Given>>,
    end: end::End,
}

/// 「[Opus 5.6] Two are the same by what they say, not by which copy is held.」
impl PartialEq for Error {
    fn eq(&self, other: &Self) -> bool {
        self.w == other.w && self.given == other.given
    }
}

impl Drop for Error {
    fn drop(&mut self) {
        if self.end.lost() {
            end::let_go(self);
        }
    }
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {} ({})", self.w.title, self.w.why, self.w.id)
    }
}

impl std::error::Error for Error {}

mod given;
pub use given::Link;

/// 「[Fable 5.2] The Error as it crosses.」
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Wire {
    id: String,
    severity: Severity,
    context: Context,
    title: String,
    why: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    code: Option<Code>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    path: Option<String>,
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
        } else if self.code.as_ref().is_some_and(|c| c.domain.is_empty()) {
            Some("its code names no domain")
        } else if self.code.as_ref().is_some_and(|c| c.reason.is_empty()) {
            Some("its code has no reason")
        } else {
            None
        }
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
    /// 「[Fable 5.2] What a program reads of it, with whose word it is.」
    #[must_use]
    pub fn code(&self) -> Option<&Code> {
        self.w.code.as_ref()
    }
    /// 「[Fable 5.2] The JSON pointer to what failed: A2UI's `path`.」
    #[must_use]
    pub fn path(&self) -> Option<&str> {
        self.w.path.as_deref()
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
        self.w.requires_reload || self.reloads()
    }

    // "each step in the thread should only say their thing, nothing more"
    // 「[Opus 5.5] A hop never makes a new Error out of one it received: it passes the same」
    // 「[Opus 5.5] Error on and adds one line to its trace, saying only what that hop did.」
    /// 「[Opus 5.5] The error as it came, with `hop` added to its trace. Nothing else changes.」
    #[track_caller]
    pub fn pass(mut self, hop: impl Into<String>) -> Self {
        if self.given.is_some() {
            return self.hopped(std::panic::Location::caller(), hop.into());
        }
        self.w.trace.push(hop.into());
        self
    }

    /// 「[Fable 5.2] The error as it came, placed at the cursor, when it carries no」
    /// 「[Fable 5.2] cursor yet: what only the surface that took the click knows.」
    pub fn anchored(mut self, at: Anchor) -> Self {
        if self.w.context.anchor.is_none() {
            self.w.context.anchor = Some(at);
            self.place(at);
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
    /// 「[Fable 5.2] What a program reads of it, with whose word it is.」
    pub code: Option<Code>,
    /// 「[Fable 5.2] The JSON pointer to what failed: A2UI's `path`.」
    pub path: Option<String>,
    /// 「[Fable 5.2] The payload that failed, whole.」
    pub raw: Option<String>,
    /// 「[Opus 5.5] What led up to it, as the layer where it broke knows it.」
    pub trace: Vec<String>,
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
            code: None,
            path: None,
            raw: None,
            trace: Vec::new(),
            ffi_call: None,
            location: None,
            js_stack: None,
            raw_stderr: None,
            requires_reload: false,
        }
    }
}

// "so it could be an id we later look up in QNTX Errors and sentry."
/// 「[Opus 5.6] A print of what an Error says (FNV-1a, 32 bits), in its id: two programs of one name count」
/// 「[Opus 5.6] from 1 each, and in one second made the same id for what are two Errors.」
fn print_of(said: &[&str]) -> u32 {
    said.iter().flat_map(|one| one.bytes().chain([0])).fold(0x811c_9dc5, |print, byte| (print ^ u32::from(byte)).wrapping_mul(0x0100_0193))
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
        let said = print_of(&[&given, &caller]);
        let mut w = Wire {
            id: if at.is_empty() {
                format!("{}-{n}-{said:08x}", self.name)
            } else {
                format!("{}-{at}-{n}-{said:08x}", self.name)
            },
            severity: what.severity,
            context: what.context,
            title: what.title,
            why: what.why,
            code: what.code,
            path: what.path,
            trace: what.trace,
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
        // 「[Opus 5.5] What it makes is in the shape of error.proto.」
        Error {
            w: Box::new(w),
            given: None,
            end: end::End::new(),
        }
        .defined()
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

// "that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"
// "would rather have that relationship be explicit"
// "sacred needs to cohere with A2UI idea of presenting an error to the user"
/// 「[Fable 5.2] The payload under A2UI v1.0's top-level `error` key」
/// 「[Fable 5.2] (<https://a2ui.org/specification/v1.0-a2ui/#error>). `surface_id` and」
/// 「[Fable 5.2] `function_call_id` are mutually exclusive there, and so they are here.」
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct A2uiError {
    pub code: String,
    pub message: String,
    #[serde(rename = "surfaceId", default, skip_serializing_if = "Option::is_none")]
    pub surface_id: Option<String>,
    #[serde(
        rename = "functionCallId",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub function_call_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
}

#[derive(Deserialize)]
struct A2uiMessage {
    error: Option<A2uiError>,
}

impl Error {
    /// 「[Fable 5.2] The Error as A2UI's `error`: its code, its title as the message,」
    /// 「[Fable 5.2] where it happened as the surface or the call that failed, and its」
    /// 「[Fable 5.2] path. A2UI requires a code, and an Error made without one is not」
    /// 「[Fable 5.2] given one here.」
    ///
    /// # Errors
    ///
    /// When the Error has no code.
    pub fn as_a2ui(&self) -> Result<A2uiError, String> {
        let Some(code) = self.w.code.as_ref().map(|c| c.reason.clone()) else {
            return Err(format!(
                "{:?} has no code, and A2UI's error requires one",
                self.w.title
            ));
        };
        let call = self.w.ffi_call.clone();
        Ok(A2uiError {
            code,
            message: self.w.title.clone(),
            surface_id: if call.is_none() {
                Some(self.w.context.surface.clone())
            } else {
                None
            },
            function_call_id: call,
            path: self.w.path.clone(),
        })
    }
}

impl Origin {
    /// 「[Fable 5.2] The A2UI `error` message `asked` answered with. Its code, message,」
    /// 「[Fable 5.2] surface, call and path are the renderer's. A2UI's error has no id,」
    /// 「[Fable 5.2] time or severity, so those are this layer's: the why says it came as」
    /// 「[Fable 5.2] an A2UI error, and the message is kept whole as the raw. An answer」
    /// 「[Fable 5.2] that is not an A2UI error is this layer's finding, as with `receive`.」
    #[track_caller]
    pub fn receive_a2ui(&self, asked: &str, answered: &str) -> Error {
        let not_one = match serde_json::from_str::<A2uiMessage>(answered) {
            Err(e) => e.to_string(),
            Ok(A2uiMessage { error: None }) => "it has no error".to_string(),
            Ok(A2uiMessage { error: Some(said) }) => {
                if said.code.is_empty() {
                    "its error has no code".to_string()
                } else if said.message.is_empty() {
                    "its error has no message".to_string()
                } else if said.surface_id.is_some() && said.function_call_id.is_some() {
                    "its error names both a surface and a function call".to_string()
                } else {
                    let mut what = What::new(
                        Severity::Error,
                        said.surface_id.unwrap_or_else(|| asked.to_string()),
                        said.message,
                        format!("{asked} said so as an A2UI error"),
                    );
                    what.code = Some(Code::new(A2UI_DOMAIN, said.code));
                    what.path = said.path;
                    what.ffi_call = said.function_call_id;
                    what.raw = Some(answered.to_string());
                    return self.make(what);
                }
            }
        };
        let mut what = What::new(
            Severity::Error,
            asked,
            format!("{asked} did not answer with an A2UI error"),
            not_one,
        );
        what.raw = Some(answered.to_string());
        self.make(what)
    }
}

impl Severity {
    /// 「[Fable 5.2] As A2UI's `ValidationResult` spells it: error, warning or info.」
    /// 「[Fable 5.2] A2UI has no panic, and a panic is an error there.」
    #[must_use]
    pub fn a2ui(self) -> &'static str {
        match self {
            Self::Warn => "warning",
            Self::Info => "info",
            Self::Error | Self::Panic => "error",
        }
    }

    /// 「[Fable 5.2] Reads A2UI's spelling. A label outside its three is not one.」
    #[must_use]
    pub fn from_a2ui(label: &str) -> Option<Self> {
        match label {
            "error" => Some(Self::Error),
            "warning" => Some(Self::Warn),
            "info" => Some(Self::Info),
            _ => None,
        }
    }
}

// "Stringly-typed envelopes. A failure crossing a layer boundary must be the `Error` type, not a free-form string."
/// 「[Fable 5.2] What a program reads of an Error: a reason, and the domain whose」
/// 「[Fable 5.2] vocabulary the reason is a word of. A2A's `TASK_NOT_FOUND` is a word of」
/// 「[Fable 5.2] `a2a-protocol.org`; a node's own refusal is a word of that node's.」
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Code {
    pub domain: String,
    pub reason: String,
}

impl Code {
    /// 「[Opus 5.5] The code of an Error a person gets past by reloading the page.」
    #[must_use]
    pub fn reload() -> Self {
        Self::new("laye", "RELOAD_REQUIRED")
    }

    pub fn new(domain: impl Into<String>, reason: impl Into<String>) -> Self {
        Self {
            domain: domain.into(),
            reason: reason.into(),
        }
    }
}

/// 「[Fable 5.2] Whose word an A2UI error's code is.」
pub const A2UI_DOMAIN: &str = "a2ui.org";
/// 「[Fable 5.2] Whose word an A2A reason is.」
pub const A2A_DOMAIN: &str = "a2a-protocol.org";
/// 「[Fable 5.2] The A2A detail that names the reason and its domain.」
pub const A2A_ERROR_INFO: &str = "type.googleapis.com/google.rpc.ErrorInfo";
/// 「[Fable 5.2] The A2A detail an Error rides in, whole, under [`SACRED_ERROR_DETAIL`].」
pub const A2A_STRUCT: &str = "type.googleapis.com/google.protobuf.Struct";
pub const SACRED_ERROR_DETAIL: &str = "sacredError";

// "that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"
// "would rather have that relationship be explicit"
/// 「[Fable 5.2] A2A's error as it is told to a client」
/// 「[Fable 5.2] (<https://a2a-protocol.org/latest/specification/#332-error-handling>): a」
/// 「[Fable 5.2] human-readable message, and typed details, each naming its `@type`.」
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct A2aError {
    #[serde(default)]
    pub message: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub details: Vec<serde_json::Map<String, serde_json::Value>>,
}

impl Error {
    /// 「[Fable 5.2] The Error as A2A's error: its title as the message, its code as」
    /// 「[Fable 5.2] the `ErrorInfo` detail, and the Error itself, whole, as a `Struct`」
    /// 「[Fable 5.2] detail. A2A names a reason for every error, and an Error made」
    /// 「[Fable 5.2] without a code is not given one.」
    ///
    /// # Errors
    ///
    /// When the Error has no code, or does not serialize.
    pub fn as_a2a(&self) -> Result<A2aError, String> {
        let Some(code) = self.w.code.as_ref() else {
            return Err(format!(
                "{:?} has no code, and A2A's error names a reason",
                self.w.title
            ));
        };
        let whole = serde_json::to_value(self).map_err(|e| e.to_string())?;
        let mut info = serde_json::Map::new();
        info.insert("@type".into(), A2A_ERROR_INFO.into());
        info.insert("reason".into(), code.reason.clone().into());
        info.insert("domain".into(), code.domain.clone().into());
        let mut carried = serde_json::Map::new();
        carried.insert("@type".into(), A2A_STRUCT.into());
        carried.insert(SACRED_ERROR_DETAIL.into(), whole);
        Ok(A2aError {
            message: self.w.title.clone(),
            details: vec![info, carried],
        })
    }
}

impl Origin {
    /// 「[Fable 5.2] The A2A error `asked` answered with. An Error inside its details」
    /// 「[Fable 5.2] comes back as it was made. Without one, the message and the」
    /// 「[Fable 5.2] `ErrorInfo`'s reason and domain are the other agent's; A2A's error has」
    /// 「[Fable 5.2] no id, time, place or severity, so those are this layer's: the why」
    /// 「[Fable 5.2] says it came as an A2A error, and it is kept whole as the raw. An」
    /// 「[Fable 5.2] answer that is not an A2A error is this layer's finding.」
    #[track_caller]
    pub fn receive_a2a(&self, asked: &str, answered: &str) -> Error {
        let not_one = match serde_json::from_str::<A2aError>(answered) {
            Err(e) => e.to_string(),
            Ok(said) => 'read: {
                let mut info = None;
                for detail in &said.details {
                    let kind = detail.get("@type").and_then(|t| t.as_str());
                    if let (Some(A2A_STRUCT), Some(inside)) =
                        (kind, detail.get(SACRED_ERROR_DETAIL))
                    {
                        match serde_json::from_value::<Error>(inside.clone()) {
                            Ok(made) => return made,
                            Err(e) => {
                                break 'read format!("the Error in its details is not one: {e}")
                            }
                        }
                    }
                    if kind == Some(A2A_ERROR_INFO) {
                        info = Some(detail);
                    }
                }
                let word = |field: &str| {
                    info.and_then(|i| i.get(field))
                        .and_then(|v| v.as_str())
                        .unwrap_or_default()
                        .to_string()
                };
                let (reason, domain) = (word("reason"), word("domain"));
                if said.message.is_empty() {
                    "it has no message".to_string()
                } else if info.is_none() {
                    "its details name no reason".to_string()
                } else if reason.is_empty() {
                    "its ErrorInfo has no reason".to_string()
                } else if domain.is_empty() {
                    "its ErrorInfo names no domain".to_string()
                } else {
                    let mut what = What::new(
                        Severity::Error,
                        asked,
                        said.message,
                        format!("{asked} said so as an A2A error"),
                    );
                    what.code = Some(Code { domain, reason });
                    what.raw = Some(answered.to_string());
                    return self.make(what);
                }
            }
        };
        let mut what = What::new(
            Severity::Error,
            asked,
            format!("{asked} did not answer with an A2A error"),
            not_one,
        );
        what.raw = Some(answered.to_string());
        self.make(what)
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
        let mut hopped = serde_json::to_value(received.clone().pass("q carried it to kapteyn")).unwrap();
        assert_eq!(hopped["passed"][0]["message"], "q carried it to kapteyn");
        hopped.as_object_mut().unwrap().remove("passed");
        assert_eq!(hopped, serde_json::to_value(&received).unwrap(), "a hop changed more than what it passed");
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

    // "sacred needs to cohere with A2UI idea of presenting an error to the user"
    #[test]
    fn an_error_is_written_as_a2uis_error() {
        let mut what = What::new(
            Severity::Error,
            "user_profile_card",
            "Expected stringOrPath, got integer",
            "",
        );
        what.code = Some(Code::new(A2UI_DOMAIN, "VALIDATION_FAILED"));
        what.path = Some("/components/0/text".into());
        let said = HERE.make(what).as_a2ui().unwrap();
        // The spec's own example, "Standard validation error format".
        assert_eq!(
            json!({ "error": said }),
            json!({"error": {"code": "VALIDATION_FAILED", "surfaceId": "user_profile_card", "path": "/components/0/text", "message": "Expected stringOrPath, got integer"}})
        );
    }

    #[test]
    fn an_error_with_no_code_is_not_written_as_a2ui() {
        let refused = HERE
            .make(What::new(Severity::Error, "s", "the store is gone", ""))
            .as_a2ui();
        assert!(refused.unwrap_err().contains("the store is gone"));
    }

    #[test]
    fn an_a2ui_error_is_received() {
        // The spec's own example, "error (Function Invocation Error)".
        let answered = r#"{"version":"1.0","error":{"code":"INVALID_FUNCTION_CALL","message":"Malformed callRendererFunction payload.","functionCallId":"delete_file_call_9"}}"#;
        let received = HERE.receive_a2ui("the renderer", answered);
        assert_eq!(
            received.code(),
            Some(&Code::new("a2ui.org", "INVALID_FUNCTION_CALL"))
        );
        assert_eq!(received.title(), "Malformed callRendererFunction payload.");
        assert_eq!(received.ffi_call(), Some("delete_file_call_9"));
        assert_eq!(received.why(), "the renderer said so as an A2UI error");
        assert_eq!(received.raw(), Some(answered));
        assert_eq!(received.source(), Some("here"));
        let back = received.as_a2ui().unwrap();
        assert_eq!(back.function_call_id.as_deref(), Some("delete_file_call_9"));
        assert_eq!(back.surface_id, None, "what came is not what goes back");
    }

    #[test]
    fn what_is_no_a2ui_error_is_this_layers_finding() {
        for answered in [
            r#"{"version":"1.0","action":{}}"#,
            r#"{"error":{"message":"m"}}"#,
            r#"{"error":{"code":"VALIDATION_FAILED","message":""}}"#,
            r#"{"error":{"code":"c","message":"m","surfaceId":"s","functionCallId":"f"}}"#,
            "<html>",
            r#"{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}"#,
        ] {
            let received = HERE.receive_a2ui("the renderer", answered);
            assert_eq!(
                received.title(),
                "the renderer did not answer with an A2UI error"
            );
            assert_eq!(received.raw(), Some(answered));
            assert!(!received.why().is_empty());
        }
    }

    #[test]
    fn severity_in_a2uis_spelling() {
        assert_eq!(Severity::Warn.a2ui(), "warning");
        assert_eq!(Severity::Panic.a2ui(), "error");
        for label in ["error", "warning", "info"] {
            assert_eq!(Severity::from_a2ui(label).unwrap().a2ui(), label);
        }
        assert_eq!(Severity::from_a2ui("warn"), None);
    }

    // "would rather have that relationship be explicit"
    #[test]
    fn an_error_crosses_a2a_whole() {
        let mut what = What::new(
            Severity::Warn,
            "reach:grant",
            "the line was refused",
            "the vault is ROOT's in the compiled table",
        );
        what.code = Some(Code::new("qntx", "not_allowed"));
        what.path = Some("/path".into());
        let made = HERE.make(what).pass("q carried it to kapteyn");

        let said = made.as_a2a().unwrap();
        assert_eq!(said.message, "the line was refused");
        assert_eq!(
            Value::Object(said.details[0].clone()),
            json!({"@type": A2A_ERROR_INFO, "reason": "not_allowed", "domain": "qntx"})
        );
        let received = HERE.receive_a2a("kapteyn", &serde_json::to_string(&said).unwrap());
        assert_eq!(received, made, "what was received is not what was made");
    }

    #[test]
    fn an_error_with_no_code_is_not_written_as_a2a() {
        let refused = HERE
            .make(What::new(Severity::Error, "s", "the store is gone", ""))
            .as_a2a();
        assert!(refused.unwrap_err().contains("the store is gone"));
    }

    #[test]
    fn an_a2a_error_is_received() {
        // The reason and domain as a2a-go writes them (errordetails, ErrorInfo).
        let answered = r#"{"message":"task not found","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","domain":"a2a-protocol.org","reason":"TASK_NOT_FOUND"}]}"#;
        let received = HERE.receive_a2a("the agent at kapteyn", answered);
        assert_eq!(
            received.code(),
            Some(&Code::new(A2A_DOMAIN, "TASK_NOT_FOUND"))
        );
        assert_eq!(received.title(), "task not found");
        assert_eq!(
            received.why(),
            "the agent at kapteyn said so as an A2A error"
        );
        assert_eq!(received.raw(), Some(answered));
        assert_eq!(received.source(), Some("here"));
    }

    #[test]
    fn what_is_no_a2a_error_is_this_layers_finding() {
        for answered in [
            r#"{"details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","domain":"a2a-protocol.org","reason":"TASK_NOT_FOUND"}]}"#,
            r#"{"message":"task not found"}"#,
            r#"{"message":"m","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"TASK_NOT_FOUND"}]}"#,
            r#"{"message":"m","details":[{"@type":"type.googleapis.com/google.protobuf.Struct","sacredError":{"id":"x"}}]}"#,
            "<html>",
        ] {
            let received = HERE.receive_a2a("the agent", answered);
            assert_eq!(
                received.title(),
                "the agent did not answer with an A2A error"
            );
            assert_eq!(received.raw(), Some(answered));
            assert!(!received.why().is_empty());
        }
    }

    #[test]
    fn a_code_that_is_half_a_code_is_not_the_shape() {
        for code in [
            r#""not_allowed""#,
            r#"{"reason":"not_allowed"}"#,
            r#"{"domain":"qntx","reason":""}"#,
        ] {
            let answered = format!(
                r#"{{"id":"x","severity":"warn","context":{{"surface":"s"}},"title":"t","why":"","at":"1","code":{code}}}"#
            );
            assert_eq!(
                HERE.receive("peer", &answered).title(),
                "peer did not answer with an Error",
                "{code}"
            );
        }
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
