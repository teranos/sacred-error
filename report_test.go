package sacred

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"runtime"
	"strings"
	"sync"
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
	r := newReporter(func() time.Time { return day }, 2, 0, func(e *sentry.Event) bool { sent = append(sent, e); return true })
	r.goes = func(f func()) { f() }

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
		current, retired = nil, nil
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
	require.True(t, Flush(5*time.Second), "the transport took it, and Flush said it did not leave")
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
	r := newReporter(func() time.Time { return day }, 100, 2, func(e *sentry.Event) bool { sent = append(sent, e); return true })
	r.goes = func(f func()) { f() }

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
	r := newReporter(func() time.Time { return day }, 100, 1, func(*sentry.Event) bool { sent++; return true })
	r.goes = func(f func()) { f() }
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
				current, retired = nil, nil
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
	r := newReporter(func() time.Time { return day }, 3, 0, func(e *sentry.Event) bool { node = append(node, e); return true })
	r.goes = func(f func()) { f() }
	r.projects["island"] = func(e *sentry.Event) bool { island = append(island, e); return true }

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

// "The ERROR is never collapsed, dropped, swallowed, truncated or suppressed;"
// 「[Opus 5.5] Flush waits out a hand-over to the node still under way: what a binary showed before」
// 「[Opus 5.5] it ends, or before a Lambda is frozen, reaches the node.」
func TestFlushWaitsForTheNodeToTakeWhatWasHanded(t *testing.T) {
	var mu sync.Mutex
	var took []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(300 * time.Millisecond)
		body, _ := io.ReadAll(r.Body)
		mu.Lock()
		took = append(took, string(body))
		mu.Unlock()
		w.WriteHeader(http.StatusOK)
	}))
	t.Cleanup(server.Close)
	transport := &sentry.MockTransport{}
	require.NoError(t, Report(Reporting{Node: "http://ag@" + strings.TrimPrefix(server.URL, "http://") + "/ix/sentry/1", DSN: "https://tim@example.com/1", Transport: transport, PerDay: 100}))
	t.Cleanup(func() {
		sentry.CurrentHub().BindClient(nil)
		reportingMu.Lock()
		current, retired = nil, nil
		reportingMu.Unlock()
	})

	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "the answer was not kept"}), nil))
	assert.True(t, Flush(5*time.Second), "Flush said it did not finish")
	mu.Lock()
	defer mu.Unlock()
	require.Len(t, took, 1, "Flush returned before the node took what was handed to it")
	assert.Contains(t, took[0], "the answer was not kept")
	assert.Empty(t, transport.Events(), "the node took it, and Sentry was sent it too")
}

// 「[Opus 5.5] A binary that names only a node is told its Errors left once the node took them.」
func TestFlushOfANodeAloneSaysWhatTheNodeTook(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusOK) }))
	t.Cleanup(server.Close)
	require.NoError(t, Report(Reporting{Node: "http://ag@" + strings.TrimPrefix(server.URL, "http://") + "/ix/sentry/1", PerDay: 100}))
	t.Cleanup(func() {
		reportingMu.Lock()
		current, retired = nil, nil
		reportingMu.Unlock()
	})
	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "the answer was not kept"}), nil))
	assert.True(t, Flush(5*time.Second), "the node took it, and Flush said it did not leave")
}

// 「[Opus 5.5] A binary that names only a node is told its Error did not leave when the node refused it.」
func TestFlushOfANodeAloneSaysWhatTheNodeRefused(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusServiceUnavailable) }))
	t.Cleanup(server.Close)
	require.NoError(t, Report(Reporting{Node: "http://ag@" + strings.TrimPrefix(server.URL, "http://") + "/ix/sentry/1", PerDay: 100}))
	t.Cleanup(func() {
		reportingMu.Lock()
		current, retired = nil, nil
		reportingMu.Unlock()
	})
	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "the answer was not kept"}), nil))
	assert.False(t, Flush(5*time.Second), "the node refused it and there is no Sentry, and Flush said it left")
	assert.True(t, Flush(5*time.Second), "nothing was handed since, and Flush said something did not leave")
}

