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
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"path"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/cockroachdb/errors/report"
	"github.com/getsentry/sentry-go"
)

// 「[Opus 5.5] Reporting is how a binary reports what a person was shown.」
type Reporting struct {
	// "so what if that dsn is our own node, and it forwards?"
	// "no, im saying, it sits next to it, as a 2nd dsn, and we still send to sentry if we cant send to the node"
	// 「[Opus 5.5] Node is the DSN of the node that keeps every error. What a person was shown goes」
	// 「[Opus 5.5] there first, whole and without a budget; it goes to DSN only when the node did」
	// 「[Opus 5.5] not take it. Empty sends to DSN alone.」
	Node string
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
	// "QNTX can distribute error sentry projects because everything gets sent there anyways"
	// 「[Opus 5.5] Projects is where an Error of a source goes instead of DSN: its own Sentry project.」
	// 「[Opus 5.5] An Error whose source has none goes to DSN. One budget holds for all of them.」
	Projects map[string]string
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
	// 「[Opus 5.5] projects sends an Error of a source to its own project; a source not in it goes by send.」
	projects map[string]func(*sentry.Event)
	// 「[Opus 5.5] toNode hands one event to the node and says whether the node took it; nil is no node.」
	toNode func(*sentry.Event) bool
	// 「[Opus 5.5] goes runs a hand-over to the node away from the one who showed the Error.」
	goes func(func())
	// 「[Opus 5.5] handing holds a place for each hand-over under way.」
	handing chan struct{}
}

// 「[Opus 5.5] nodeHandings is how many hand-overs to the node may be under way at once. Past」
// 「[Opus 5.5] it the node is not keeping up, and the event goes to Sentry, as when it is down.」
const nodeHandings = 64

// 「[Opus 5.5] nodeWaited is how long a hand-over waits for the node to answer.」
const nodeWaited = 5 * time.Second

// 「[Opus 5.5] caller is what one caller reported today, and what was held back of it.」
type caller struct {
	sent     int
	withheld int
}

var (
	reportingMu sync.Mutex
	current     *reporter
	// 「[Opus 5.5] projectClients are the clients of Reporting.Projects, flushed with the binary's own.」
	projectClients []*sentry.Client
)

// 「[Opus 5.5] Report starts the binary's Sentry client. An error event that did not come」
// 「[Opus 5.5] through Shown is dropped before it leaves; what else the binary sends is as」
// 「[Opus 5.5] its options say.」
func Report(r Reporting) error {
	if r.DSN == "" && r.Node == "" {
		return nil
	}
	if r.DSN != "" {
		if err := sentry.Init(r.client()); err != nil {
			return Wrap(err, "sentry did not start")
		}
	}
	made := newReporter(time.Now, r.PerDay, r.PerCaller, func(e *sentry.Event) { sentry.CaptureEvent(e) })
	var clients []*sentry.Client
	for source, dsn := range r.Projects {
		if dsn == "" {
			continue
		}
		options := r.client()
		options.Dsn = dsn
		// 「[Opus 5.5] A project of a source is sent its Errors, and nothing else of this binary.」
		options.EnableLogs, options.EnableTracing, options.TracesSampleRate = false, false, 0
		client, err := sentry.NewClient(options)
		if err != nil {
			return Wrapf(err, "the Sentry project of %s did not start", source)
		}
		hub := sentry.NewHub(client, sentry.NewScope())
		made.projects[source] = func(e *sentry.Event) { hub.CaptureEvent(e) }
		clients = append(clients, client)
	}
	if r.Node != "" {
		toNode, err := r.nodeSender()
		if err != nil {
			return err
		}
		made.toNode = toNode
	}
	reportingMu.Lock()
	defer reportingMu.Unlock()
	current = made
	projectClients = clients
	return nil
}

