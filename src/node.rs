//! "so what if that dsn is our own node, and it forwards?"
//! "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
//! "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
//!
//! 「[Opus 5.5] An envelope that carries an error goes to the node first, on a thread of its own. When the」
//! 「[Opus 5.5] node does not take it, it is held and the node asked again; Sentry's own transport gets it」
//! 「[Opus 5.5] once the node has not taken it within the hold, or on a flush. Every other envelope goes to」
//! 「[Opus 5.5] Sentry as it did.」

use std::collections::VecDeque;
use std::path::PathBuf;
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant, SystemTime};

use sentry::{Envelope, Transport, TransportFactory, TransportOptions};

use crate::report::Holding;

/// 「[Opus 5.5] How many envelopes may be held for the node. Past it, Sentry is next.」
const WAITING: usize = 1024;

/// 「[Opus 5.5] How long one hand-over waits for the node to answer.」
const WAITED: Duration = Duration::from_secs(5);

/// 「[Opus 5.5] Makes the transport that sends errors to `node` first, and to what `sentry` makes after.」
pub(crate) struct NodeFirst {
    pub(crate) node: sentry::types::Dsn,
    pub(crate) sentry: Arc<dyn TransportFactory>,
    pub(crate) holding: Holding,
    pub(crate) keep_in: Option<PathBuf>,
}

impl TransportFactory for NodeFirst {
    fn create_transport_with_options(&self, options: TransportOptions) -> Arc<dyn Transport> {
        let sentry = self.sentry.create_transport_with_options(options);
        Arc::new(ToNode::start(
            &self.node,
            sentry,
            self.holding,
            self.keep_in.clone(),
        ))
    }
}

struct Held {
    envelope: Envelope,
    /// 「[Opus 5.5] The node itself refused this one: only such a one goes to Sentry by its age.」
    refused: bool,
    /// "sentry 2000 errors per month is exhausted until 11 jan btw"
    /// 「[Opus 5.6] Sentry was given it, and does not say whether it kept it: it stays held until the node has it.」
    given: bool,
    since: Instant,
    /// 「[Opus 5.5] since, as a time a later process can read.」
    at: SystemTime,
}

// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// 「[Opus 5.5] What is held, kept in a file: for each, a line of when it happened in ms since the epoch and」
// 「[Opus 5.5] the envelope's length, then the envelope as it is sent. 「[Opus 5.6] And, after its length, that」
// 「[Opus 5.6] Sentry was given it: a later process asks the node alone.」
const GIVEN: &str = " given";

fn keep(state: &mut State) {
    let Some(file) = &state.keep_in else {
        return;
    };
    state.unkept = !written(file, &state.held);
}

