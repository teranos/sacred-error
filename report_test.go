package sacred

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/getsentry/sentry-go"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// "and one faulty error spamming application should not be able to take down the rest"
// 「[Opus 5.5] A binary reports as many failures a day as its budget holds, counts what it」
// 「[Opus 5.5] held back, and starts again the next UTC day.」
func TestABinarySpendsOnlyItsOwnBudget(t *testing.T) {
	day := time.Date(2026, 11, 28, 9, 0, 0, 0, time.UTC)
	var sent []*sentry.Event
	r := newReporter(func() time.Time { return day }, 2, 0, func(e *sentry.Event) { sent = append(sent, e) })

	failed := func() Error {
		return here.Make(What{Severity: Err, Context: Context{Surface: "fleet"}, Title: "failed"})
	}
	for range 4 {
		r.shown(failed(), nil)
	}
	assert.Len(t, sent, 2)
	assert.Equal(t, 2, r.withheld)

	day = day.Add(24 * time.Hour)
	assert.True(t, r.shown(failed(), nil), "the next day's budget is whole again")
	assert.Zero(t, r.withheld)
}

// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// "and what get's sent to sentry or anything else , is the user experience of an error,"
// "something that makes it easy for us to see and fix, because the experience being bad is immediatly clear and why"
// 「[Opus 5.5] What a person was shown is reported as they saw it, once by its id, and a failure nobody」
// 「[Opus 5.5] was shown, captured around this package, does not leave.」
func TestOnlyWhatWasShownLeavesAndOnceByItsId(t *testing.T) {
	transport := &sentry.MockTransport{}
	require.NoError(t, Report(Reporting{
		DSN: "https://tim@example.com/1", Transport: transport,
		PerDay: 100,
	}))
	t.Cleanup(func() {
		sentry.CurrentHub().BindClient(nil)
		reportingMu.Lock()
		current = nil
		reportingMu.Unlock()
	})

	sentry.CaptureException(New("a fleet node did not answer"))
	sentry.CaptureMessage("the node stopped")
	assert.Empty(t, transport.Events(), "an error nobody was shown left")

	seen := Pass(here.Make(What{
		Severity: Err,
		Context:  Context{Surface: "pulse", Region: "schedule"},
		Title:    "the schedule did not save",
		Why:      "the store is gone",
	}), "PUT /api/pulse/schedules/9")
	told := func(severity Severity, title string) Error {
		return here.Make(What{Severity: severity, Context: Context{Surface: "pulse"}, Title: title})
	}
	assert.False(t, Shown(told(Warn, "the namespace is disabled"), nil), "a warn a person was told is not what went bad")
	assert.False(t, Shown(told(Info, "the key is already held"), nil), "an info is no error")
	assert.True(t, Shown(seen, New("the store is gone")))
	assert.False(t, Shown(seen, New("the store is gone")), "the same failure shown twice is one report")
	events := transport.Events()
	require.Len(t, events, 1)
	assert.Equal(t, "the schedule did not save", events[0].Message, "the issue reads as the person saw it")
	assert.Equal(t, seen.ID(), events[0].Tags["error_id"])
	assert.Equal(t, "pulse", events[0].Tags["surface"])
	assert.Equal(t, "the store is gone", events[0].Contexts["shown"]["why"])
}

