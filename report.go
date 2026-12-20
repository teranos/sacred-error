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
	// 「[Opus 5.5] send sends to the binary's own Sentry and says whether Sentry took it; nil is none.」
	send func(*sentry.Event) bool
	// 「[Opus 5.5] projects sends an Error of a source to its own project; a source not in it goes by send.」
	projects map[string]func(*sentry.Event) bool
	// 「[Opus 5.5] clients are the Sentry clients send and projects capture through, and Flush drains: the same ones.」
	clients []*sentry.Client
	// 「[Opus 5.5] toNode hands one event to the node and says whether the node took it; nil is no node.」
	toNode func(*sentry.Event) bool
	// 「[Opus 5.5] goes runs a hand-over away from the one who showed the Error.」
	goes func(func())
	// 「[Opus 5.5] handing holds a place for each hand-over under way.」
	handing chan struct{}
	// 「[Opus 5.5] under is the hand-overs under way, for Flush to wait them out: a binary that」
	// 「[Opus 5.5] ends, or a Lambda frozen once it has answered, would otherwise drop what it handed.」
	under *handOvers
}

// 「[Opus 5.5] handings is how many hand-overs may be under way at once. Past it neither the」
// 「[Opus 5.5] node nor Sentry is keeping up: the Error is lost, Shown says so, and Flush does.」
const handings = 64

// 「[Opus 5.5] answerWaited is how long one hand-over waits for the node, or Sentry, to answer.」
const answerWaited = 5 * time.Second

// 「[Opus 5.5] caller is what one caller reported today, and what was held back of it.」
type caller struct {
	sent     int
	withheld int
}

var (
	reportingMu sync.Mutex
	current     *reporter
	// 「[Opus 5.5] retired are reporters a later Report took the place of, drained by Flush until they hold nothing.」
	retired []*reporter
)

// 「[Opus 5.5] Report starts the binary's Sentry client. An error event that did not come」
// 「[Opus 5.5] through Shown is dropped before it leaves; what else the binary sends is as」
// 「[Opus 5.5] its options say.」
func Report(r Reporting) error {
	if r.DSN == "" && r.Node == "" {
		return nil
	}
	// 「[Opus 5.5] A binary that names only a node has no Sentry of its own to send by.」
	made := newReporter(time.Now, r.PerDay, r.PerCaller, nil)
	if r.DSN != "" {
		answer, err := r.answering(r.DSN)
		if err != nil {
			return Wrap(err, "the DSN is no DSN")
		}
		options := r.client()
		options.Transport = answer
		if err := sentry.Init(options); err != nil {
			return Wrap(err, "sentry did not start")
		}
		own := sentry.CurrentHub().Client()
		made.send = capturing(own, answer, func() *sentry.Scope { return sentry.CurrentHub().Scope() })
		made.clients = append(made.clients, own)
	}
	for source, dsn := range r.Projects {
		if dsn == "" {
			continue
		}
		answer, err := r.answering(dsn)
		if err != nil {
			return Wrapf(err, "the Sentry project of %s is no DSN", source)
		}
		options := r.client()
		options.Dsn = dsn
		options.Transport = answer
		// 「[Opus 5.5] A project of a source is sent its Errors, and nothing else of this binary.」
		options.EnableLogs, options.EnableTracing, options.TracesSampleRate = false, false, 0
		client, err := sentry.NewClient(options)
		if err != nil {
			return Wrapf(err, "the Sentry project of %s did not start", source)
		}
		scope := sentry.NewScope()
		made.projects[source] = capturing(client, answer, func() *sentry.Scope { return scope })
		made.clients = append(made.clients, client)
	}
	if r.Node != "" {
		toNode, err := r.poster(r.Node)
		if err != nil {
			return Wrap(err, "the node's DSN is no DSN")
		}
		made.toNode = toNode
	}
	reportingMu.Lock()
	defer reportingMu.Unlock()
	// 「[Opus 5.5] What the reporter before took is still drained: its clients and its hand-overs are its own.」
	if current != nil {
		retired = append(retired, current)
	}
	current = made
	return nil
}

