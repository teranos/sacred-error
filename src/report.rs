//! 「[Opus 5.5] A binary's errors leave here and nowhere else: the DSN is handed to [`report`], the」
//! 「[Opus 5.5] client is made here, and the binary holds neither. Its log lines, metrics and traces」
//! 「[Opus 5.5] leave on the same client.」

use std::sync::Arc;
use std::time::Duration;

/// 「[Opus 5.5] What a binary measures and traces with, on the client made here.」
pub use sentry;

use crate::{Error, Severity};

/// 「[Opus 5.5] How a binary reports. An empty `dsn` reports nothing.」
#[derive(Default)]
pub struct Reporting {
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
}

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
    if r.dsn.trim().is_empty() {
        return Ok(Reporter(None));
    }
    if !(0.0..=1.0).contains(&r.traces) {
        return Err(format!("{} is no share of traces, 0 to 1", r.traces));
    }
    let dsn: sentry::types::Dsn = r.dsn.trim().parse().map_err(|e| format!("not a DSN: {e}"))?;
    let mut options = sentry::ClientOptions::default();
    options.release = r.release.map(Into::into);
    options.environment = r.environment.map(Into::into);
    options.server_name = r.server_name.map(Into::into);
    options.attach_stacktrace = r.attach_stacktrace;
    options.send_default_pii = r.send_default_pii;
    options.transport = r.transport;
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
    Ok(Reporter(Some((client, guard))))
}

/// 「[Opus 5.5] Reports the Error a person was shown, whole.」
pub fn shown(error: &Error) {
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
    event.tags.insert("surface".into(), error.context().surface.clone());
    event.tags.insert("sacred.shown".into(), "true".into());
    // 「[Opus 5.5] What it is does not fail to be JSON; were it to, the reason is said in its place.」
    let whole = serde_json::to_value(error).unwrap_or_else(|e| serde_json::Value::String(e.to_string()));
    event.extra.insert("sacred_error".into(), whole);
    sentry::capture_event(event);
}

/// 「[Opus 5.5] Reports a failure that is not yet an Error.」
pub fn failed<E: std::error::Error + ?Sized>(what: &E) {
    sentry::capture_error(what);
}

/// 「[Opus 5.5] Sends what is waiting and closes. False: it did not all leave in time.」
#[must_use]
pub fn close(within: Duration) -> bool {
    sentry::Hub::current().client().is_none_or(|client| client.close(Some(within)))
}

#[cfg(test)]
mod tests {
    use super::{Reporting, failed, report, shown};
    use crate::{Origin, Severity, What};
    use std::sync::{Arc, Mutex};

    #[derive(Default)]
    struct Held(Mutex<Vec<String>>);
    impl sentry::Transport for Held {
        fn send_envelope(&self, envelope: sentry::Envelope) {
            let mut whole = Vec::new();
            envelope.to_writer(&mut whole).expect("an envelope is written to memory");
            self.0.lock().expect("held").push(String::from_utf8_lossy(&whole).into_owned());
        }
    }

    static HERE: Origin = Origin::new("binary", String::new);

    #[test]
    fn no_dsn_starts_nothing_and_a_bad_one_is_said() {
        assert!(report(Reporting::default()).is_ok_and(|r| r.client().is_none()));
        assert!(report(Reporting { dsn: "no dsn".into(), ..Reporting::default() }).is_err());
    }

    #[test]
    fn an_error_leaves_whole_and_so_does_a_failure_that_is_not_yet_one() {
        let held = Arc::new(Held::default());
        let dsn = ["https://key", "sentry.invalid/1"].join("\u{40}");
        let open = report(Reporting { dsn, transport: Some(Arc::new(held.clone())), ..Reporting::default() }).expect("it starts");
        let error = HERE.make(What::new(Severity::Error, "vault", "the notes were not read", "the node is gone"));
        assert!(std::thread::scope(|on| on.spawn(|| open.client().is_some()).join().expect("joined")));
        shown(&error);
        failed(&std::io::Error::other("it broke"));
        let all = held.0.lock().expect("held").join("\n");
        for said in ["the notes were not read", "the node is gone", error.id(), "it broke"] {
            assert!(all.contains(said), "{said} did not leave: {all}");
        }
    }
}