// "why isnt the idea landing that sacred should own policy with regards to how many errors we send to sentry as a ceiling per caller ?"
// 「[Opus 5.5] One caller reports up to its ceiling and no further, its last report says so,」
// 「[Opus 5.5] and another caller still reports within the binary's budget.」
func TestACallerSpendsOnlyItsOwnCeiling(t *testing.T) {
	day := time.Date(2026, 11, 29, 9, 0, 0, 0, time.UTC)
	var sent []*sentry.Event
	r := newReporter(func() time.Time { return day }, 100, 2, func(e *sentry.Event) { sent = append(sent, e) })

	spamming := func() Error {
		return here.Make(What{Severity: Err, Context: Context{Surface: "vault"}, Title: "the notes were not read"})
	}
	quiet := func() Error {
		return here.Make(What{Severity: Err, Context: Context{Surface: "pulse"}, Title: "the schedule did not save"})
	}
	for range 5 {
		r.shown(spamming(), nil)
	}
	require.Len(t, sent, 2, "one caller spent more than its ceiling")
	assert.Empty(t, sent[0].Tags[ceilingTag])
	assert.NotEmpty(t, sent[1].Tags[ceilingTag], "the last report a caller sends says the rest is counted")
	assert.Equal(t, 3, r.withheld)
	assert.Equal(t, map[string]int{sent[0].Tags["caller"]: 3}, r.withheldBy())

	assert.True(t, r.shown(quiet(), nil), "another caller is not held by the first one's ceiling")
	assert.NotEqual(t, sent[0].Tags["caller"], sent[2].Tags["caller"])

	day = day.Add(24 * time.Hour)
	assert.Empty(t, r.withheldBy(), "yesterday's withheld is said as today's")
	assert.True(t, r.shown(spamming(), nil), "the next day a caller's ceiling is whole again")
}

// 「[Opus 5.5] Two callers whose names read alike once joined are two callers.」
func TestTwoCallersAreTwoWhateverTheirNames(t *testing.T) {
	day := time.Date(2026, 11, 29, 9, 0, 0, 0, time.UTC)
	sent := 0
	r := newReporter(func() time.Time { return day }, 100, 1, func(*sentry.Event) { sent++ })
	made := func(origin, location string) Error {
		return From(origin).Make(What{Severity: Err, Context: Context{Surface: "vault"}, Title: "failed", Location: location})
	}
	assert.True(t, r.shown(made("vault worker", "notes.go:42"), nil))
	assert.True(t, r.shown(made("vault", "worker notes.go:42"), nil), "another caller spent this one's ceiling")
	assert.Equal(t, 2, sent)
}

// "so what if that dsn is our own node, and it forwards?"
// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
// 「[Opus 5.5] What a person was shown goes to the node first. Sentry gets it only when the」
// 「[Opus 5.5] node refuses it or does not answer, and then within its budget.」
func TestTheNodeFirstAndSentryOnlyWhenTheNodeCannot(t *testing.T) {
	for _, node := range []struct {
		named  string
		answer int
		down   bool
		sentry int
	}{
		{named: "the node takes it", answer: http.StatusOK, sentry: 0},
		{named: "the node refuses it", answer: http.StatusServiceUnavailable, sentry: 1},
		{named: "the node is down", down: true, sentry: 1},
	} {
		t.Run(node.named, func(t *testing.T) {
			var took []string
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				body, _ := io.ReadAll(r.Body)
				took = append(took, r.URL.Path+" "+r.Header.Get("X-Sentry-Auth")+" "+string(body))
				w.WriteHeader(node.answer)
			}))
			nodeDSN := "http://ag@" + strings.TrimPrefix(server.URL, "http://") + "/ix/sentry/1"
			if node.down {
				server.Close()
			} else {
				t.Cleanup(server.Close)
			}
			transport := &sentry.MockTransport{}
			require.NoError(t, Report(Reporting{Node: nodeDSN, DSN: "https://tim@example.com/1", Transport: transport, PerDay: 100}))
			t.Cleanup(func() {
				sentry.CurrentHub().BindClient(nil)
				reportingMu.Lock()
				current = nil
				reportingMu.Unlock()
			})
			reportingMu.Lock()
			current.goes = func(f func()) { f() }
			reportingMu.Unlock()

			assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "hooks"}, Title: "the hook did not register"}), nil))
			if !node.down {
				require.Len(t, took, 1, "the node was not asked first")
				assert.Contains(t, took[0], "/ix/sentry/api/1/envelope/")
				assert.Contains(t, took[0], "sentry_key=ag")
				assert.Contains(t, took[0], "the hook did not register")
			}
			assert.Len(t, transport.Events(), node.sentry)
		})
	}
}