// 「[Opus 5.5] answering sends what Shown made to Sentry itself and keeps, for each event, whether」
// 「[Opus 5.5] Sentry took it: a queue that drops an event says nothing of which. What else the」
// 「[Opus 5.5] client sends goes by inner. A client with a Transport of its own sends each event to」
// 「[Opus 5.5] it while CaptureEvent runs, so what was kept is there once CaptureEvent returns.」
type answering struct {
	inner sentry.Transport
	// 「[Opus 5.5] post is nil when a test's Transport takes the place of sending.」
	post func(*sentry.Event) bool
	mu   sync.Mutex
	took map[sentry.EventID]bool
}

func (r Reporting) answering(dsn string) (*answering, error) {
	answer := &answering{took: map[sentry.EventID]bool{}}
	if r.Transport != nil {
		answer.inner = r.Transport
		return answer, nil
	}
	post, err := r.poster(dsn)
	if err != nil {
		return nil, err
	}
	answer.inner, answer.post = sentry.NewHTTPTransport(), post
	return answer, nil
}

func (a *answering) Configure(options sentry.ClientOptions) { a.inner.Configure(options) }

func (a *answering) SendEvent(event *sentry.Event) {
	if event.Tags[shownTag] != "true" {
		a.inner.SendEvent(event)
		return
	}
	took := true
	if a.post == nil {
		// 「[Opus 5.5] A test's Transport is where it is sent, and takes what it is given.」
		a.inner.SendEvent(event)
	} else {
		took = a.post(event)
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	a.took[event.EventID] = took
}

// 「[Opus 5.5] taken says, once, whether Sentry took the event of id: nil is one the client did not send.」
func (a *answering) taken(id *sentry.EventID) bool {
	if id == nil {
		return false
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	took := a.took[*id]
	delete(a.took, *id)
	return took
}

func (a *answering) Flush(timeout time.Duration) bool { return a.inner.Flush(timeout) }

func (a *answering) FlushWithContext(ctx context.Context) bool { return a.inner.FlushWithContext(ctx) }

func (a *answering) Close() { a.inner.Close() }

// 「[Opus 5.5] capturing sends an event through client, as scope says, and says whether Sentry took it.」
func capturing(client *sentry.Client, answer *answering, scope func() *sentry.Scope) func(*sentry.Event) bool {
	return func(event *sentry.Event) bool {
		return answer.taken(client.CaptureEvent(event, nil, scope()))
	}
}

// 「[Opus 5.5] poster posts one event to a DSN as an envelope, the way Sentry's own transport」
// 「[Opus 5.5] would, and says whether it was taken: a 2xx in time.」
func (r Reporting) poster(to string) (func(*sentry.Event) bool, error) {
	dsn, err := sentry.NewDsn(to)
	if err != nil {
		return nil, err
	}
	at := dsn.GetAPIURL().String()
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
		header, _ := json.Marshal(map[string]string{"event_id": string(event.EventID), "dsn": to, "sent_at": time.Now().UTC().Format(time.RFC3339Nano)})
		item, _ := json.Marshal(map[string]any{"type": "event", "length": len(said)})
		envelope.Write(header)
		envelope.WriteByte('\n')
		envelope.Write(item)
		envelope.WriteByte('\n')
		envelope.Write(said)
		envelope.WriteByte('\n')
		ctx, cancel := context.WithTimeout(context.Background(), answerWaited)
		defer cancel()
		request, err := http.NewRequestWithContext(ctx, http.MethodPost, at, &envelope)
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

func newReporter(now func() time.Time, perDay, perCaller int, send func(*sentry.Event) bool) *reporter {
	return &reporter{now: now, perDay: perDay, perCaller: perCaller, ids: map[string]bool{}, byCaller: map[callerKey]*caller{}, send: send,
		projects: map[string]func(*sentry.Event) bool{},
		goes:     func(f func()) { go f() }, handing: make(chan struct{}, handings), under: newHandOvers()}
}

// 「[Opus 5.5] handOvers numbers each hand-over in the order it began, and keeps those neither the」
// 「[Opus 5.5] node nor Sentry took until a Flush has said them. Every Flush waiting when one is lost」
// 「[Opus 5.5] says it: one Flush does not take it from another.」
type handOvers struct {
	mu   sync.Mutex
	next uint64
	// 「[Opus 5.5] under is the hand-overs under way, by number.」
	under map[uint64]bool
	// 「[Opus 5.5] lost is the numbers not taken that a Flush still waiting, or yet to come, is to say.」
	lost []uint64
	// 「[Opus 5.5] said is where the last Flush that returned stopped: every number below it was said.」
	said uint64
	// 「[Opus 5.5] waiting is, for each number a Flush waiting says losses from, how many wait from it.」
	waiting map[uint64]int
	// 「[Opus 5.5] changed is closed when a hand-over ends.」
	changed chan struct{}
}

func newHandOvers() *handOvers {
	return &handOvers{under: map[uint64]bool{}, waiting: map[uint64]int{}, changed: make(chan struct{})}
}

func (h *handOvers) begin() uint64 {
	h.mu.Lock()
	defer h.mu.Unlock()
	n := h.next
	h.next++
	h.under[n] = true
	return n
}

// 「[Opus 5.5] lose is one lost before it was handed over.」
func (h *handOvers) lose() {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.lost = append(h.lost, h.next)
	h.next++
}

func (h *handOvers) end(n uint64, taken bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.under, n)
	if !taken {
		h.lost = append(h.lost, n)
	}
	close(h.changed)
	h.changed = make(chan struct{})
}

// 「[Opus 5.5] waited waits up to timeout for every hand-over begun before it was called, and says」
// 「[Opus 5.5] whether each was taken since the last Flush that returned. What begins while it waits」
// 「[Opus 5.5] is the next Flush's; one that gives up says nothing was taken and leaves its losses to the next.」
func (h *handOvers) waited(timeout time.Duration) bool {
	h.mu.Lock()
	from, upto := h.said, h.next
	h.waiting[from]++
	h.mu.Unlock()
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	for {
		h.mu.Lock()
		if !h.underBefore(upto) {
			taken := !h.lostIn(from, upto)
			h.said = max(h.said, upto)
			h.leave(from)
			h.mu.Unlock()
			return taken
		}
		changed := h.changed
		h.mu.Unlock()
		select {
		case <-changed:
		case <-timer.C:
			h.mu.Lock()
			h.leave(from)
			h.mu.Unlock()
			return false
		}
	}
}

// 「[Opus 5.5] underBefore is whether one begun before upto is under way. Called with h.mu held.」
func (h *handOvers) underBefore(upto uint64) bool {
	for n := range h.under {
		if n < upto {
			return true
		}
	}
	return false
}

// 「[Opus 5.5] lostIn is whether one numbered from up to upto was lost. Called with h.mu held.」
func (h *handOvers) lostIn(from, upto uint64) bool {
	for _, n := range h.lost {
		if n >= from && n < upto {
			return true
		}
	}
	return false
}

// 「[Opus 5.5] leave lets go of a Flush that waited from, and of every loss no Flush is left to say.」
// 「[Opus 5.5] Called with h.mu held.」
func (h *handOvers) leave(from uint64) {
	h.waiting[from]--
	if h.waiting[from] == 0 {
		delete(h.waiting, from)
	}
	keep := h.said
	for n := range h.waiting {
		keep = min(keep, n)
	}
	kept := h.lost[:0]
	for _, n := range h.lost {
		if n >= keep {
			kept = append(kept, n)
		}
	}
	h.lost = kept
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
// 「[Opus 5.5] its id, and while today's budget holds. It says whether the report was handed」
// 「[Opus 5.5] on; Flush says whether it left.」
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
	if seen.ID != "" && len(r.ids) < idsHeld {
		r.ids[seen.ID] = true
	}
	r.mu.Unlock()

	event := shownEvent(shown, cause)
	select {
	case r.handing <- struct{}{}:
	default:
		// 「[Opus 5.5] Neither the node nor Sentry is keeping up: it is lost, and Flush says so.」
		r.under.lose()
		return false
	}
	// 「[Opus 5.5] With no node, Sentry is all there is, and its budget is said now.」
	if r.toNode == nil && !r.admit(shown, event) {
		<-r.handing
		return false
	}
	n := r.under.begin()
	r.goes(func() {
		taken := false
		defer func() { r.under.end(n, taken) }()
		defer func() { <-r.handing }()
		if r.toNode == nil {
			taken = r.toSentry(shown, event)
			return
		}
		taken = r.toNode(event) || (r.admit(shown, event) && r.toSentry(shown, event))
	})
	return true
}

// 「[Opus 5.5] toSentry sends to the project of the Error's source, or the binary's own Sentry,」
// 「[Opus 5.5] and says whether Sentry took it.」
func (r *reporter) toSentry(shown Error, event *sentry.Event) bool {
	if project := r.projects[shown.Source()]; project != nil {
		return project(event)
	}
	return r.send(event)
}

// 「[Opus 5.5] admit counts one report to Sentry within today's budget and the caller's ceiling,」
// 「[Opus 5.5] or what they hold back. It says whether it may be sent.」
func (r *reporter) admit(shown Error, event *sentry.Event) bool {
	// 「[Opus 5.5] Sentry takes it only where the binary has a client for it: its own, or its source's project's.」
	if r.send == nil && r.projects[shown.Source()] == nil {
		return false
	}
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
	return true
}

// 「[Opus 5.5] shownEvent is the Error as a person saw it, as one Sentry event.」
func shownEvent(shown Error, cause error) *sentry.Event {
	seen := shown.w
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
	event.Tags["caller"] = callerOfError(shown).String()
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

// 「[Opus 5.5] Flush waits up to timeout for what was reported to leave, and says whether all of it did:」
// 「[Opus 5.5] of this reporter and of every one a later Report took the place of.」
func Flush(timeout time.Duration) bool {
	reportingMu.Lock()
	reporters := append([]*reporter{}, retired...)
	if current != nil {
		reporters = append(reporters, current)
	}
	reportingMu.Unlock()
	if len(reporters) == 0 {
		return sentry.Flush(timeout)
	}
	left := make([]bool, len(reporters))
	var flushing sync.WaitGroup
	for i, r := range reporters {
		flushing.Add(1)
		go func() {
			defer flushing.Done()
			left[i] = r.flush(timeout)
		}()
	}
	flushing.Wait()
	all := true
	drained := map[*reporter]bool{}
	for i, r := range reporters {
		all = all && left[i]
		drained[r] = left[i]
	}
	reportingMu.Lock()
	defer reportingMu.Unlock()
	var still []*reporter
	for _, r := range retired {
		if !drained[r] {
			still = append(still, r)
		}
	}
	retired = still
	return all
}

// 「[Opus 5.5] flush waits out the hand-overs while every client drains what else it holds, each」
// 「[Opus 5.5] with the whole timeout: a slow node takes no time from them.」
func (r *reporter) flush(timeout time.Duration) bool {
	drained := make([]bool, len(r.clients))
	var draining sync.WaitGroup
	for i, client := range r.clients {
		draining.Add(1)
		go func() {
			defer draining.Done()
			drained[i] = client.Flush(timeout)
		}()
	}
	left := r.under.waited(timeout)
	draining.Wait()
	for _, d := range drained {
		left = left && d
	}
	return left
}
