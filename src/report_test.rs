//! 「[Opus 5.6] A process of its own: an Error that any other test lets go of leaves on the one client」
//! 「[Opus 5.6] a process has, and these count what leaves.」
#![allow(clippy::pedantic)]

use sacred_error::report::{close, failed, report, sentry, shown, Holding, Reporting, RESTART};
use sacred_error::{Origin, Severity, What};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpListener;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// 「[Opus 5.5] One client is started at a time: report starts the process's own.」
static ONE: Mutex<()> = Mutex::new(());

#[derive(Default)]
struct Held(Mutex<Vec<String>>);
impl sentry::Transport for Held {
    fn send_envelope(&self, envelope: sentry::Envelope) {
        let mut whole = Vec::new();
        envelope
            .to_writer(&mut whole)
            .expect("an envelope is written to memory");
        self.0
            .lock()
            .expect("held")
            .push(String::from_utf8_lossy(&whole).into_owned());
    }
}

static HERE: Origin = Origin::new("binary", String::new);

#[test]
fn no_dsn_starts_nothing_and_a_bad_one_is_said() {
    assert!(report(Reporting::default()).is_ok_and(|r| r.client().is_none()));
    assert!(report(Reporting {
        dsn: "no dsn".into(),
        ..Reporting::default()
    })
    .is_err());
}

#[test]
fn an_error_leaves_whole_and_so_does_a_failure_that_is_not_yet_one() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let held = Arc::new(Held::default());
    let dsn = ["https://key", "sentry.invalid/1"].join("\u{40}");
    let open = report(Reporting {
        dsn,
        transport: Some(Arc::new(held.clone())),
        ..Reporting::default()
    })
    .expect("it starts");
    let error = HERE.make(What::new(
        Severity::Error,
        "vault",
        "the notes were not read",
        "the node is gone",
    ));
    assert!(std::thread::scope(|on| on
        .spawn(|| open.client().is_some())
        .join()
        .expect("joined")));
    shown(&error);
    failed(&std::io::Error::other("it broke"));
    let all = held.0.lock().expect("held").join("\n");
    for said in [
        "the notes were not read",
        "the node is gone",
        error.id(),
        "it broke",
    ] {
        assert!(all.contains(said), "{said} did not leave: {all}");
    }
}

/// 「[Opus 5.6] One nobody showed leaves as the last of it goes, and one that was shown does not leave again.」
#[test]
fn an_error_nobody_showed_leaves_by_itself_and_a_shown_one_leaves_once() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let held = Arc::new(Held::default());
    let _open = report(Reporting {
        dsn: ["https://key", "sentry.invalid/1"].join("\u{40}"),
        transport: Some(Arc::new(held.clone())),
        ..Reporting::default()
    })
    .expect("it starts");
    let of = |title: &str| HERE.make(What::new(Severity::Error, "vault", title, "on purpose"));
    let id = of("nobody showed it").id().to_string();
    let twice = of("it was shown");
    shown(&twice);
    shown(&twice);
    drop(twice);
    let all = held.0.lock().expect("held").clone();
    let times = |said: &str| all.iter().filter(|one| one.contains(said)).count();
    assert_eq!(times("nobody showed it"), 1);
    assert_eq!(times(&id), 1, "it left under its own id");
    assert_eq!(times("it was shown"), 1);
}

/// 「[Opus 5.5] A node on this machine that answers each request with `status`, and keeps what it was sent.」
fn a_node(status: u16) -> (String, Arc<Mutex<Vec<String>>>) {
    a_node_answering(move || status)
}

