//! "so what if that dsn is our own node, and it forwards?"
//! "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
//! "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
//!
//! 「[Opus 5.5] An envelope that carries an error goes to the node first, on a thread of its own. When the」
//! 「[Opus 5.5] node does not take it, it is held and the node asked again; Sentry's own transport gets it」
//! 「[Opus 5.5] once the node has not taken it within the hold, or on a flush. Every other envelope goes to」
//! 「[Opus 5.5] Sentry as it did.」

use std::collections::VecDeque;
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use sentry::{Envelope, Transport, TransportFactory, TransportOptions};

use crate::report::Holding;

/// 「[Opus 5.5] How many envelopes may be held for the node. Past it, Sentry is next.」
const WAITING: usize = 64;

/// 「[Opus 5.5] How long one hand-over waits for the node to answer.」
const WAITED: Duration = Duration::from_secs(5);

/// 「[Opus 5.5] Makes the transport that sends errors to `node` first, and to what `sentry` makes after.」
pub(crate) struct NodeFirst {
    pub(crate) node: sentry::types::Dsn,
    pub(crate) sentry: Arc<dyn TransportFactory>,
    pub(crate) holding: Holding,
}

impl TransportFactory for NodeFirst {
    fn create_transport_with_options(&self, options: TransportOptions) -> Arc<dyn Transport> {
        let sentry = self.sentry.create_transport_with_options(options);
        Arc::new(ToNode::start(&self.node, sentry, self.holding))
    }
}

struct Held {
    envelope: Envelope,
    since: Instant,
}

/// 「[Opus 5.5] What waits for the node, and what the thread that asks it is told.」
#[derive(Default)]
struct State {
    held: VecDeque<Held>,
    /// 「[Opus 5.5] When the node last did not take one; none while it takes them.」
    refused: Option<Instant>,
    /// 「[Opus 5.5] One is being handed over now.」
    asking: bool,
    /// 「[Opus 5.5] A flush asked for: the node is asked once more, and what it does not take goes to Sentry.」
    release: bool,
    life: Life,
}

/// 「[Opus 5.5] Whether more is taken, and whether the thread that asks the node is still there to wait for.」
#[derive(Default, PartialEq, Eq)]
enum Life {
    #[default]
    Open,
    Closed,
    /// 「[Opus 5.5] The thread that asks the node has ended: nothing waits for it.」
    Ended,
}

type Shared = Arc<(Mutex<State>, Condvar)>;

fn lock(shared: &Shared) -> MutexGuard<'_, State> {
    shared.0.lock().unwrap_or_else(PoisonError::into_inner)
}

struct ToNode {
    shared: Shared,
    sentry: Arc<dyn Transport>,
}

impl ToNode {
    fn start(node: &sentry::types::Dsn, sentry: Arc<dyn Transport>, holding: Holding) -> Self {
        let shared: Shared = Arc::new((Mutex::new(State::default()), Condvar::new()));
        let at = node.envelope_api_url().to_string();
        let auth = format!(
            "Sentry sentry_version=7, sentry_client=sacred-error, sentry_key={}",
            node.public_key()
        );
        let (to_sentry, state) = (sentry.clone(), shared.clone());
        std::thread::spawn(move || {
            // 「[Opus 5.5] Made on this thread: a blocking client is not made inside an async runtime, where a binary starts reporting.」
            let client = reqwest::blocking::Client::builder()
                .timeout(WAITED)
                .build()
                .ok();
            let taken = |envelope: &Envelope| {
                let mut whole = Vec::new();
                envelope.to_writer(&mut whole).is_ok()
                    && client.as_ref().is_some_and(|client| {
                        client
                            .post(&at)
                            .header("Content-Type", "application/x-sentry-envelope")
                            .header("X-Sentry-Auth", &auth)
                            .body(whole)
                            .send()
                            .is_ok_and(|answer| answer.status().is_success())
                    })
            };
            asks(&state, &taken, to_sentry.as_ref(), holding);
            lock(&state).life = Life::Ended;
            state.1.notify_all();
        });
        ToNode { shared, sentry }
    }