/// 「[Opus 5.5] Whether everything held is in file now: a write that failed, or one envelope that could not」
/// 「[Opus 5.5] be written, leaves what is held unkept.」
fn written(file: &PathBuf, held: &VecDeque<Held>) -> bool {
    if held.is_empty() {
        return std::fs::remove_file(file).is_ok() || !file.exists();
    }
    let mut kept = Vec::new();
    let mut whole_of_each = true;
    for held in held {
        let mut whole = Vec::new();
        if held.envelope.to_writer(&mut whole).is_err() {
            whole_of_each = false;
            continue;
        }
        let ms = held
            .at
            .duration_since(SystemTime::UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        kept.extend_from_slice(format!("{ms} {}{}\n", whole.len(), if held.given { GIVEN } else { "" }).as_bytes());
        kept.extend_from_slice(&whole);
    }
    if let Some(dir) = file.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    // 「[Opus 5.5] Written beside and moved over, so a process ended mid-write leaves the last whole file. The」
    // 「[Opus 5.5] name beside is the whole name and more, so it is never the file itself.」
    let mut beside = file.as_os_str().to_owned();
    beside.push(format!(".{}.writing", std::process::id()));
    let beside = PathBuf::from(beside);
    let moved = std::fs::write(&beside, kept).is_ok() && std::fs::rename(&beside, file).is_ok();
    if !moved {
        let _ = std::fs::remove_file(&beside);
    }
    moved && whole_of_each
}

/// 「[Opus 5.5] What an earlier process kept, from when it happened, oldest first.」
fn kept(file: &PathBuf) -> VecDeque<Held> {
    let mut held = VecDeque::new();
    let Ok(said) = std::fs::read(file) else {
        return held;
    };
    let mut rest = said.as_slice();
    while let Some(end) = rest.iter().position(|b| *b == b'\n') {
        let line = String::from_utf8_lossy(&rest[..end]).into_owned();
        let mut parts = line.split(' ');
        let (Some(Ok(ms)), Some(Ok(length))) = (
            parts.next().map(str::parse::<u64>),
            parts.next().map(str::parse::<usize>),
        ) else {
            break;
        };
        let given = parts.next() == Some(GIVEN.trim());
        let Some(whole) = rest.get(end + 1..end + 1 + length) else {
            break;
        };
        rest = &rest[end + 1 + length..];
        let Ok(envelope) = Envelope::from_slice(whole) else {
            continue;
        };
        let at = SystemTime::UNIX_EPOCH + Duration::from_millis(ms);
        let age = SystemTime::now().duration_since(at).unwrap_or_default();
        let since = Instant::now().checked_sub(age).unwrap_or_else(Instant::now);
        held.push_back(Held {
            envelope,
            refused: false,
            given,
            since,
            at,
        });
    }
    held
}

/// 「[Opus 5.5] What waits for the node, and what the thread that asks it is told.」
#[derive(Default)]
struct State {
    held: VecDeque<Held>,
    /// 「[Opus 5.5] When the node last did not take one; none while it takes them.」
    refused: Option<Instant>,
    /// 「[Opus 5.5] One is being handed over now.」
    asking: bool,
    /// 「[Opus 5.5] A flush asked for: the node is asked once more, and what it does not take goes to Sentry,」
    /// 「[Opus 5.5] or, with a file, stays held and kept.」
    release: bool,
    life: Life,
    keep_in: Option<PathBuf>,
    /// 「[Opus 5.5] The last write of `keep_in` did not keep all that is held: nothing past this process has it.」
    unkept: bool,
}

impl State {
    /// 「[Opus 5.5] What is held is in a file a later process loads.」
    fn kept(&self) -> bool {
        self.keep_in.is_some() && !self.unkept
    }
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

/// 「[Opus 5.6] Refused: this one, and another may be taken. Silent: none is, for now.」
#[derive(Clone, Copy, PartialEq, Eq)]
enum Took {
    Taken,
    Refused,
    Silent,
}

struct ToNode {
    shared: Shared,
    sentry: Arc<dyn Transport>,
}

impl ToNode {
    fn start(
        node: &sentry::types::Dsn,
        sentry: Arc<dyn Transport>,
        holding: Holding,
        keep_in: Option<PathBuf>,
    ) -> Self {
        let held = keep_in.as_ref().map(kept).unwrap_or_default();
        let shared: Shared = Arc::new((
            Mutex::new(State {
                held,
                keep_in,
                ..State::default()
            }),
            Condvar::new(),
        ));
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
                if envelope.to_writer(&mut whole).is_err() {
                    return Took::Refused;
                }
                let Some(client) = client.as_ref() else {
                    return Took::Silent;
                };
                let answered = client
                    .post(&at)
                    .header("Content-Type", "application/x-sentry-envelope")
                    .header("X-Sentry-Auth", &auth)
                    .body(whole)
                    .send();
                match answered.map(|answer| answer.status()) {
                    Ok(status) if status.is_success() => Took::Taken,
                    Ok(status) if status.is_client_error() && !matches!(status.as_u16(), 408 | 429) => Took::Refused,
                    _ => Took::Silent,
                }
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
        while state.life != Life::Ended
            && ((!state.kept() && !state.held.is_empty()) || state.asking || state.release)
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
    taken: &dyn Fn(&Envelope) -> Took,
    sentry: &dyn Transport,
    holding: Holding,
) {
    let mut state = lock(shared);
    loop {
        // 「[Opus 5.5] A flush asks the node first: once it does not take one, what is held is sent to Sentry」
        // 「[Opus 5.5] at once.」
        if state.release && (state.refused.is_some() || state.held.is_empty()) {
            // 「[Opus 5.5] With a file, what the node refused stays held and kept: the age alone sends it to Sentry.」
            // 「[Opus 5.5] What the file could not keep would end with the process: it leaves now, as without one.」
            if !state.kept() {
                while let Some(held) = state.held.pop_front() {
                    if !held.given {
                        sentry.send_envelope(held.envelope);
                    }
                }
                keep(&mut state);
            }
            state.release = false;
            shared.1.notify_all();
        }
        if state.life != Life::Open && (state.held.is_empty() || state.kept()) && !state.release {
            return;
        }
        // 「[Opus 5.5] Only what the node itself refused waits out the hold: one that waited behind it is asked」
        // 「[Opus 5.5] next, at once, and goes to Sentry only once the node has refused it too.」
        // 「[Opus 5.6] Sentry is given a copy. Held in a file, it goes behind the others and the node is asked again.」
        while let Some(over) = state
            .held
            .iter()
            .position(|held| held.refused && !held.given && held.since.elapsed() >= holding.hold)
        {
            if let Some(mut held) = state.held.remove(over) {
                sentry.send_envelope(held.envelope.clone());
                if state.keep_in.is_some() {
                    held.given = true;
                    state.held.push_back(held);
                }
            }
            state.refused = None;
            keep(&mut state);
            shared.1.notify_all();
        }
        let due = state
            .refused
            .is_none_or(|refused| refused.elapsed() >= holding.retry);
        if due && !state.held.is_empty() {
            // 「[Opus 5.5] Asked from a copy: the one asked stays held, and kept, until the node has answered.」
            let Some(envelope) = state.held.front().map(|held| held.envelope.clone()) else {
                continue;
            };
            state.asking = true;
            drop(state);
            let took = taken(&envelope);
            state = lock(shared);
            state.asking = false;
            if took == Took::Taken {
                state.held.pop_front();
                state.refused = None;
                keep(&mut state);
            } else if holding.hold.is_zero() {
                let given = state.held.pop_front().is_some_and(|held| held.given);
                keep(&mut state);
                if !given {
                    sentry.send_envelope(envelope);
                }
            } else {
                if let Some(mut held) = state.held.pop_front() {
                    held.refused = true;
                    // 「[Opus 5.6] One the node never takes keeps none behind it from being asked.」
                    if held.given || took == Took::Refused {
                        state.held.push_back(held);
                    } else {
                        state.held.push_front(held);
                    }
                }
                // 「[Opus 5.6] It is this one the node does not take: those it was not asked of are next, at once.」
                let others = took == Took::Refused && state.held.iter().any(|held| !held.refused);
                state.refused = (!others).then(Instant::now);
            }
            shared.1.notify_all();
            continue;
        }
        let wait = match state.refused {
            _ if state.held.is_empty() => Duration::from_hours(1),
            None => Duration::ZERO,
            Some(refused) => state
                .held
                .iter()
                .filter(|held| held.refused && !held.given)
                .map(|held| holding.hold.saturating_sub(held.since.elapsed()))
                .fold(holding.retry.saturating_sub(refused.elapsed()), Duration::min),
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
            refused: false,
            given: false,
            since: Instant::now(),
            at: SystemTime::now(),
        });
        keep(&mut state);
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
