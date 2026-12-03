package sacred

// 「[Opus 5.5] An Error in the shape of proto/sacred/error/v1/error.proto, read beside the one」
// 「[Opus 5.5] before it. It is passed on in the shape it arrived in, whole: a member this」
// 「[Opus 5.5] package does not read yet is still there.」

import (
	"encoding/json"
	"maps"
	"math"
	"slices"
	"strings"
	"time"
)

// 「[Opus 5.5] Link is one thing said, by whom, and from which line of code.」
type Link struct {
	Source   string `json:"source,omitempty"`
	Location string `json:"location,omitempty"`
	Message  string `json:"message,omitempty"`
}

type links struct{ chain, before, passed []Link }

var severities = map[string]Severity{
	"SEVERITY_INFO":  Info,
	"SEVERITY_WARN":  Warn,
	"SEVERITY_ERROR": Err,
	"SEVERITY_PANIC": Panic,
}

// 「[Opus 5.5] The members read of each object, as read and inside are for the shape before.」
var (
	readDefined = map[string][]string{
		"":       {"id", "severity", "at", "code", "title", "surface", "chain", "before", "passed", "region", "anchor", "path", "raw", "call"},
		"link":   {"source", "location", "message"},
		"code":   {"domain", "reason"},
		"anchor": {"x", "y"},
	}
	insideDefined = map[string]map[string]string{
		"": {"chain": "link", "before": "link", "passed": "link", "code": "code", "anchor": "anchor"},
	}
)

func (e *Error) readDefined(b []byte, present map[string]json.RawMessage) error {
	if twice := repeated(b, readDefined, insideDefined); twice != "" {
		return Newf("%s is there twice", twice)
	}
	var w wire
	var severity, at string
	for name, into := range map[string]any{
		"id": &w.ID, "severity": &severity, "at": &at, "title": &w.Title, "surface": &w.Context.Surface,
		"region": &w.Context.Region, "path": &w.Path, "raw": &w.Raw, "call": &w.FFICall,
	} {
		if err := unmarshalIfThere(present, name, into); err != nil {
			return err
		}
	}
	w.Severity = severities[severity]
	if said, there := present["at"]; there && string(said) != "null" {
		if !aTime(at) {
			return New("at is not a time")
		}
	}
	w.At = at

	var code, anchor map[string]json.RawMessage
	if err := unmarshalIfThere(present, "code", &code); err != nil {
		return err
	}
	if code != nil {
		w.Code = &Code{}
		if err := unmarshalIfThere(code, "domain", &w.Code.Domain); err != nil {
			return err
		}
		if err := unmarshalIfThere(code, "reason", &w.Code.Reason); err != nil {
			return err
		}
	}
	if err := unmarshalIfThere(present, "anchor", &anchor); err != nil {
		return err
	}
	if anchor != nil {
		w.Context.Anchor = &Anchor{}
		if err := unmarshalIfThere(anchor, "x", &w.Context.Anchor.X); err != nil {
			return err
		}
		if err := unmarshalIfThere(anchor, "y", &w.Context.Anchor.Y); err != nil {
			return err
		}
	}

	var l links
	for name, into := range map[string]*[]Link{"chain": &l.chain, "before": &l.before, "passed": &l.passed} {
		var given []map[string]json.RawMessage
		if err := unmarshalIfThere(present, name, &given); err != nil {
			return err
		}
		for _, members := range given {
			if members == nil {
				return Newf("%s holds what is no link", name)
			}
			var link Link
			for member, said := range map[string]*string{"source": &link.Source, "location": &link.Location, "message": &link.Message} {
				if err := unmarshalIfThere(members, member, said); err != nil {
					return err
				}
			}
			*into = append(*into, link)
		}
	}

	if why := w.unmade(); why != "" {
		return New(why)
	}
	*e = Error{w: w, given: present, links: l}
	return nil
}

// 「[Opus 5.5] Chain is why: outermost first, root cause last. In the shape before, the why is」
// 「[Opus 5.5] one link, word for word.」
func (e Error) Chain() []Link {
	if e.given != nil {
		return append([]Link(nil), e.links.chain...)
	}
	link := Link{Source: e.w.Source, Location: e.w.Location, Message: e.w.Why}
	if link == (Link{}) {
		return nil
	}
	return []Link{link}
}

// 「[Opus 5.5] Before is what led up to it. The shape before does not say which of its trace」
// 「[Opus 5.5] came afterwards, so all of it is here.」
func (e Error) Before() []Link {
	if e.given != nil {
		return append([]Link(nil), e.links.before...)
	}
	var before []Link
	for _, line := range e.w.Trace {
		before = append(before, Link{Message: line})
	}
	if e.w.RawStderr != "" {
		before = append(before, Link{Source: "stderr", Message: e.w.RawStderr})
	}
	if e.w.JSStack != "" {
		before = append(before, Link{Source: "js_stack", Message: e.w.JSStack})
	}
	if e.w.At != "" && !aTime(e.w.At) {
		before = append(before, Link{Source: "at", Message: e.w.At})
	}
	if e.w.RequiresReload && e.w.Code != nil {
		before = append(before, reloads)
	}
	return before
}

