// 「[Opus 5.5] Package sacred is the one typed value an error crosses every layer as, and」
// 「[Opus 5.5] how a Go caller builds and carries it on the way there.」
package sacred

// "ERRORS ARE SACRED, WE NEVER DROP, SUPRESS, TRUNCATE, OR ADD LIES TO THEM"
// "sacred-error should be the main owner of what we see as an error, the way an end user would experience it."
// "make it so the system cannot lie"

import (
	"bytes"
	"encoding/json"
	"strings"
)

// 「[Opus 5.5] Severity is a closed set. A label outside it fails to decode, which is the」
// 「[Opus 5.5] axiom enforced: an unknown severity is a contract violation, not Info.」
type Severity string

const (
	Info  Severity = "info"
	Warn  Severity = "warn"
	Err   Severity = "error"
	Panic Severity = "panic"
)

func (s Severity) known() bool {
	switch s {
	case Info, Warn, Err, Panic:
		return true
	}
	return false
}

// 「[Opus 5.5] UnmarshalJSON refuses a label outside the set.」
func (s *Severity) UnmarshalJSON(b []byte) error {
	var label string
	if err := json.Unmarshal(b, &label); err != nil {
		return Wrap(err, "severity is not a string")
	}
	if !Severity(label).known() {
		return Newf("severity %q is not one of info, warn, error, panic", label)
	}
	*s = Severity(label)
	return nil
}

// 「[Opus 5.5] Anchor is where on a surface the failure was triggered, in pixels.」
type Anchor struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
}

// 「[Opus 5.5] Context is where the failure happened.」
type Context struct {
	Surface string  `json:"surface"`
	Region  string  `json:"region,omitempty"`
	Anchor  *Anchor `json:"anchor,omitempty"`
}

// 「[Fable 5.2] Error is the value, src/lib.rs field for field. Its fields are closed: an」
// 「[Fable 5.2] Error exists because an Origin made it where something broke (Make), or」
// 「[Fable 5.2] because it arrived from another layer (Receive). Nothing outside this package」
// 「[Fable 5.2] writes a field, so no layer fills in another layer's error. Pass adds a hop's」
// 「[Fable 5.2] one line and is the only change an Error takes after it is made.」
type Error struct {
	w wire
}

// 「[Fable 5.2] wire is the Error as it crosses, the same JSON every half reads and writes.」
type wire struct {
	ID             string   `json:"id"`
	Severity       Severity `json:"severity"`
	Context        Context  `json:"context"`
	Title          string   `json:"title"`
	Why            string   `json:"why"`
	Code           *Code    `json:"code,omitempty"`
	Path           *string  `json:"path,omitempty"`
	Trace          []string `json:"trace,omitempty"`
	Raw            string   `json:"raw,omitempty"`
	At             string   `json:"at"`
	Source         string   `json:"source,omitempty"`
	FFICall        string   `json:"ffi_call,omitempty"`
	Location       string   `json:"location,omitempty"`
	JSStack        string   `json:"js_stack,omitempty"`
	RawStderr      string   `json:"raw_stderr,omitempty"`
	RequiresReload bool     `json:"requires_reload,omitempty"`
}

// 「[Fable 5.2] What its maker put there, read and never written.」
func (e Error) ID() string           { return e.w.ID }
func (e Error) Severity() Severity   { return e.w.Severity }
func (e Error) Title() string        { return e.w.Title }
func (e Error) Why() string          { return e.w.Why }
func (e Error) Trace() []string      { return append([]string(nil), e.w.Trace...) }
func (e Error) Raw() string          { return e.w.Raw }
func (e Error) At() string           { return e.w.At }
func (e Error) Source() string       { return e.w.Source }
func (e Error) FFICall() string      { return e.w.FFICall }
func (e Error) Location() string     { return e.w.Location }
func (e Error) JSStack() string      { return e.w.JSStack }
func (e Error) RawStderr() string    { return e.w.RawStderr }
func (e Error) RequiresReload() bool { return e.w.RequiresReload }

// 「[Fable 5.2] Context is where it happened, as a copy: the cursor it points at is not」
// 「[Fable 5.2] the Error's own, so writing through it changes nothing.」
func (e Error) Context() Context {
	c := e.w.Context
	if c.Anchor != nil {
		at := *c.Anchor
		c.Anchor = &at
	}
	return c
}

// "Stringly-typed envelopes. A failure crossing a layer boundary must be the `Error` type, not a free-form string."
// 「[Fable 5.2] Code is what a program reads of an Error: a reason, and the domain whose」
// 「[Fable 5.2] vocabulary the reason is a word of. A2A's TASK_NOT_FOUND is a word of」
// 「[Fable 5.2] a2a-protocol.org; a node's own refusal is a word of that node's.」
type Code struct {
	Domain string `json:"domain"`
	Reason string `json:"reason"`
}

// 「[Fable 5.2] Path is the JSON pointer to what failed, and whether the Error has one.」
// 「[Fable 5.2] The empty pointer is a pointer: it points at the whole document.」
func (e Error) Path() (string, bool) {
	if e.w.Path == nil {
		return "", false
	}
	return *e.w.Path, true
}

// 「[Fable 5.2] At is a path for a What: At("") is the whole document, and no path is nil.」
func At(pointer string) *string { return &pointer }