// 「[Opus 5.5] Hand-overs begin while Flush waits, and each Flush that gives up leaves nothing waiting.」
func TestFlushWaitsWhileHandOversBeginAndLeavesNothingWaiting(t *testing.T) {
	release := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-release
		w.WriteHeader(http.StatusOK)
	}))
	t.Cleanup(server.Close)
	require.NoError(t, Report(Reporting{Node: "http://ag@" + strings.TrimPrefix(server.URL, "http://") + "/ix/sentry/1", PerDay: 1000}))
	t.Cleanup(func() {
		reportingMu.Lock()
		current, retired = nil, nil
		reportingMu.Unlock()
	})
	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "held"}), nil))
	before := runtime.NumGoroutine()
	for range 50 {
		assert.False(t, Flush(time.Millisecond), "the node holds it, and Flush said it left")
	}
	assert.Less(t, runtime.NumGoroutine()-before, 10, "each Flush that gave up left something waiting")
	close(release)

	var showing sync.WaitGroup
	for i := range 40 {
		showing.Add(1)
		go func() {
			defer showing.Done()
			Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: fmt.Sprint("meanwhile ", i)}), nil)
		}()
		Flush(time.Millisecond)
	}
	showing.Wait()
	assert.True(t, Flush(5*time.Second), "the node took every one, and Flush said one did not leave")
}

// 「[Opus 5.5] Past the hand-overs the node may hold, one no Sentry takes is not said to have left, and Flush says so.」
func TestAnErrorPastWhatTheNodeHoldsIsLostWithNoSentry(t *testing.T) {
	release := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-release
		w.WriteHeader(http.StatusOK)
	}))
	t.Cleanup(server.Close)
	require.NoError(t, Report(Reporting{Node: "http://ag@" + strings.TrimPrefix(server.URL, "http://") + "/ix/sentry/1", PerDay: 1000}))
	t.Cleanup(func() {
		reportingMu.Lock()
		current, retired = nil, nil
		reportingMu.Unlock()
	})
	for i := range handings {
		require.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: fmt.Sprint("held ", i)}), nil))
	}
	assert.False(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "one past"}), nil),
		"past what the node holds, with no Sentry, Shown said it left")
	close(release)
	assert.False(t, Flush(5*time.Second), "one was lost, and Flush said everything left")
	assert.True(t, Flush(5*time.Second), "nothing was lost since, and Flush said something was")
}

// 「[Opus 5.5] nodeAt is the node's DSN on a test server.」
func nodeAt(server *httptest.Server) string {
	return "http://ag@" + strings.TrimPrefix(server.URL, "http://") + "/ix/sentry/1"
}

func reportedFor(t *testing.T, r Reporting) *reporter {
	t.Helper()
	require.NoError(t, Report(r))
	t.Cleanup(func() {
		sentry.CurrentHub().BindClient(nil)
		reportingMu.Lock()
		current, retired = nil, nil
		reportingMu.Unlock()
	})
	reportingMu.Lock()
	defer reportingMu.Unlock()
	return current
}

// 「[Opus 5.5] Every Flush waiting on one the node refused says it did not leave: one Flush does not take it from another.」
func TestEveryFlushWaitingSaysWhatWasLost(t *testing.T) {
	release := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-release
		w.WriteHeader(http.StatusServiceUnavailable)
	}))
	t.Cleanup(server.Close)
	r := reportedFor(t, Reporting{Node: nodeAt(server), PerDay: 100})
	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "refused"}), nil))

	said := make(chan bool, 2)
	for range 2 {
		go func() { said <- Flush(5 * time.Second) }()
	}
	require.Eventually(t, func() bool {
		r.under.mu.Lock()
		defer r.under.mu.Unlock()
		return r.under.waiting[0] == 2
	}, 5*time.Second, time.Millisecond, "the two Flush did not both wait")
	close(release)
	assert.False(t, <-said, "the node refused it, and one Flush said it left")
	assert.False(t, <-said, "the node refused it, and the other Flush said it left")
	assert.True(t, Flush(5*time.Second), "nothing was lost since, and Flush said something was")
}