// "QNTX can distribute error sentry projects because everything gets sent there anyways"
// 「[Opus 5.5] An Error of a source with a project of its own goes to that project, any other to DSN,」
// 「[Opus 5.5] and one budget holds for all of them.」
func TestAnErrorGoesToTheProjectOfItsSource(t *testing.T) {
	day := time.Date(2026, 12, 12, 9, 0, 0, 0, time.UTC)
	var node, island []*sentry.Event
	r := newReporter(func() time.Time { return day }, 3, 0, func(e *sentry.Event) { node = append(node, e) })
	r.projects["island"] = func(e *sentry.Event) { island = append(island, e) }

	origins := map[string]*Origin{"island": From("island"), "qntx": From("qntx")}
	failed := func(source, title string) Error {
		return origins[source].Make(What{Severity: Err, Context: Context{Surface: "fleet"}, Title: title})
	}
	r.shown(failed("island", "one"), nil)
	r.shown(failed("qntx", "two"), nil)
	r.shown(failed("island", "three"), nil)
	r.shown(failed("island", "four"), nil)

	assert.Len(t, island, 2)
	assert.Len(t, node, 1)
	assert.Equal(t, 1, r.withheld, "the binary's one budget of 3 holds across projects")
}

// "So it's not a Sentry issue, it's how we do it."
// 「[Opus 5.6] The titles are those QNTX-GO-5E and GROUND-1 held on 2026-12-26. One failure is one issue」
// 「[Opus 5.6] whatever its ids and wherever its line moved to, and two failures are two.」
func TestOneIssueForOneFailure(t *testing.T) {
	const envelope = "github.com/teranos/QNTX/server.newErrorEnvelopeAs"
	of := func(surface, location, title string) []string {
		return shownEvent(here.Make(What{Severity: Err, Context: Context{Surface: surface}, Title: title, Location: location}), nil).Fingerprint
	}
	for _, same := range [][2]string{
		{"/jobs/github-job/160521250620 was not placed in etcd: the backlog in etcd at http://127.0.0.1:2379", "/jobs/github-job/160243832705 was not placed in etcd: the backlog in etcd at http://127.0.0.1:2379"},
		{"failed to get async job: job not found: JB-FILESREA-PROCES--GLDB8CJ9", "failed to get async job: job not found: JB-FILESREA-PROCES--GLDBKCJX"},
		{"a write held the store's lock for 2149ms", "a write held the store's lock for 987ms"},
		{"a write held the store's lock for 999ms", "a write held the store's lock for 1.001s"},
		{"failed to process 312 jobs", "failed to process 313 jobs"},
	} {
		assert.Equal(t, of("qntx", envelope+":60", same[0]), of("qntx", envelope+":71", same[1]))
	}

	const refused = "GetABranch: GitHub GET /repos/sbvh-nl/collet/branches/main answered "
	assert.NotEqual(t, of("ask", envelope+":60", refused+"404"), of("ask", envelope+":60", refused+"403"), "two statuses are one issue")
	for _, two := range [][2]string{{"service-v1", "service-v2"}, {"API-CLIENT", "API-SERVER"}} {
		asked := func(repo string) string {
			return "GetABranch: GitHub GET /repos/acme/" + repo + "/branches/main answered 404"
		}
		assert.NotEqual(t, of("ask", envelope+":60", asked(two[0])), of("ask", envelope+":60", asked(two[1])), "two repositories are one issue")
	}
	assert.NotEqual(t, of("ground", envelope+":60", "the outbox post was answered with HTTP 503"), of("ground", envelope+":60", "the outbox post was answered with HTTP 401"), "two statuses are one issue")
	assert.NotEqual(t, of("ask", envelope+":60", "failed"), of("login", envelope+":60", "failed"), "two surfaces are one issue")
	assert.NotEqual(t, of("ask", envelope+":60", "failed"), of("ask", "server.refusalEnvelope:60", "failed"), "two callers are one issue")

	// 「[Claude] A Rust or TypeScript maker says a file, its line and its column, and laye's line moved with」
	// 「[Claude] each deploy (lib.rs:2335, 2344, 2366, 2370, 2372 on Q, 2026-12-24 to 12-28).」
	const front = "crates/laye-front/src/lib.rs"
	assert.Equal(t, of("n", front+":2366:39", "laye answered 502 Bad Gateway"), of("n", front+":2372:17", "laye answered 502 Bad Gateway"))
	assert.Equal(t, of("app", "web/leave.ts:41:7", "laye did not answer"), of("app", "web/leave.ts:58:7", "laye did not answer"))
	assert.NotEqual(t, of("n", front+":2366:39", "laye answered 502 Bad Gateway"), of("n", "crates/laye-front/src/speaks.rs:2366:39", "laye answered 502 Bad Gateway"), "two files are one issue")

	title := "/jobs/github-job/160521250620 was not placed in etcd"
	assert.Equal(t, title, shownEvent(here.Make(What{Severity: Err, Context: Context{Surface: "qntx"}, Title: title}), nil).Message, "the title is reported whole")
}