// 「[Opus 5.5] nodeSender posts one event to the node as an envelope, the way Sentry's own」
// 「[Opus 5.5] transport would, and says whether the node took it: a 2xx in time.」
func (r Reporting) nodeSender() (func(*sentry.Event) bool, error) {
	dsn, err := sentry.NewDsn(r.Node)
	if err != nil {
		return nil, Wrap(err, "the node's DSN is no DSN")
	}
	to := dsn.GetAPIURL().String()
	auth := "Sentry sentry_version=7, sentry_client=sacred-error, sentry_key=" + dsn.GetPublicKey()
	client := &http.Client{Transport: r.HTTP}
	return func(event *sentry.Event) bool {
		if event.Environment == "" {
			event.Environment = r.Environment
		}
		if event.Release == "" {
			event.Release = r.Release
		}
		if event.ServerName == "" {
			event.ServerName = r.ServerName
		}
		if event.Timestamp.IsZero() {
			event.Timestamp = time.Now().UTC()
		}
		said, err := json.Marshal(event)
		if err != nil {
			return false
		}
		var envelope bytes.Buffer
		header, _ := json.Marshal(map[string]string{"dsn": r.Node, "sent_at": time.Now().UTC().Format(time.RFC3339Nano)})
		item, _ := json.Marshal(map[string]any{"type": "event", "length": len(said)})
		envelope.Write(header)
		envelope.WriteByte('\n')
		envelope.Write(item)
		envelope.WriteByte('\n')
		envelope.Write(said)
		envelope.WriteByte('\n')
		ctx, cancel := context.WithTimeout(context.Background(), nodeWaited)
		defer cancel()
		request, err := http.NewRequestWithContext(ctx, http.MethodPost, to, &envelope)
		if err != nil {
			return false
		}
		request.Header.Set("Content-Type", "application/x-sentry-envelope")
		request.Header.Set("X-Sentry-Auth", auth)
		answer, err := client.Do(request)
		if err != nil {
			return false
		}
		answer.Body.Close()
		return answer.StatusCode >= 200 && answer.StatusCode < 300
	}, nil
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
	return &reporter{now: now, perDay: perDay, perCaller: perCaller, ids: map[string]bool{}, byCaller: map[callerKey]*caller{}, send: send,
		projects: map[string]func(*sentry.Event){},
		goes:     func(f func()) { go f() }, handing: make(chan struct{}, nodeHandings)}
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
	return ShownBy(shown, cause, Sender{})
}

// 「[Claude] Sender is what the binary that made an Error says of itself, where another binary hands」
// 「[Claude] the Error on: the node, which reports what laye and the island sent it. An empty field is」
// 「[Claude] the reporting binary's own.」
type Sender struct{ Environment, Release, ServerName string }

// 「[Claude] ShownBy reports an Error the way Shown does, under what its sender says of itself:」
// 「[Claude] Sentry is told the sender's environment and release, not the binary that handed it on.」
func ShownBy(shown Error, cause error, by Sender) bool {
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
	return r.shownBy(shown, cause, by)
}

func (r *reporter) shown(shown Error, cause error) bool { return r.shownBy(shown, cause, Sender{}) }

func (r *reporter) shownBy(shown Error, cause error, by Sender) bool {
	seen := shown.w
	r.mu.Lock()
	r.today()
	if seen.ID != "" && r.ids[seen.ID] {
		r.mu.Unlock()
		return false
	}
	if seen.ID != "" && len(r.ids) < idsHeld {
		r.ids[seen.ID] = true
	}
	r.mu.Unlock()

	event := shownEvent(shown, cause)
	by.on(event)
	if r.toNode == nil {
		return r.toSentry(shown, event)
	}
	select {
	case r.handing <- struct{}{}:
	default:
		return r.toSentry(shown, event)
	}
	r.goes(func() {
		defer func() { <-r.handing }()
		if !r.toNode(event) {
			r.toSentry(shown, event)
		}
	})
	return true
}

// 「[Opus 5.5] toSentry sends to Sentry within today's budget and the caller's ceiling, and」
// 「[Opus 5.5] counts what they hold back. It says whether it sent.」
func (r *reporter) toSentry(shown Error, event *sentry.Event) bool {
	who := callerOfError(shown)
	r.mu.Lock()
	r.today()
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
	r.mu.Unlock()
	if last {
		event.Tags[ceilingTag] = "this caller reports no more today; what it fails after this is counted, not sent"
	}
	if project := r.projects[shown.Source()]; project != nil {
		project(event)
	} else {
		r.send(event)
	}
	return true
}

// 「[Claude] on puts what the sender says of itself on its event. A field left empty is filled by the」
// 「[Claude] client that sends it, with the reporting binary's own.」
func (by Sender) on(event *sentry.Event) {
	if by.Environment != "" {
		event.Environment = by.Environment
	}
	if by.Release != "" {
		event.Release = by.Release
	}
	if by.ServerName != "" {
		event.ServerName = by.ServerName
	}
}

// 「[Opus 5.5] shownEvent is the Error as a person saw it, as one Sentry event.」
func shownEvent(shown Error, cause error) *sentry.Event {
	seen := shown.w
	var event *sentry.Event
	extras := map[string]any{}
	if cause != nil {
		event, extras = report.BuildSentryReport(cause)
	} else {
		event = madeEvent(shown)
	}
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
	event.Tags["caller"] = callerOfError(shown).String()
	event.Fingerprint = fingerprint(shown)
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
	return event
}