/// 「[Opus 5.5] A node that answers each request with what `status` says at that moment.」
fn a_node_answering(
    status: impl Fn() -> u16 + Send + 'static,
) -> (String, Arc<Mutex<Vec<String>>>) {
    let listener = TcpListener::bind("127.0.0.1:0").expect("a port");
    let at = listener.local_addr().expect("its address");
    let took = Arc::new(Mutex::new(Vec::new()));
    let keeps = took.clone();
    std::thread::spawn(move || {
        for asked in listener.incoming().flatten() {
            let mut reader = BufReader::new(&asked);
            let (mut head, mut length) = (String::new(), 0);
            while reader.read_line(&mut head).is_ok_and(|n| n > 0)
                && !head.ends_with("\r\n\r\n")
            {}
            for line in head.lines() {
                if let Some(said) = line.to_ascii_lowercase().strip_prefix("content-length:") {
                    length = said.trim().parse().unwrap_or(0);
                }
            }
            let mut body = vec![0; length];
            if reader.read_exact(&mut body).is_ok() {
                keeps
                    .lock()
                    .expect("kept")
                    .push(head + &String::from_utf8_lossy(&body));
            }
            let _ = (&asked).write_all(
                format!(
                    "HTTP/1.1 {} X\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                    status()
                )
                .as_bytes(),
            );
        }
    });
    (
        ["http://laye", &format!("{at}/ix/sentry/1")].join("\u{40}"),
        took,
    )
}

// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
/// 「[Opus 5.5] An error goes to the node first; Sentry gets it when the node refuses it or is not there.」
#[test]
fn an_error_goes_to_the_node_first_and_to_sentry_when_the_node_cannot_take_it() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    for (status, down, to_sentry) in
        [(200, false, false), (503, false, true), (200, true, true)]
    {
        let (node, took) = if down {
            let listener = TcpListener::bind("127.0.0.1:0").expect("a port");
            let at = listener.local_addr().expect("its address");
            drop(listener);
            (
                ["http://laye", &format!("{at}/ix/sentry/1")].join("\u{40}"),
                Arc::new(Mutex::new(Vec::new())),
            )
        } else {
            a_node(status)
        };
        let held = Arc::new(Held::default());
        let dsn = ["https://key", "sentry.invalid/1"].join("\u{40}");
        let _open = report(Reporting {
            node,
            dsn,
            transport: Some(Arc::new(held.clone())),
            ..Reporting::default()
        })
        .expect("it starts");
        shown(&HERE.make(What::new(
            Severity::Error,
            "front",
            "no peer answered",
            "etcd is gone",
        )));
        assert!(
            close(Duration::from_secs(10)),
            "what was reported did not leave in time"
        );
        let at_node = took.lock().expect("kept").join("\n");
        if !down {
            assert!(
                at_node.contains("/ix/sentry/api/1/envelope/"),
                "the node was not asked first: {at_node}"
            );
            assert!(
                at_node.contains("sentry_key=laye"),
                "the node was not told who sends: {at_node}"
            );
            assert!(
                at_node.contains("no peer answered"),
                "the node was not sent the error: {at_node}"
            );
        }
        let at_sentry = held
            .0
            .lock()
            .expect("held")
            .join("\n")
            .contains("no peer answered");
        assert_eq!(at_sentry, to_sentry, "status {status}, down {down}");
    }
}

