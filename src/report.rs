//! 「[Opus 5.5] A binary's errors leave here and nowhere else: the DSN is handed to [`report`], the」
//! 「[Opus 5.5] client is made here, and the binary holds neither. Its log lines, metrics and traces」
//! 「[Opus 5.5] leave on the same client.」

use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

/// 「[Opus 5.5] What a binary measures and traces with, on the client made here.」
pub use sentry;

use crate::{Error, Severity};

/// 「[Opus 5.5] How a binary reports. An empty `dsn` reports nothing.」
#[derive(Default)]
pub struct Reporting {
    /// "so what if that dsn is our own node, and it forwards?"
    /// 「[Opus 5.5] The node that keeps every error. Errors go there first, and to `dsn` when the node does」
    /// 「[Opus 5.5] not take them. With no `dsn`, the node alone.」
    pub node: String,
    pub dsn: String,
    pub release: Option<String>,
    pub environment: Option<String>,
    pub server_name: Option<String>,
    pub attach_stacktrace: bool,
    pub send_default_pii: bool,
    pub logs: bool,
    /// 「[Opus 5.5] The share of traces that leave, 0 to 1.」
    pub traces: f32,
    /// 「[Opus 5.5] Takes the place of sending, for a test.」
    pub transport: Option<Arc<dyn sentry::TransportFactory>>,
    /// 「[Opus 5.5] How an error the node did not take waits for it: [`RESTART`] when none is given.」
    pub holding: Option<Holding>,
    /// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
    /// 「[Opus 5.5] The file what the node did not take is kept in, with when it happened, so a process that ends」
    /// 「[Opus 5.5] does not end it: the next to start with this file goes on with it. With one, a flush or close」
    /// 「[Opus 5.5] asks the node once more and keeps what it refuses; Sentry gets an error only once it has」
    /// 「[Opus 5.5] waited the hold. With none, a flush or close sends Sentry what the node refuses.」
    pub keep_in: Option<std::path::PathBuf>,
}

// "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
/// 「[Opus 5.5] How an error the node did not take is held: the node is asked again every `retry`, and」
/// 「[Opus 5.5] Sentry gets it once the node has not taken it for `hold`. A `hold` of zero sends it to」
/// 「[Opus 5.5] Sentry at once.」
#[derive(Clone, Copy, Debug)]
pub struct Holding {
    pub retry: Duration,
    pub hold: Duration,
}

/// 「[Opus 5.5] On 2026-12-11 the node restarted five times between 13:09 and 14:54, about 2 minutes the」
/// 「[Opus 5.5] longest, and each restart sent 28 to 96 errors to Sentry in 5 minutes. A restart is waited」
/// 「[Opus 5.5] out: the node is asked again every 15 seconds, for 5 minutes.」
pub const RESTART: Holding = Holding {
    retry: Duration::from_secs(15),
    hold: Duration::from_mins(5),
};

/// 「[Opus 5.5] Keeps the client open; dropped, what is waiting is sent and it closes.」
pub struct Reporter(Option<(Arc<sentry::Client>, sentry::ClientInitGuard)>);

impl Reporter {
    /// 「[Opus 5.5] The client, whichever thread asks, to bind to another thread's hub.」
    #[must_use]
    pub fn client(&self) -> Option<Arc<sentry::Client>> {
        self.0.as_ref().map(|(client, _)| client.clone())
    }
}

