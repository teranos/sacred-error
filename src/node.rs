//! "so what if that dsn is our own node, and it forwards?"
//! "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
//!
//! 「[Opus 5.5] An envelope that carries an error goes to the node first, on a thread of its own, and to」
//! 「[Opus 5.5] Sentry's own transport when the node does not take it. Every other envelope goes to Sentry as」
//! 「[Opus 5.5] it did.」

use std::sync::mpsc::{sync_channel, SyncSender, TrySendError};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use sentry::{Envelope, Transport, TransportFactory, TransportOptions};

/// 「[Opus 5.5] How many envelopes may wait for the node. Past it the node is not keeping up, and Sentry is next.」
const WAITING: usize = 64;

/// 「[Opus 5.5] How long one hand-over waits for the node to answer.」
const WAITED: Duration = Duration::from_secs(5);

/// 「[Opus 5.5] Makes the transport that sends errors to `node` first, and to what `sentry` makes after.」
pub(crate) struct NodeFirst {
    pub(crate) node: sentry::types::Dsn,
    pub(crate) sentry: Arc<dyn TransportFactory>,
}

impl TransportFactory for NodeFirst {
    fn create_transport_with_options(&self, options: TransportOptions) -> Arc<dyn Transport> {
        let sentry = self.sentry.create_transport_with_options(options);
        Arc::new(ToNode::start(&self.node, sentry))
    }
}

/// 「[Opus 5.5] How many hand-overs are under way, so a flush waits for them.」
type Pending = Arc<(Mutex<usize>, Condvar)>;

struct ToNode {
    waiting: SyncSender<Envelope>,
    pending: Pending,
    sentry: Arc<dyn Transport>,
}

impl ToNode {
    fn start(node: &sentry::types::Dsn, sentry: Arc<dyn Transport>) -> Self {
        let (waiting, taken) = sync_channel::<Envelope>(WAITING);
        let pending: Pending = Arc::new((Mutex::new(0), Condvar::new()));
        let at = node.envelope_api_url().to_string();
        let auth = format!(
            "Sentry sentry_version=7, sentry_client=sacred-error, sentry_key={}",
            node.public_key()
        );
        let (to_sentry, done) = (sentry.clone(), pending.clone());
        std::thread::spawn(move || {
            // 「[Opus 5.5] Made on this thread: a blocking client is not made inside an async runtime, where a binary starts reporting.」
            let client = reqwest::blocking::Client::builder()
                .timeout(WAITED)
                .build()
                .ok();
            for envelope in taken {
                let mut whole = Vec::new();
                let took = envelope.to_writer(&mut whole).is_ok()
                    && client.as_ref().is_some_and(|client| {
                        client
                            .post(&at)
                            .header("Content-Type", "application/x-sentry-envelope")
                            .header("X-Sentry-Auth", &auth)
                            .body(whole)
                            .send()
                            .is_ok_and(|answer| answer.status().is_success())
                    });
                if !took {
                    to_sentry.send_envelope(envelope);
                }
                let (count, changed) = &*done;
                let mut count = count
                    .lock()
                    .unwrap_or_else(std::sync::PoisonError::into_inner);
                *count -= 1;
                changed.notify_all();
            }
        });
        ToNode {
            waiting,
            pending,
            sentry,
        }
    }

    /// 「[Opus 5.5] Waits until no hand-over is under way, or the timeout. True: none is.」
    fn settled(&self, timeout: Duration) -> bool {
        let until = Instant::now() + timeout;
        let (count, changed) = &*self.pending;
        let mut count = count
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        while *count > 0 {
            let left = until.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return false;
            }
            count = changed
                .wait_timeout(count, left)
                .unwrap_or_else(std::sync::PoisonError::into_inner)
                .0;
        }
        true
    }
}

impl Transport for ToNode {
    fn send_envelope(&self, envelope: Envelope) {
        if envelope.event().is_none() {
            self.sentry.send_envelope(envelope);
            return;
        }
        let (count, _) = &*self.pending;
        *count
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) += 1;
        if let Err(TrySendError::Full(envelope) | TrySendError::Disconnected(envelope)) =
            self.waiting.try_send(envelope)
        {
            *count
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner) -= 1;
            self.sentry.send_envelope(envelope);
        }
    }

    fn flush(&self, timeout: Duration) -> bool {
        let started = Instant::now();
        let settled = self.settled(timeout);
        settled && self.sentry.flush(timeout.saturating_sub(started.elapsed()))
    }

    fn shutdown(&self, timeout: Duration) -> bool {
        let started = Instant::now();
        let settled = self.settled(timeout);
        settled
            && self
                .sentry
                .shutdown(timeout.saturating_sub(started.elapsed()))
    }
}