// "And a lot, if not most of it is operational noise or bad handling of a node that is expected to go down frequently"
/// 「[Opus 5.5] A node that restarts is waited out: the error is held, the node asked again, and Sentry」
/// 「[Opus 5.5] gets it only when the node stays gone past the hold. Time is scaled down: a retry of 50ms,」
/// 「[Opus 5.5] a hold of 600ms.」
#[test]
fn a_restart_is_waited_out_and_sentry_gets_only_a_node_that_stays_gone() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    for (down_for, to_sentry) in [
        (Duration::from_millis(250), false),
        (Duration::from_mins(1), true),
    ] {
        let began = std::time::Instant::now();
        let (node, took) =
            a_node_answering(move || if began.elapsed() < down_for { 503 } else { 200 });
        let held = Arc::new(Held::default());
        let dsn = ["https://key", "sentry.invalid/1"].join("\u{40}");
        let _open = report(Reporting {
            node,
            dsn,
            transport: Some(Arc::new(held.clone())),
            holding: Some(Holding {
                retry: Duration::from_millis(50),
                hold: Duration::from_millis(600),
            }),
            ..Reporting::default()
        })
        .expect("it starts");
        shown(&HERE.make(What::new(
            Severity::Error,
            "rooms",
            "the room was not read",
            "the node is restarting",
        )));
        std::thread::sleep(Duration::from_millis(900));
        let asked = took.lock().expect("kept").len();
        assert!(asked > 1, "the node was asked {asked} times, not again");
        let at_sentry = held
            .0
            .lock()
            .expect("held")
            .join("\n")
            .contains("the room was not read");
        assert_eq!(at_sentry, to_sentry, "down for {down_for:?}");
        assert!(close(Duration::from_secs(10)), "it did not close in time");
    }
}

/// 「[Opus 5.5] What reached Sentry, and how often the node was asked, for one error and this holding.」
fn sent_once(
    answers: impl Fn(usize) -> u16 + Send + 'static,
    holding: Holding,
    before_close: Duration,
) -> (usize, bool) {
    let asked = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let counts = asked.clone();
    let (node, took) = a_node_answering(move || {
        answers(counts.fetch_add(1, std::sync::atomic::Ordering::SeqCst))
    });
    let held = Arc::new(Held::default());
    let _open = report(Reporting {
        node,
        dsn: ["https://key", "sentry.invalid/1"].join("\u{40}"),
        transport: Some(Arc::new(held.clone())),
        holding: Some(holding),
        ..Reporting::default()
    })
    .expect("it starts");
    shown(&HERE.make(What::new(
        Severity::Error,
        "rooms",
        "the room was not read",
        "the node is restarting",
    )));
    std::thread::sleep(before_close);
    assert!(close(Duration::from_secs(10)), "it did not close in time");
    let at_sentry = held
        .0
        .lock()
        .expect("held")
        .join("\n")
        .contains("the room was not read");
    let at_node = took.lock().expect("kept").len();
    (at_node, at_sentry)
}

// 「[Opus 5.5] CodeRabbit on #26: "an error that arrives while a stale refusal is set goes to Sentry at its」
// 「[Opus 5.5] own expiry without ever being asked." A refusal before an Error came does not count against it.」
#[test]
fn an_error_that_comes_after_a_refusal_is_asked_before_sentry_gets_it() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let asked = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let counts = asked.clone();
    let (node, took) = a_node_answering(move || {
        if counts.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0 {
            503
        } else {
            200
        }
    });
    let held = Arc::new(Held::default());
    let _open = report(Reporting {
        node,
        dsn: ["https://key", "sentry.invalid/1"].join("\u{40}"),
        transport: Some(Arc::new(held.clone())),
        holding: Some(Holding {
            retry: Duration::from_millis(400),
            hold: Duration::from_millis(100),
        }),
        ..Reporting::default()
    })
    .expect("it starts");
    let an_error = |said: &str| {
        shown(&HERE.make(What::new(
            Severity::Error,
            "rooms",
            said,
            "the node is restarting",
        )));
    };
    an_error("the room was not read");
    std::thread::sleep(Duration::from_millis(250));
    an_error("the room was not written");
    std::thread::sleep(Duration::from_millis(400));
    assert!(close(Duration::from_secs(10)), "it did not close in time");
    let at_sentry = held.0.lock().expect("held").join("\n");
    let at_node = took.lock().expect("kept").join("\n");
    assert!(at_sentry.contains("the room was not read"));
    assert!(!at_sentry.contains("the room was not written"));
    assert!(at_node.contains("the room was not written"));
}

