package sacred

// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// "and what get's sent to sentry or anything else , is the user experience of an error,"
// "something that makes it easy for us to see and fix, because the experience being bad is immediatly clear and why"
//
// 「[Opus 5.5] An error in Sentry is the Error a person was shown, as they saw it: its title,」
// 「[Opus 5.5] its why, where on the surface, and the trace leading up to it. It is reported」
// 「[Opus 5.5] here and nowhere else: once by its id, within its caller's ceiling and this」
// 「[Opus 5.5] binary's own budget for the day. The binary's Sentry client is made here, and an」
// 「[Opus 5.5] error event that did not come」
// 「[Opus 5.5] through Shown is not sent. A binary past its budget spends no other's.」

import (
	"net/http"
	"sync"
	"time"

	"github.com/cockroachdb/errors/report"
	"github.com/getsentry/sentry-go"
)

// 「[Opus 5.5] Reporting is how a binary reports what a person was shown.」
type Reporting struct {
	// 「[Opus 5.5] DSN is where errors are sent. It is handed here and held nowhere else: the」
	// 「[Opus 5.5] client is made in this package. Empty reports nothing.」
	DSN string
	// 「[Opus 5.5] What the binary says of itself on everything it sends.」
	Environment, Release, ServerName string
	// 「[Opus 5.5] Logs and TracesSampleRate are what else leaves on the same client.」
	Logs             bool
	TracesSampleRate float64
	// 「[Opus 5.5] Debug prints what the client does to stderr.」
	Debug bool
	// 「[Opus 5.5] HTTP reads every answer the client is given; nil is its own.」
	HTTP http.RoundTripper
	// 「[Opus 5.5] Transport takes the place of sending, for a test; nil sends.」
	Transport sentry.Transport
	// 「[Opus 5.5] PerDay is how many failures this binary reports in one UTC day.」
	PerDay int
	// "why isnt the idea landing that sacred should own policy with regards to how many errors we send to sentry as a ceiling per caller ?"
	// 「[Opus 5.5] PerCaller is how many failures one caller reports in one UTC day, within」
	// 「[Opus 5.5] PerDay. A caller is the origin and the line of code that made the Error.」
	// 「[Opus 5.5] Zero is no ceiling of a caller's own: the binary's alone holds.」
	PerCaller int
}

// 「[Opus 5.5] ceilingTag is on the last report a caller sends in a day: what it fails」
// 「[Opus 5.5] after that is counted here, and Sentry is told so by the report itself.」
const ceilingTag = "sacred.ceiling"

// 「[Opus 5.5] shownTag marks an event that came through Shown.」
const shownTag = "sacred.shown"

// 「[Opus 5.5] How many ids a day are held to report each once.」
const idsHeld = 4096

type reporter struct {
	mu        sync.Mutex
	now       func() time.Time
	perDay    int
	perCaller int
	day       string
	sent      int
	withheld  int
	ids       map[string]bool
	byCaller  map[callerKey]*caller
	send      func(*sentry.Event)
}

// 「[Opus 5.5] caller is what one caller reported today, and what was held back of it.」
type caller struct {
	sent     int
	withheld int
}

var (
	reportingMu sync.Mutex
	current     *reporter
)

// 「[Opus 5.5] Report starts the binary's Sentry client. An error event that did not come」
// 「[Opus 5.5] through Shown is dropped before it leaves; what else the binary sends is as」
// 「[Opus 5.5] its options say.」
func Report(r Reporting) error {
	if r.DSN == "" {
		return nil
	}
	if err := sentry.Init(r.client()); err != nil {
		return Wrap(err, "sentry did not start")
	}
	reportingMu.Lock()
	defer reportingMu.Unlock()
	current = newReporter(time.Now, r.PerDay, r.PerCaller, func(e *sentry.Event) { sentry.CaptureEvent(e) })
	return nil
}

// 「[Opus 5.5] client is the Sentry options this package starts its client with.」
func (r Reporting) client() sentry.ClientOptions {
	return sentry.ClientOptions{
		Dsn:         r.DSN,
		Environment: r.Environment,
		Release:     r.Release,
		ServerName:  r.ServerName,
		Debug:       r.Debug,
		EnableLogs:  r.Logs,
		// 「[Opus 5.5] The SDK reads the two apart: a rate with no EnableTracing sends nothing.」
		EnableTracing:    r.TracesSampleRate > 0,
		TracesSampleRate: r.TracesSampleRate,
		AttachStacktrace: true,
		SendDefaultPII:   false,
		HTTPTransport:    r.HTTP,
		Transport:        r.Transport,
		BeforeSend:       onlyShown,
	}
}

// 「[Opus 5.5] onlyShown lets an error event leave only when Shown made it.」
func onlyShown(event *sentry.Event, _ *sentry.EventHint) *sentry.Event {
	if event.Tags[shownTag] != "true" {
		return nil
	}
	return event
}

func newReporter(now func() time.Time, perDay, perCaller int, send func(*sentry.Event)) *reporter {
	return &reporter{now: now, perDay: perDay, perCaller: perCaller, ids: map[string]bool{}, byCaller: map[callerKey]*caller{}, send: send}
}