    /// 「[Opus 5.5] Waits until nothing is held or being handed over and the flush is done, or the timeout.」
    /// 「[Opus 5.5] True: nothing is. A flush left undone would send the next error to Sentry unheld.」
    fn settled(&self, timeout: Duration) -> bool {
        let until = Instant::now() + timeout;
        let mut state = lock(&self.shared);
        while state.life != Life::Ended && (!state.held.is_empty() || state.asking || state.release)
        {
            let left = until.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return false;
            }
            state = self
                .shared
                .1
                .wait_timeout(state, left)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
        true
    }

    fn released(&self, timeout: Duration, close: bool) -> bool {
        {
            let mut state = lock(&self.shared);
            state.release = true;
            if close && state.life == Life::Open {
                state.life = Life::Closed;
            }
            // 「[Opus 5.5] Asked once more, even of a node that refused: it may be back before its retry.」
            state.refused = None;
        }
        self.shared.1.notify_all();
        self.settled(timeout)
    }
}

/// 「[Opus 5.5] The thread that asks the node: oldest first, again every `retry` while it does not take」
/// 「[Opus 5.5] them, and to Sentry what has waited `hold`, or everything on a flush.」
fn asks(
    shared: &Shared,
    taken: &dyn Fn(&Envelope) -> bool,
    sentry: &dyn Transport,
    holding: Holding,
) {
    let mut state = lock(shared);
    loop {
        // 「[Opus 5.5] A flush asks the node first: once it does not take one, what is held is sent to Sentry」
        // 「[Opus 5.5] at once.」
        if state.release && (state.refused.is_some() || state.held.is_empty()) {
            while let Some(held) = state.held.pop_front() {
                sentry.send_envelope(held.envelope);
            }
            state.release = false;
            shared.1.notify_all();
        }
        if state.life != Life::Open && state.held.is_empty() {
            return;
        }
        // 「[Opus 5.5] Only what the node refused waits out the hold: one not yet asked is asked first. A refusal」
        // 「[Opus 5.5] counts for what was held when it came, not for what came after it.」
        while state.held.front().is_some_and(|held| {
            state.refused.is_some_and(|refused| refused >= held.since)
                && held.since.elapsed() >= holding.hold
        }) {
            if let Some(held) = state.held.pop_front() {
                sentry.send_envelope(held.envelope);
            }
            shared.1.notify_all();
        }
        let due = state
            .refused
            .is_none_or(|refused| refused.elapsed() >= holding.retry);
        if due && !state.held.is_empty() {
            let Some(held) = state.held.pop_front() else {
                continue;
            };
            state.asking = true;
            drop(state);
            let took = taken(&held.envelope);
            state = lock(shared);
            state.asking = false;
            if took {
                state.refused = None;
            } else if holding.hold.is_zero() {
                sentry.send_envelope(held.envelope);
            } else {
                state.refused = Some(Instant::now());
                state.held.push_front(held);
            }
            shared.1.notify_all();
            continue;
        }
        let wait = match (state.refused, state.held.front()) {
            (_, None) => Duration::from_hours(1),
            (None, Some(_)) => Duration::ZERO,
            (Some(refused), Some(held)) => {
                let retry = holding.retry.saturating_sub(refused.elapsed());
                if refused >= held.since {
                    retry.min(holding.hold.saturating_sub(held.since.elapsed()))
                } else {
                    retry
                }
            }
        };
        state = shared
            .1
            .wait_timeout(state, wait)
            .unwrap_or_else(PoisonError::into_inner)
            .0;
    }
}

impl Transport for ToNode {
    fn send_envelope(&self, envelope: Envelope) {
        if envelope.event().is_none() {
            self.sentry.send_envelope(envelope);
            return;
        }
        let mut state = lock(&self.shared);
        if state.held.len() >= WAITING || state.life != Life::Open {
            drop(state);
            self.sentry.send_envelope(envelope);
            return;
        }
        state.held.push_back(Held {
            envelope,
            since: Instant::now(),
        });
        drop(state);
        self.shared.1.notify_all();
    }

    // 「[Opus 5.5] A flush comes before the process may end: the node is asked once more, and Sentry gets what it does not take.」
    fn flush(&self, timeout: Duration) -> bool {
        let started = Instant::now();
        let settled = self.released(timeout, false);
        settled && self.sentry.flush(timeout.saturating_sub(started.elapsed()))
    }

    fn shutdown(&self, timeout: Duration) -> bool {
        let started = Instant::now();
        let settled = self.released(timeout, true);
        settled
            && self
                .sentry
                .shutdown(timeout.saturating_sub(started.elapsed()))
    }
}