// 「[Opus 5.5] CodeRabbit on QNTX-Web #164: "When the refused error and a later error expire in the same round,」
// 「[Opus 5.5] the later error goes to Sentry by age alone." Each is offered the node before Sentry gets it.」
#[test]
fn one_that_waited_behind_a_refused_one_is_asked_before_sentry_gets_it() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let asked = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let counts = asked.clone();
    let (node, took) = a_node_answering(move || {
        if counts.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0 {
            503
        } else {
            200
        }
    });
    let held = Arc::new(Held::default());
    let _open = report(Reporting {
        node,
        dsn: ["https://key", "sentry.invalid/1"].join("\u{40}"),
        transport: Some(Arc::new(held.clone())),
        holding: Some(Holding {
            retry: Duration::from_secs(5),
            hold: Duration::from_millis(100),
        }),
        ..Reporting::default()
    })
    .expect("it starts");
    for said in ["the room was not read", "the room was not written"] {
        shown(&HERE.make(What::new(
            Severity::Error,
            "rooms",
            said,
            "the node is restarting",
        )));
    }
    std::thread::sleep(Duration::from_millis(600));
    let at_sentry = held.0.lock().expect("held").join("\n");
    let at_node = took.lock().expect("kept").join("\n");
    assert!(close(Duration::from_secs(10)), "it did not close in time");
    assert!(at_sentry.contains("the room was not read"));
    assert!(
        !at_sentry.contains("the room was not written"),
        "sent to Sentry unasked"
    );
    assert!(at_node.contains("the room was not written"));
}

// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
/// 「[Opus 5.5] One process: a node answering as said, an error shown, waited for, and closed. It says what」
/// 「[Opus 5.5] the node took and what Sentry got.」
fn a_process(
    answers: u16,
    holding: Holding,
    keep_in: &std::path::Path,
    shows: bool,
    runs: Duration,
) -> (usize, usize) {
    let (node, took) = a_node_answering(move || answers);
    let held = Arc::new(Held::default());
    let _open = report(Reporting {
        node,
        dsn: ["https://key", "sentry.invalid/1"].join("\u{40}"),
        transport: Some(Arc::new(held.clone())),
        holding: Some(holding),
        keep_in: Some(keep_in.to_path_buf()),
        ..Reporting::default()
    })
    .expect("it starts");
    if shows {
        shown(&HERE.make(What::new(
            Severity::Error,
            "rooms",
            "the room was not read",
            "the node is restarting",
        )));
    }
    std::thread::sleep(runs);
    assert!(close(Duration::from_secs(10)), "it did not close in time");
    let it = |sent: &Vec<String>| {
        sent.iter()
            .filter(|one| one.contains("the room was not read"))
            .count()
    };
    let at_sentry = it(&held.0.lock().expect("held"));
    let at_node = it(&took.lock().expect("kept"));
    (at_node, at_sentry)
}

fn a_file() -> std::path::PathBuf {
    std::env::temp_dir().join(format!(
        "sacred-error-held-{}-{}.kept",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos()
    ))
}

#[test]
fn a_close_with_a_file_asks_the_node_once_more_and_keeps_what_it_refuses() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let file = a_file();
    let (at_node, at_sentry) = a_process(503, RESTART, &file, true, Duration::from_millis(200));
    assert_eq!(at_node, 2, "the node was not asked once more");
    assert_eq!(at_sentry, 0, "a close sent it to Sentry early");
    assert!(file.exists(), "it was not kept");
    let _ = std::fs::remove_file(&file);
}

// 「[Opus 5.5] CodeRabbit on #26: keep_in under an ordinary file cannot be written, and close said it closed」
// 「[Opus 5.5] with the Error in memory only. What a file could not keep leaves for Sentry, as without one.」
#[test]
fn a_close_whose_file_cannot_be_written_sends_sentry_what_the_node_refuses() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let ordinary = a_file();
    std::fs::write(&ordinary, b"").expect("an ordinary file");
    let (at_node, at_sentry) = a_process(
        503,
        RESTART,
        &ordinary.join("held.kept"),
        true,
        Duration::from_millis(200),
    );
    assert_eq!(at_node, 2, "the node was not asked once more");
    assert_eq!(at_sentry, 1, "what was not kept was lost");
    let _ = std::fs::remove_file(&ordinary);
}

