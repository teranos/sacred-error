package sacred

import (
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
	r := newReporter(func() time.Time { return day }, 2, func(e *sentry.Event) { sent = append(sent, e) })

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
		Client: sentry.ClientOptions{Dsn: "https://tim@example.com/1", Transport: transport},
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