/// 「[Opus 5.5] Starts the client, or says why a DSN is not one.」
#[allow(clippy::missing_errors_doc)]
pub fn report(r: Reporting) -> Result<Reporter, String> {
    let node = r.node.trim();
    let sentry = r.dsn.trim();
    if node.is_empty() && sentry.is_empty() {
        // 「[Opus 5.6] With nowhere to send them, the log is who keeps them.」
        crate::kept_by(crate::says);
        return Ok(Reporter(None));
    }
    if !(0.0..=1.0).contains(&r.traces) {
        return Err(format!("{} is no share of traces, 0 to 1", r.traces));
    }
    let dsn: sentry::types::Dsn = if sentry.is_empty() { node } else { sentry }
        .parse()
        .map_err(|e| format!("not a DSN: {e}"))?;
    let mut options = sentry::ClientOptions::default();
    options.release = r.release.map(Into::into);
    options.environment = r.environment.map(Into::into);
    options.server_name = r.server_name.map(Into::into);
    options.attach_stacktrace = r.attach_stacktrace;
    options.send_default_pii = r.send_default_pii;
    options.transport = r.transport;
    // 「[Opus 5.6] With no `dsn` what the node does not take is held for the node all the same, and goes nowhere else.」
    if !node.is_empty() && (!sentry.is_empty() || options.transport.is_none()) {
        let mut holding = r.holding.unwrap_or(RESTART);
        if sentry.is_empty() {
            holding.hold = Duration::MAX;
        }
        let node: sentry::types::Dsn = node
            .parse()
            .map_err(|e| format!("the node is not a DSN: {e}"))?;
        let sentry: Arc<dyn sentry::TransportFactory> = options
            .transport
            .take()
            .unwrap_or_else(|| Arc::new(sentry::transports::DefaultTransportFactory));
        options.transport = Some(Arc::new(crate::node::NodeFirst {
            node,
            sentry,
            holding,
            keep_in: r.keep_in,
        }));
    }
    // 「[Opus 5.5] Deprecated in name only: the tracing integration still reads it.」
    #[allow(deprecated)]
    {
        options.enable_logs = r.logs;
    }
    if r.traces > 0.0 {
        options = options.traces_sample_rate(r.traces);
    }
    let guard = sentry::init((dsn, options));
    let Some(client) = sentry::Hub::current().client() else {
        return Err("the client did not start".to_string());
    };
    *CLIENT.lock().unwrap_or_else(PoisonError::into_inner) = Some(client.clone());
    crate::kept_by(says_and_sends);
    Ok(Reporter(Some((client, guard))))
}

/// 「[Opus 5.5] Reports the Error a person was shown, whole.」
/// 「[Opus 5.6] Now, and not as the last of it goes: one that left does not leave again. Shown before anything」
/// 「[Opus 5.6] reports, it waits for what will.」
pub fn shown(error: &Error) {
    error.tell();
}

/// "why dont they all just have error routing set?"
/// 「[Opus 5.6] Each Error that leaves is in the log of its program too, whole. Nothing turns that on.」
fn says_and_sends(error: &Error) {
    crate::says(error);
    send(error);
}

fn send(error: &Error) {
    let mut event = sentry::protocol::Event {
        message: Some(error.title().to_string()),
        level: match error.severity() {
            Severity::Info => sentry::Level::Info,
            Severity::Warn => sentry::Level::Warning,
            Severity::Error => sentry::Level::Error,
            Severity::Panic => sentry::Level::Fatal,
        },
        ..Default::default()
    };
    event.tags.insert("error_id".into(), error.id().into());
    event
        .tags
        .insert("surface".into(), error.context().surface.clone());
    event.tags.insert("sacred.shown".into(), "true".into());
    // 「[Opus 5.5] What it is does not fail to be JSON; were it to, the reason is said in its place.」
    let whole =
        serde_json::to_value(error).unwrap_or_else(|e| serde_json::Value::String(e.to_string()));
    event.extra.insert("sacred_error".into(), whole);
    // 「[Opus 5.6] An Error is let go of on any thread, and a thread's hub has the client there was as it began.」
    let hub = sentry::Hub::new_from_top(sentry::Hub::current());
    hub.bind_client(CLIENT.lock().unwrap_or_else(PoisonError::into_inner).clone());
    hub.capture_event(event);
}

/// 「[Opus 5.6] The client the last `report` started.」
static CLIENT: Mutex<Option<Arc<sentry::Client>>> = Mutex::new(None);

/// 「[Opus 5.5] Reports a failure that is not yet an Error.」
pub fn failed<E: std::error::Error + ?Sized>(what: &E) {
    sentry::capture_error(what);
}

/// 「[Opus 5.5] Sends what is waiting and closes. False: it did not all leave in time.」
#[must_use]
pub fn close(within: Duration) -> bool {
    sentry::Hub::current()
        .client()
        .is_none_or(|client| client.close(Some(within)))
}