// 「[Opus 5.5] CodeRabbit on #26: a file named .writing was its own place to write, and with a hold of 0 what」
// 「[Opus 5.5] the node refused stayed in the file after Sentry got it, so a later process sent it again.」
#[test]
fn a_hold_of_zero_with_a_file_named_writing_leaves_nothing_for_a_later_process() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let file = a_file().with_extension("writing");
    let zero = Holding {
        retry: Duration::ZERO,
        hold: Duration::ZERO,
    };
    let (at_node, at_sentry) = a_process(503, zero, &file, true, Duration::from_millis(200));
    assert_eq!((at_node, at_sentry), (1, 1));
    assert!(!file.exists(), "what Sentry got is still kept");
    let (at_node, at_sentry) = a_process(503, zero, &file, false, Duration::from_millis(200));
    assert_eq!(
        (at_node, at_sentry),
        (0, 0),
        "a later process sent it again"
    );
}

#[test]
fn a_later_process_takes_up_what_was_kept_and_a_node_back_by_then_takes_it() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let file = a_file();
    let _ = a_process(503, RESTART, &file, true, Duration::from_millis(200));
    let (at_node, at_sentry) =
        a_process(200, RESTART, &file, false, Duration::from_millis(300));
    assert_eq!(at_node, 1, "the later process did not ask the node");
    assert_eq!(at_sentry, 0);
    assert!(!file.exists(), "what the node took is still kept");
}

#[test]
fn a_later_process_and_a_node_still_gone_send_sentry_it_once_at_the_hold_from_when_it_happened()
{
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let file = a_file();
    let holding = Holding {
        retry: Duration::from_millis(100),
        hold: Duration::from_millis(800),
    };
    let started = Instant::now();
    let (_, first) = a_process(503, holding, &file, true, Duration::from_millis(200));
    assert_eq!(first, 0);
    // 「[Opus 5.5] The later process runs past the hold from when it happened, not from when it started.」
    let (_, early) = a_process(503, holding, &file, false, Duration::from_millis(100));
    assert!(
        started.elapsed() >= Duration::from_millis(800) || early == 0,
        "Sentry got it before the hold from when it happened"
    );
    let (_, later) = a_process(503, holding, &file, false, Duration::from_millis(800));
    assert_eq!(early + later, 1, "Sentry got it other than once");
    // "sentry 2000 errors per month is exhausted until 11 jan btw"
    // 「[Opus 5.6] Sentry does not say whether it kept it. It is the node's until the node has it.」
    let (_, again) = a_process(503, holding, &file, false, Duration::from_millis(300));
    assert_eq!(again, 0, "Sentry got it twice");
    assert!(file.exists(), "nobody is known to have it, and it was let go of");
    let (at_node, at_sentry) = a_process(200, holding, &file, false, Duration::from_millis(300));
    assert_eq!((at_node, at_sentry), (1, 0), "the node came back, and did not get it");
    assert!(!file.exists());
}

// 「[Opus 5.5] A hold of 0 is node first as before: a node that takes it is asked, and Sentry gets nothing.」
#[test]
fn a_hold_of_zero_still_asks_the_node_first() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let (at_node, at_sentry) = sent_once(
        |_| 200,
        Holding {
            retry: Duration::ZERO,
            hold: Duration::ZERO,
        },
        Duration::from_millis(200),
    );
    assert_eq!((at_node, at_sentry), (1, false));
}