// 「[Fable 5.2] Code is the Error's code, and whether it has one.」
func (e Error) Code() (Code, bool) {
	if e.w.Code == nil {
		return Code{}, false
	}
	return *e.w.Code, true
}

// 「[Opus 5.5] Error renders the value for a reader. The title is this side's finding;」
// 「[Opus 5.5] the why is the library's words, kept apart and named.」
func (e Error) Error() string {
	var b strings.Builder
	b.WriteString(e.w.Title)
	if e.w.Why != "" {
		b.WriteString(" (")
		if e.w.Source != "" {
			b.WriteString(e.w.Source)
			b.WriteString(" said: ")
		}
		b.WriteString(e.w.Why)
		b.WriteString(")")
	}
	if e.w.FFICall != "" {
		b.WriteString(" via ")
		b.WriteString(e.w.FFICall)
	}
	// 「[Fable 5.2] The payload is part of what is read: a line of text that left it out」
	// 「[Fable 5.2] would be the Error with what was answered dropped.」
	if e.w.Raw != "" {
		b.WriteString(" raw: ")
		b.WriteString(e.w.Raw)
	}
	return b.String()
}

// 「[Fable 5.2] MarshalJSON writes the Error as it crosses. An Error nothing made, the」
// 「[Fable 5.2] zero value, does not cross: it would say nothing happened nowhere.」
func (e Error) MarshalJSON() ([]byte, error) {
	if why := e.w.unmade(); why != "" {
		return nil, Newf("this is not an Error an Origin made or received: %s", why)
	}
	return json.Marshal(e.w)
}

// 「[Fable 5.2] UnmarshalJSON reads the shape and refuses what is not it: every half」
// 「[Fable 5.2] requires the same fields, so what is an Error here is one everywhere.」
func (e *Error) UnmarshalJSON(b []byte) error {
	var present map[string]json.RawMessage
	if err := json.Unmarshal(b, &present); err != nil {
		return Wrap(err, "not a JSON object")
	}
	for _, field := range []string{"id", "severity", "context", "title", "why", "at"} {
		if _, there := present[field]; !there {
			return Newf("%s is missing", field)
		}
	}
	// 「[Fable 5.2] A null is not a string: the halves agree on what is the shape.」
	for _, field := range []string{"id", "title", "why", "at"} {
		if said := present[field]; len(said) == 0 || said[0] != '"' {
			return Newf("%s is not a string", field)
		}
	}
	// 「[Fable 5.2] Go's decoder takes a member that is there twice and merges the two. A」
	// 「[Fable 5.2] context with a surface, then a context with a region, would be read as」
	// 「[Fable 5.2] one context nobody wrote.」
	if twice := repeated(b); twice != "" {
		return Newf("%s is there twice", twice)
	}
	var w wire
	if err := json.Unmarshal(b, &w); err != nil {
		return err
	}
	if why := w.unmade(); why != "" {
		return New(why)
	}
	e.w = w
	return nil
}

// 「[Fable 5.2] unmade is why a wire is no Error, or empty when it is one.」
func (w wire) unmade() string {
	switch {
	case w.ID == "":
		return "it has no id"
	case !w.Severity.known():
		return "it has no severity"
	case w.Context.Surface == "":
		return "it does not say where it happened"
	case w.Title == "":
		return "it has no title"
	case w.Code != nil && w.Code.Domain == "":
		return "its code names no domain"
	case w.Code != nil && w.Code.Reason == "":
		return "its code has no reason"
	}
	return ""
}

// 「[Fable 5.2] known is the members this package reads, by the object they are in.」
var known = map[string][]string{
	"":               {"id", "severity", "context", "title", "why", "code", "path", "trace", "raw", "at", "source", "ffi_call", "location", "js_stack", "raw_stderr", "requires_reload"},
	"context":        {"surface", "region", "anchor"},
	"context.anchor": {"x", "y"},
	"code":           {"domain", "reason"},
}

// 「[Fable 5.2] repeated is the first member this package reads that is in its object」
// 「[Fable 5.2] twice, or empty. A member it does not read may repeat: it is not read.」
func repeated(b []byte) string {
	type object struct {
		path string
		seen map[string]bool
		key  string
		list bool
	}
	var open []*object
	dec := json.NewDecoder(bytes.NewReader(b))
	for {
		token, err := dec.Token()
		if err != nil {
			return ""
		}
		var in *object
		if len(open) > 0 {
			in = open[len(open)-1]
		}
		switch t := token.(type) {
		case json.Delim:
			switch t {
			case '{', '[':
				path := "?"
				switch {
				case in == nil:
					path = ""
				case !in.list && in.path != "?" && in.key != "":
					path = strings.TrimPrefix(in.path+"."+in.key, ".")
				}
				if _, read := known[path]; !read || t == '[' {
					path = "?"
				}
				if in != nil {
					in.key = ""
				}
				open = append(open, &object{path: path, seen: map[string]bool{}, list: t == '['})
			default:
				open = open[:len(open)-1]
			}
		case string:
			if in == nil || in.list {
				continue
			}
			if in.key != "" {
				in.key = ""
				continue
			}
			in.key = t
			for _, member := range known[in.path] {
				if member != t || in.path == "?" {
					continue
				}
				if in.seen[t] {
					return strings.TrimPrefix(in.path+"."+t, ".")
				}
				in.seen[t] = true
			}
		default:
			if in != nil && !in.list {
				in.key = ""
			}
		}
	}
}