// 「[Opus 5.5] Passed is each layer it crossed afterwards.」
func (e Error) Passed() []Link { return append([]Link(nil), e.links.passed...) }

// 「[Opus 5.5] Why is the chain's words in one line, outermost first.」
func (e Error) Why() string {
	if e.given == nil {
		return e.w.Why
	}
	return strings.Join(messages(e.links.chain), ": ")
}

// 「[Opus 5.5] Trace is the words of what led up to it and then of each layer it crossed.」
func (e Error) Trace() []string {
	if e.given == nil {
		return append([]string(nil), e.w.Trace...)
	}
	return append(messages(e.links.before), messages(e.links.passed)...)
}

// 「[Opus 5.5] Source is who says the outermost link.」
func (e Error) Source() string {
	if e.given == nil {
		return e.w.Source
	}
	if len(e.links.chain) == 0 {
		return ""
	}
	return e.links.chain[0].Source
}

// 「[Opus 5.5] Location is the line of code of the outermost link.」
func (e Error) Location() string {
	if e.given == nil {
		return e.w.Location
	}
	if len(e.links.chain) == 0 {
		return ""
	}
	return e.links.chain[0].Location
}

func messages(of []Link) []string {
	var said []string
	for _, link := range of {
		said = append(said, link.Message)
	}
	return said
}

// 「[Opus 5.5] passedBy is e with link after what it already passed. What was there is kept as」
// 「[Opus 5.5] it came, members this package does not read among it.」
func (e Error) passedBy(link Link) Error {
	var passed []json.RawMessage
	if err := unmarshalIfThere(e.given, "passed", &passed); err != nil {
		panic(err) // 「[Opus 5.5] it was read as a list when it arrived」
	}
	return e.with("passed", append(passed, written(link)), func(to *Error) {
		to.links.passed = append(append([]Link(nil), e.links.passed...), link)
	})
}

func (e Error) with(member string, value any, change func(*Error)) Error {
	e.given = maps.Clone(e.given)
	e.given[member] = written(value)
	change(&e)
	return e
}

func written(value any) json.RawMessage {
	b, err := json.Marshal(value)
	if err != nil {
		panic(err) // 「[Opus 5.5] text, numbers and what was already JSON」
	}
	return b
}

// 「[Opus 5.5] Reload is the code of an Error a person gets past by reloading the page.」
var Reload = Code{Domain: "laye", Reason: "RELOAD_REQUIRED"}

// 「[Opus 5.5] RequiresReload is whether reloading the page is what gets past it.」
func (e Error) RequiresReload() bool {
	if e.given == nil {
		return e.w.RequiresReload
	}
	return e.w.Code != nil && *e.w.Code == Reload || slices.Contains(e.links.before, reloads)
}

// 「[Opus 5.5] reloads stands in before of an Error that has a code of its own and needs the reload.」
var reloads = Link{Source: "requires_reload", Message: "true"}

func finite(at Anchor) bool {
	return !math.IsNaN(at.X) && !math.IsInf(at.X, 0) && !math.IsNaN(at.Y) && !math.IsInf(at.Y, 0)
}

func aTime(at string) bool {
	_, err := time.Parse(time.RFC3339Nano, at)
	return err == nil
}

// 「[Opus 5.5] Defined is e in the shape of error.proto, and e itself when it is in it. What the」
// 「[Opus 5.5] shape has no field for stands in before.」
func (e Error) Defined() Error {
	if e.given != nil || e.w.unmade() != "" {
		return e
	}
	said := map[string]any{"id": e.w.ID, "title": e.w.Title, "surface": e.w.Context.Surface}
	for label, severity := range severities {
		if severity == e.w.Severity {
			said["severity"] = label
		}
	}
	if aTime(e.w.At) {
		said["at"] = e.w.At
	}
	for name, word := range map[string]string{"region": e.w.Context.Region, "raw": e.w.Raw, "call": e.w.FFICall} {
		if word != "" {
			said[name] = word
		}
	}
	for name, links := range map[string][]Link{"chain": e.Chain(), "before": e.Before()} {
		if len(links) > 0 {
			said[name] = links
		}
	}
	if e.w.Code != nil {
		said["code"] = *e.w.Code
	} else if e.w.RequiresReload {
		said["code"] = Reload
	}
	if e.w.Context.Anchor != nil && finite(*e.w.Context.Anchor) {
		said["anchor"] = *e.w.Context.Anchor
	}
	if e.w.Path != nil {
		said["path"] = *e.w.Path
	}
	var made Error
	b, err := json.Marshal(said)
	if err != nil || json.Unmarshal(b, &made) != nil {
		return e
	}
	return made
}