// 「[Opus 5.5] A close asks the node once more: one back before its retry takes what it refused.」
#[test]
fn a_close_asks_the_node_once_more() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let (at_node, at_sentry) = sent_once(
        |asked| if asked == 0 { 503 } else { 200 },
        Holding {
            retry: Duration::from_mins(1),
            hold: Duration::from_mins(1),
        },
        Duration::from_millis(300),
    );
    assert_eq!((at_node, at_sentry), (2, false));
}

// "sentry 2000 errors per month is exhausted until 11 jan btw"
/// 「[Opus 5.6] Without Sentry there is nobody after the node: what it refuses waits for it, past any hold.」
#[test]
fn a_node_with_no_sentry_beside_it_is_asked_until_it_takes_it() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let count = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let (node, took) = a_node_answering({
        let count = count.clone();
        move || {
            let before = count.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            if before < 4 {
                503
            } else {
                200
            }
        }
    });
    let _open = report(Reporting {
        node,
        holding: Some(Holding {
            retry: Duration::from_millis(50),
            hold: Duration::from_millis(50),
        }),
        ..Reporting::default()
    })
    .expect("it starts");
    HERE.make(What::new(
        Severity::Error,
        "rooms",
        "nobody held on to this",
        "",
    ))
    .tell();
    let until = std::time::Instant::now() + Duration::from_secs(10);
    while count.load(std::sync::atomic::Ordering::SeqCst) < 5 && std::time::Instant::now() < until {
        std::thread::sleep(Duration::from_millis(20));
    }
    std::thread::sleep(Duration::from_millis(300));
    let sent = took.lock().expect("kept");
    assert_eq!(
        sent.len(),
        5,
        "asked until it took it, and not after: {sent:?}"
    );
    assert!(
        sent.iter()
            .all(|one| one.contains("nobody held on to this")),
        "{sent:?}"
    );
}

/// 「[Opus 5.6] A node alone, which takes all but one: that one is in the way of none.」
#[test]
fn one_the_node_will_not_have_keeps_no_other_waiting() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let count = Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let (node, took) = a_node_answering(move || {
        if count.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0 {
            400
        } else {
            200
        }
    });
    let _open = report(Reporting {
        node,
        holding: Some(Holding {
            retry: Duration::from_secs(60),
            hold: Duration::from_secs(60),
        }),
        ..Reporting::default()
    })
    .expect("it starts");
    for title in ["it does not read", "the room was not read"] {
        HERE.make(What::new(Severity::Error, "rooms", title, ""))
            .tell();
    }
    let until = Instant::now() + Duration::from_secs(10);
    while took.lock().expect("kept").len() < 2 && Instant::now() < until {
        std::thread::sleep(Duration::from_millis(20));
    }
    let sent = took.lock().expect("kept").clone();
    assert!(sent.len() >= 2 && sent[1].contains("the room was not read"), "{sent:?}");
}

/// 「[Opus 5.6] A thread there was before anything reported, and one that lets go of an Error on it after.」
#[test]
fn an_error_leaves_from_a_thread_older_than_the_client() {
    let _one = ONE
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let (starts, started) = std::sync::mpsc::channel::<()>();
    let (hub_made, made) = std::sync::mpsc::channel::<()>();
    let thread = std::thread::spawn(move || {
        drop(sentry::Hub::current());
        hub_made.send(()).expect("heard");
        started.recv().expect("started");
        drop(HERE.make(What::new(
            Severity::Error,
            "rooms",
            "let go of on an old thread",
            "",
        )));
    });
    made.recv().expect("the hub was made");
    let held = Arc::new(Held::default());
    let _open = report(Reporting {
        dsn: ["https://key", "sentry.invalid/1"].join("\u{40}"),
        transport: Some(Arc::new(held.clone())),
        ..Reporting::default()
    })
    .expect("it starts");
    starts.send(()).expect("heard");
    thread.join().expect("it ended");
    let sent = held.0.lock().expect("held").join("\n");
    assert!(sent.contains("let go of on an old thread"), "{sent}");
}
