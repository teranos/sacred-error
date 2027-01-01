//! "the most serious rule in my codebase keeps getting shafted everywhere."
//! "make it structurally impossible, to drop this shit."
//! "it means everything should be inspectable, the thing should not be a black box,"
//!
//! 「[Opus 5.6] An Error reports itself as the last of it goes, whoever let go of it and however:」
//! 「[Opus 5.6] nobody has to remember to. It leaves once, whole, under the id the person was shown.」

use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, PoisonError};

use crate::Error;

/// 「[Opus 5.6] One Error, however many copies of it are held: how many there are, and whether it left.」
#[derive(Debug)]
struct Shared {
    held: AtomicUsize,
    left: AtomicBool,
}

#[derive(Debug)]
pub(crate) struct End(Arc<Shared>);

impl End {
    pub(crate) fn new() -> Self {
        Self(Arc::new(Shared {
            held: AtomicUsize::new(1),
            left: AtomicBool::new(false),
        }))
    }

    /// 「[Opus 5.6] Whether it is for this caller to send: true once.」
    pub(crate) fn leaves(&self) -> bool {
        !self.0.left.swap(true, Ordering::AcqRel)
    }

    /// 「[Opus 5.6] One copy is let go. True when it was the last, and it had not left.」
    /// 「[Opus 5.6] One received from another layer is no exception: it leaves from here too, under its id.」
    pub(crate) fn lost(&self) -> bool {
        let last = self.0.held.fetch_sub(1, Ordering::AcqRel) == 1;
        last && self.leaves()
    }
}

impl Clone for End {
    fn clone(&self) -> Self {
        self.0.held.fetch_add(1, Ordering::AcqRel);
        Self(self.0.clone())
    }
}

/// 「[Opus 5.6] Takes an Error that is let go of, to where Errors are kept.」
pub type Keeper = fn(&Error);

struct Kept {
    by: Option<Keeper>,
    /// 「[Opus 5.6] What was let go of before anyone kept them, in order.」
    waits: Vec<Error>,
}

/// 「[Opus 5.6] How many are held for a keeper where each is in the log already.」
const WAIT: usize = 1024;

static KEPT: Mutex<Kept> = Mutex::new(Kept {
    by: None,
    waits: Vec::new(),
});

/// 「[Opus 5.6] Names who keeps the Errors that are let go of here, and hands it those let go of before.」
/// 「[Opus 5.6] `report::report` names itself. What has no such client, a Worker, names its own.」
pub fn kept_by(keeper: Keeper) {
    let waits = {
        let mut kept = KEPT.lock().unwrap_or_else(PoisonError::into_inner);
        kept.by = Some(keeper);
        std::mem::take(&mut kept.waits)
    };
    for error in &waits {
        keeper(error);
    }
}

impl Error {
    /// "connectivity is state btw."
    /// 「[Opus 5.6] Reported now, while it is still held: what is down stays down, and says so at once.」
    /// 「[Opus 5.6] As any Error it leaves once, however many copies are held or told.」
    pub fn tell(&self) {
        if self.end.leaves() {
            let_go(self);
        }
    }

    /// 「[Opus 5.6] It is in front of who asked, and is how they asked: nothing broke here, and nothing is told.」
    pub fn answered(self) {
        self.end.leaves();
    }

    /// 「[Opus 5.6] It is what was told as `told`, once more: what is asked again while it stays refused is one」
    /// 「[Opus 5.6] Error, and not one for each time it was asked. Where none was told, this one is.」
    pub fn repeats(self, told: &str) {
        if told.is_empty() || told == self.id() {
            self.tell();
        } else {
            self.end.leaves();
        }
    }
}

pub(crate) fn let_go(error: &Error) {
    let mut kept = KEPT.lock().unwrap_or_else(PoisonError::into_inner);
    let Some(keeper) = kept.by else {
        // 「[Opus 5.6] Said where a process without a keeper is read, and held for the one named later.」
        #[cfg(not(target_arch = "wasm32"))]
        says(error);
        // 「[Opus 5.6] Past WAIT the log alone has it: a program that names no keeper does not grow for it.」
        if cfg!(target_arch = "wasm32") || kept.waits.len() < WAIT {
            kept.waits.push(error.clone());
        }
        return;
    };
    // 「[Opus 5.6] Not under the lock: what keeps an Error may let go of one itself.」
    drop(kept);
    keeper(error);
}

/// 「[Opus 5.6] The Error whole, as one line on stderr. The keeper of a program that has only its log.」
#[cfg(not(target_arch = "wasm32"))]
pub fn says(error: &Error) {
    let whole = serde_json::to_string(error)
        .unwrap_or_else(|why| format!("{error:?} (it did not write as JSON: {why})"));
    // 「[Opus 5.6] eprintln! panics where stderr is gone, and this is said as an Error is let go of.」
    let mut stderr = std::io::stderr().lock();
    if std::io::Write::write_all(&mut stderr, format!("{whole}\n").as_bytes()).is_err() {
        // 「[Opus 5.6] There is no log to say it in. Whoever keeps Errors has it still.」
    }
}