// 「[Claude] madeEvent is an Error shown with no cause under it: the Error is the exception, and the」
// 「[Claude] line of code that made it is its one frame. A stack taken here would be the stack of」
// 「[Claude] whoever reports it, which for the node handing on laye's Error is this file's own line.」
func madeEvent(shown Error) *sentry.Event {
	event := sentry.NewEvent()
	why := shown.Why()
	if why == "" {
		why = shown.w.Title
	}
	exception := sentry.Exception{Type: shown.w.Title, Value: why}
	if frame, located := frameAt(shown.Location()); located {
		exception.Stacktrace = &sentry.Stacktrace{Frames: []sentry.Frame{frame}}
	}
	event.Exception = []sentry.Exception{exception}
	return event
}

// 「[Claude] frameAt is a location as one frame. Go says a function and its line; Rust and TypeScript」
// 「[Claude] say a file, its line and its column. A location that names no line is no frame.」
func frameAt(location string) (sentry.Frame, bool) {
	at := locatedAt.FindStringSubmatch(location)
	if at == nil {
		return sentry.Frame{}, false
	}
	line, _ := strconv.Atoi(at[2])
	frame := sentry.Frame{Lineno: line, InApp: true}
	if at[3] != "" {
		frame.Colno, _ = strconv.Atoi(at[3])
	}
	if sourceFile[path.Ext(at[1])] {
		frame.Filename, frame.AbsPath = at[1], at[1]
	} else {
		frame.Function = at[1]
	}
	return frame, true
}

var (
	locatedAt = regexp.MustCompile(`^(.+?):(\d+)(?::(\d+))?$`)
	// 「[Claude] The files an Error's maker names by their extension: any other location is a function.」
	sourceFile = map[string]bool{".go": true, ".rs": true, ".ts": true, ".tsx": true, ".js": true, ".mjs": true,
		".swift": true, ".d": true, ".elm": true}
)

// "So it's not a Sentry issue, it's how we do it."
// 「[Opus 5.6] fingerprint is what makes two reports one issue: where the person saw it, the function」
// 「[Opus 5.6] that made it, and its title with what differs each time taken out. Without one Sentry」
// 「[Opus 5.6] groups by stack, and an Error shown with no cause has this package's own.」
func fingerprint(shown Error) []string {
	who := callerOfError(shown)
	// 「[Opus 5.6] The line moves with every edit above it; the function stays.」
	// 「[Claude] Rust and TypeScript say a file, its line and its column: both go, and the file stays.」
	who.location = callerLine.ReplaceAllString(who.location, "")
	return []string{shown.w.Context.Surface, shown.w.Context.Region, who.String(), sameEachTime(shown.w.Title)}
}

var (
	callerLine = regexp.MustCompile(`(:\d+){1,2}$`)
	// 「[Opus 5.6] What is kept as it is, a repository's name and the HTTP status that was answered, or」
	// 「[Opus 5.6] else a word, with the hyphens and underscores of an id and the points of a number.」
	piece = regexp.MustCompile(`(/repos/[^/\s]+/[^/\s?]+|\b(?:answered|HTTP) [1-5]\d\d\b)|[\pL\pN_-]+(?:\.\d[\pL\pN_-]*)*`)
	// 「[Opus 5.6] A job's id, JB-FILESREA-PROCES--GLDB8CJ9, whose random part may hold no digit.」
	capitalsID = regexp.MustCompile(`^[A-Z0-9]+(-+[A-Z0-9]+)+$`)
)

// 「[Opus 5.6] sameEachTime is a title with each id, count and duration in it as #. Only the」
// 「[Opus 5.6] fingerprint reads it: the title itself is reported whole.」
func sameEachTime(title string) string {
	var same strings.Builder
	end := 0
	for _, at := range piece.FindAllStringSubmatchIndex(title, -1) {
		same.WriteString(title[end:at[0]])
		found := title[at[0]:at[1]]
		if kept := at[2] >= 0; !kept && (strings.ContainsAny(found, "0123456789") || capitalsID.MatchString(found)) {
			found = "#"
		}
		same.WriteString(found)
		end = at[1]
	}
	same.WriteString(title[end:])
	return same.String()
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
func Flush(timeout time.Duration) bool {
	reportingMu.Lock()
	clients := projectClients
	reportingMu.Unlock()
	flushed := sentry.Flush(timeout)
	for _, client := range clients {
		flushed = client.Flush(timeout) && flushed
	}
	return flushed
}
