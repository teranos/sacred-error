//! "i want to prevent entire categories of error dropping and swallowing"
//! 「[Opus 5.6] Each way an Error is lost in Rust, done here on purpose. Each of them reports it.」
#![allow(clippy::unwrap_used, clippy::let_underscore_must_use)]

use std::sync::{Mutex, PoisonError};

use sacred_error::{kept_by, Error, Origin, Severity, What};

static HERE: Origin = Origin::new("here", String::new);
static KEPT: Mutex<Vec<(String, usize)>> = Mutex::new(Vec::new());

fn keeps(error: &Error) {
    KEPT.lock()
        .unwrap_or_else(PoisonError::into_inner)
        .push((error.title().to_string(), error.trace().len()));
}

fn kept(title: &str) -> Vec<usize> {
    KEPT.lock()
        .unwrap_or_else(PoisonError::into_inner)
        .iter()
        .filter(|(kept, _)| kept == title)
        .map(|(_, hops)| *hops)
        .collect()
}

fn broke(title: &str) -> Error {
    HERE.make(What::new(Severity::Error, "test", title, "on purpose"))
}

fn fails(title: &str) -> Result<u8, Error> {
    Err(broke(title))
}

// 「[Opus 5.6] One test, in order: before anyone keeps them, and then each way of losing one.」
#[test]
fn however_an_error_is_lost_it_reports_itself_once_and_whole() {
    drop(broke("before anyone kept them"));
    assert!(kept("before anyone kept them").is_empty());
    kept_by(keeps);
    assert_eq!(kept("before anyone kept them"), [0], "it waited for who keeps them");

    let _ = fails("let _");
    assert_eq!(kept("let _"), [0]);
    assert_eq!(fails("ok").ok(), None);
    assert_eq!(kept("ok"), [0]);
    assert_eq!(fails("unwrap_or_default").unwrap_or_default(), 0);
    assert_eq!(kept("unwrap_or_default"), [0]);
    assert_eq!(fails("map_err").map_err(|_| ()), Err(()));
    assert_eq!(kept("map_err"), [0]);
    if let Ok(n) = fails("if let Ok") {
        unreachable!("{n}");
    }
    assert_eq!(kept("if let Ok"), [0]);
    assert_eq!(vec![fails("flatten")].into_iter().flatten().count(), 0);
    assert_eq!(kept("flatten"), [0]);

    // 「[Opus 5.6] Passed on, it goes with every hop it took, and not at each of them.」
    let far = fails("passed").map_err(|e| e.pass("one").pass("two"));
    assert!(kept("passed").is_empty());
    drop(far);
    assert_eq!(kept("passed"), [2]);

    // 「[Opus 5.6] Copies are one Error.」
    let one = broke("copied");
    let other = one.clone();
    drop(one);
    assert!(kept("copied").is_empty());
    drop(other);
    assert_eq!(kept("copied"), [0]);

    // 「[Opus 5.6] Told while it is held, and not again as it is let go of.」
    let held = broke("told");
    held.tell();
    assert_eq!(kept("told"), [0]);
    held.clone().tell();
    drop(held);
    assert_eq!(kept("told"), [0]);

    // 「[Opus 5.6] Refused again for what was told already, it is not told again. With nothing told, it is.」
    let first = broke("lasts");
    first.tell();
    broke("lasts").repeats(first.id());
    assert_eq!(kept("lasts"), [0]);
    broke("lasts").repeats("");
    assert_eq!(kept("lasts"), [0, 0]);

    broke("asked wrongly").answered();
    assert!(kept("asked wrongly").is_empty());

    // 「[Opus 5.6] Copies let go of at once, on two threads, are not each taken for the other's to report.」
    for n in 0..500 {
        let title = format!("raced {n}");
        let one = broke(&title);
        let other = one.clone();
        std::thread::scope(|on| {
            on.spawn(move || drop(one));
            on.spawn(move || drop(other));
        });
        assert_eq!(kept(&title), [0]);
    }

    // 「[Opus 5.6] Answered to the one who asked, and received there: kept at both, under one id.」
    let answered = serde_json::to_string(&broke("answered")).unwrap();
    assert_eq!(kept("answered"), [0]);
    drop(HERE.receive("the other", &answered));
    assert_eq!(kept("answered"), [0, 0]);
}

#[test]
fn a_result_of_it_stays_small() {
    assert!(std::mem::size_of::<Error>() <= 24, "a Result with it is copied at every `?`");
}

// "so it could be an id we later look up in QNTX Errors and sentry."
/// 「[Opus 5.6] Two programs of one name, each at its first Error in one second.」
#[test]
fn two_errors_of_one_name_have_two_ids() {
    let (one, two) = (Origin::new("laye", String::new), Origin::new("laye", String::new));
    let made = |by: &Origin, title: &str| by.make(What::new(Severity::Error, "laye", title, ""));
    let (etcd, nats) = (made(&one, "etcd did not answer"), made(&two, "NATS did not answer"));
    assert_ne!(etcd.id(), nats.id());
}