// "The error should never claim more than it can know"
// 「[Claude] An Error shown with no cause under it is its own exception, at the line of code that made it:」
// 「[Claude] not the stack of whoever reports it. Q handing on laye's Error showed Sentry report.go:344.」
func TestAnErrorWithNoCauseIsAtItsOwnLine(t *testing.T) {
	at := func(location string) sentry.Exception {
		made := From("laye").Make(What{Severity: Err, Context: Context{Surface: "n"}, Title: "laye answered 502 Bad Gateway",
			Why: "POST /n/K/api/attestations", Location: location})
		event := shownEvent(made, nil)
		require.Len(t, event.Exception, 1)
		return event.Exception[0]
	}

	rust := at("crates/laye-front/src/lib.rs:2366:39")
	assert.Equal(t, "laye answered 502 Bad Gateway", rust.Type)
	assert.Equal(t, "POST /n/K/api/attestations", rust.Value)
	require.NotNil(t, rust.Stacktrace)
	assert.Equal(t, []sentry.Frame{{Filename: "crates/laye-front/src/lib.rs", AbsPath: "crates/laye-front/src/lib.rs", Lineno: 2366, Colno: 39, InApp: true}}, rust.Stacktrace.Frames)

	golang := at("github.com/teranos/QNTX/server.newErrorEnvelopeAs:60")
	require.NotNil(t, golang.Stacktrace)
	assert.Equal(t, []sentry.Frame{{Function: "github.com/teranos/QNTX/server.newErrorEnvelopeAs", Lineno: 60, InApp: true}}, golang.Stacktrace.Frames)

	assert.Nil(t, at("the sender named no line of code").Stacktrace, "a location with no line is no frame")

	caused := shownEvent(here.Make(What{Severity: Err, Context: Context{Surface: "n"}, Title: "the store is gone"}), New("the store is gone"))
	assert.NotEmpty(t, caused.Exception[len(caused.Exception)-1].Stacktrace.Frames, "a cause keeps its own stack")
}

// 「[Claude] The node reports laye's and the island's Errors under what each of them says of itself: Sentry」
// 「[Claude] showed every Error Q handed on as Q's own environment, and none of laye's releases.」
func TestAnErrorHandedOnIsItsSendersEnvironmentAndRelease(t *testing.T) {
	day := time.Date(2026, 12, 30, 9, 0, 0, 0, time.UTC)
	var sent []*sentry.Event
	r := newReporter(func() time.Time { return day }, 10, 0, func(e *sentry.Event) { sent = append(sent, e) })
	laye := From("laye")
	failed := func(title string) Error {
		return laye.Make(What{Severity: Err, Context: Context{Surface: "n"}, Title: title})
	}

	require.True(t, r.shownBy(failed("laye answered 502 Bad Gateway"), nil, Sender{Environment: "laye-front", Release: "laye@06f035d", ServerName: "q"}))
	require.True(t, r.shown(failed("laye answered 503 Service Unavailable"), nil))

	require.Len(t, sent, 2)
	assert.Equal(t, "laye-front", sent[0].Environment)
	assert.Equal(t, "laye@06f035d", sent[0].Release)
	assert.Equal(t, "q", sent[0].ServerName)
	assert.Empty(t, sent[1].Environment, "no sender is the binary's own, which its client fills")
	assert.Empty(t, sent[1].Release)
}