// 「[Opus 5.5] callerKey is the origin and the line of code that made the Error, as the two」
// 「[Opus 5.5] they are: an origin's name and a location may both hold a space.」
type callerKey struct{ source, location string }

func callerOfError(e Error) callerKey { return callerKey{e.Source(), e.Location()} }

// 「[Opus 5.5] String is the caller as Sentry's tag and WithheldBy say it.」
func (k callerKey) String() string { return k.source + " " + k.location }

// 「[Opus 5.5] today starts a new UTC day's counts when the day has turned. Called with r.mu held.」
func (r *reporter) today() {
	if day := r.now().UTC().Format(time.DateOnly); day != r.day {
		r.day, r.sent, r.withheld, r.ids, r.byCaller = day, 0, 0, map[string]bool{}, map[callerKey]*caller{}
	}
}

// 「[Opus 5.5] Shown reports the Error a person was shown, as they saw it. cause is the」
// 「[Opus 5.5] failure under it, whose stack says where in the code it came from. Once for」
// 「[Opus 5.5] its id, and while today's budget holds. It says whether the report left.」
func Shown(shown Error, cause error) bool {
	reportingMu.Lock()
	r := current
	reportingMu.Unlock()
	if r == nil {
		return false
	}
	// 「[Opus 5.5] The Error says what it is: info and warn are things a person was told,」
	// 「[Opus 5.5] error and panic are what went bad for them. Only those are reported.」
	if shown.w.Severity != Err && shown.w.Severity != Panic {
		return false
	}
	return r.shown(shown, cause)
}

func (r *reporter) shown(shown Error, cause error) bool {
	seen := shown.w
	r.mu.Lock()
	r.today()
	if seen.ID != "" && r.ids[seen.ID] {
		r.mu.Unlock()
		return false
	}
	who := callerOfError(shown)
	c := r.byCaller[who]
	if c == nil {
		c = &caller{}
		r.byCaller[who] = c
	}
	if r.sent >= r.perDay || (r.perCaller > 0 && c.sent >= r.perCaller) {
		r.withheld++
		c.withheld++
		r.mu.Unlock()
		return false
	}
	r.sent++
	c.sent++
	last := r.perCaller > 0 && c.sent == r.perCaller
	if seen.ID != "" && len(r.ids) < idsHeld {
		r.ids[seen.ID] = true
	}
	r.mu.Unlock()

	if cause == nil {
		cause = New(seen.Title)
	}
	event, extras := report.BuildSentryReport(cause)
	if event.Extra == nil {
		event.Extra = map[string]any{}
	}
	for k, v := range extras {
		event.Extra[k] = v
	}
	// 「[Opus 5.5] The issue reads as the person saw it: their title is its message.」
	event.Message = seen.Title
	event.Level = sentryLevel(seen.Severity)
	if event.Tags == nil {
		event.Tags = map[string]string{}
	}
	event.Tags["error_id"] = seen.ID
	event.Tags["surface"] = seen.Context.Surface
	if seen.Context.Region != "" {
		event.Tags["region"] = seen.Context.Region
	}
	event.Tags[shownTag] = "true"
	event.Tags["caller"] = who.String()
	if last {
		event.Tags[ceilingTag] = "this caller reports no more today; what it fails after this is counted, not sent"
	}
	if event.Contexts == nil {
		event.Contexts = map[string]sentry.Context{}
	}
	event.Contexts["shown"] = sentry.Context{
		"title":   seen.Title,
		"why":     shown.Why(),
		"trace":   shown.Trace(),
		"surface": seen.Context.Surface,
		"region":  seen.Context.Region,
		"at":      seen.At,
		"source":  shown.Source(),
		"raw":     seen.Raw,
	}
	r.send(event)
	return true
}

func sentryLevel(s Severity) sentry.Level {
	switch s {
	case Info:
		return sentry.LevelInfo
	case Warn:
		return sentry.LevelWarning
	case Panic:
		return sentry.LevelFatal
	}
	return sentry.LevelError
}

// 「[Opus 5.5] Withheld is how many failures today's budget held back.」
func Withheld() int {
	reportingMu.Lock()
	r := current
	reportingMu.Unlock()
	if r == nil {
		return 0
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.withheld
}

// 「[Opus 5.5] WithheldBy is how many failures today's ceilings held back, by caller:」
// 「[Opus 5.5] the origin and the line of code that made them.」
func WithheldBy() map[string]int {
	reportingMu.Lock()
	r := current
	reportingMu.Unlock()
	if r == nil {
		return nil
	}
	return r.withheldBy()
}

func (r *reporter) withheldBy() map[string]int {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.today()
	held := map[string]int{}
	for who, c := range r.byCaller {
		if c.withheld > 0 {
			held[who.String()] += c.withheld
		}
	}
	return held
}

// 「[Opus 5.5] Flush waits up to timeout for what was reported to leave.」
func Flush(timeout time.Duration) bool { return sentry.Flush(timeout) }