// 「[Opus 5.5] drainTimed is a test's Transport that keeps how long each drain was given, and what it was sent.」
type drainTimed struct {
	*sentry.MockTransport
	mu    sync.Mutex
	given []time.Duration
}

func (d *drainTimed) Flush(timeout time.Duration) bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.given = append(d.given, timeout)
	return true
}

func (d *drainTimed) FlushWithContext(ctx context.Context) bool {
	deadline, _ := ctx.Deadline()
	return d.Flush(time.Until(deadline))
}

func (d *drainTimed) drains() []time.Duration {
	d.mu.Lock()
	defer d.mu.Unlock()
	return append([]time.Duration{}, d.given...)
}

// 「[Opus 5.5] A node that does not answer takes no time from Sentry draining what it holds.」
func TestASlowNodeTakesNoTimeFromSentry(t *testing.T) {
	release := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-release
		w.WriteHeader(http.StatusOK)
	}))
	t.Cleanup(server.Close)
	t.Cleanup(func() { close(release) })
	transport := &drainTimed{MockTransport: &sentry.MockTransport{}}
	reportedFor(t, Reporting{Node: nodeAt(server), DSN: "https://tim@example.com/1", Transport: transport, PerDay: 100})

	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "held"}), nil))
	assert.False(t, Flush(300*time.Millisecond), "the node holds it, and Flush said it left")
	drains := transport.drains()
	require.Len(t, drains, 1, "Sentry was not drained")
	assert.Greater(t, drains[0], 250*time.Millisecond, "the node took Sentry's time to drain")
}

// 「[Opus 5.5] After a Report names only a node, the Sentry of the Report before is still drained, and」
// 「[Opus 5.5] nothing of this binary is sent by it.」
func TestTheSentryOfAReportBeforeIsDrainedAndSentNothing(t *testing.T) {
	before := &drainTimed{MockTransport: &sentry.MockTransport{}}
	reportedFor(t, Reporting{DSN: "https://tim@example.com/1", Transport: before, PerDay: 100})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusServiceUnavailable) }))
	t.Cleanup(server.Close)
	require.NoError(t, Report(Reporting{Node: nodeAt(server), PerDay: 100}))

	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "refused"}), nil))
	assert.False(t, Flush(5*time.Second), "the node refused it and this Report has no Sentry, and Flush said it left")
	assert.Empty(t, before.Events(), "the Sentry of the Report before was sent what this one showed")
	assert.Len(t, before.drains(), 1, "the Sentry of the Report before was not drained")
	reportingMu.Lock()
	defer reportingMu.Unlock()
	assert.Empty(t, retired, "the Report before was drained, and is still held")
}

// 「[Opus 5.5] Flush says an Error left only when Sentry answered that it took it.」
func TestFlushSaysWhatSentryRefused(t *testing.T) {
	var mu sync.Mutex
	answer := http.StatusTooManyRequests
	var took []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		mu.Lock()
		defer mu.Unlock()
		took = append(took, r.URL.Path+" "+string(body))
		w.WriteHeader(answer)
	}))
	t.Cleanup(server.Close)
	reportedFor(t, Reporting{DSN: "http://tim@" + strings.TrimPrefix(server.URL, "http://") + "/1", PerDay: 100})

	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "refused by sentry"}), nil))
	assert.False(t, Flush(5*time.Second), "Sentry refused it, and Flush said it left")
	mu.Lock()
	answer = http.StatusOK
	mu.Unlock()
	assert.True(t, Shown(here.Make(What{Severity: Err, Context: Context{Surface: "lambda"}, Title: "taken by sentry"}), nil))
	assert.True(t, Flush(5*time.Second), "Sentry took it, and Flush said it did not leave")
	mu.Lock()
	defer mu.Unlock()
	require.Len(t, took, 2)
	assert.Contains(t, took[0], "/api/1/envelope/")
	assert.Contains(t, took[0], "refused by sentry")
	assert.Contains(t, took[1], "taken by sentry")
}
