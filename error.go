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
	// 「[Opus 5.5] given is the members of an Error that arrived in the shape of error.proto, nil for any other.」
	// 「[Opus 5.5] It is never written to: a change is made on a copy.」
	given map[string]json.RawMessage
	links links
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
func (e Error) Raw() string          { return e.w.Raw }
func (e Error) At() string           { return e.w.At }
func (e Error) FFICall() string      { return e.w.FFICall }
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
	if why := e.Why(); why != "" {
		b.WriteString(" (")
		if source := e.Source(); source != "" {
			b.WriteString(source)
			b.WriteString(" said: ")
		}
		b.WriteString(why)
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
	if e.given != nil {
		return json.Marshal(e.given)
	}
	return json.Marshal(e.w)
}

// 「[Fable 5.2] UnmarshalJSON reads the shape and refuses what is not it: every half」
// 「[Fable 5.2] requires the same fields, so what is an Error here is one everywhere.」
// 「[Fable 5.2] Each member is read by its exact name. Go's own struct decoding matches」
// 「[Fable 5.2] names whatever their case, so a member named Title would have been read」
// 「[Fable 5.2] as the title here and by no other half.」
func (e *Error) UnmarshalJSON(b []byte) error {
	var present map[string]json.RawMessage
	if err := json.Unmarshal(b, &present); err != nil {
		return Wrap(err, "not a JSON object")
	}
	if present == nil {
		return New("not a JSON object")
	}
	if _, old := present["context"]; !old {
		if _, defined := present["surface"]; defined {
			return e.readDefined(b, present)
		}
	}
	for _, field := range []string{"id", "severity", "context", "title", "why", "at"} {
		if _, there := present[field]; !there {
			return Newf("%s is missing", field)
		}
	}
	// 「[Fable 5.2] Go's decoder keeps the last of a member that is there twice, and a」
	// 「[Fable 5.2] reader that took it would say what one of the two did not.」
	if twice := repeated(b, read, inside); twice != "" {
		return Newf("%s is there twice", twice)
	}

	var w wire
	for _, required := range []struct {
		name string
		into *string
	}{{"id", &w.ID}, {"title", &w.Title}, {"why", &w.Why}, {"at", &w.At}} {
		// 「[Fable 5.2] A null is not a string: the halves agree on what is the shape.」
		if said := present[required.name]; len(said) == 0 || said[0] != '"' {
			return Newf("%s is not a string", required.name)
		}
		if err := json.Unmarshal(present[required.name], required.into); err != nil {
			return Wrapf(err, "%s is not a string", required.name)
		}
	}
	if err := json.Unmarshal(present["severity"], &w.Severity); err != nil {
		return err
	}
	for _, optional := range []struct {
		name string
		into *string
	}{{"raw", &w.Raw}, {"source", &w.Source}, {"ffi_call", &w.FFICall}, {"location", &w.Location}, {"js_stack", &w.JSStack}, {"raw_stderr", &w.RawStderr}} {
		if err := unmarshalIfThere(present, optional.name, optional.into); err != nil {
			return err
		}
	}
	if err := unmarshalIfThere(present, "path", &w.Path); err != nil {
		return err
	}
	if err := unmarshalIfThere(present, "trace", &w.Trace); err != nil {
		return err
	}
	if err := unmarshalIfThere(present, "requires_reload", &w.RequiresReload); err != nil {
		return err
	}

	var context map[string]json.RawMessage
	if err := json.Unmarshal(present["context"], &context); err != nil || context == nil {
		return New("context is not where it happened")
	}
	if said := context["surface"]; len(said) == 0 || said[0] != '"' {
		return New("context.surface is not a string")
	}
	if err := json.Unmarshal(context["surface"], &w.Context.Surface); err != nil {
		return Wrap(err, "context.surface is not a string")
	}
	if err := unmarshalIfThere(context, "region", &w.Context.Region); err != nil {
		return err
	}
	if said, there := context["anchor"]; there && string(said) != "null" {
		var anchor map[string]json.RawMessage
		if err := json.Unmarshal(said, &anchor); err != nil || anchor == nil {
			return New("anchor needs numeric x and y")
		}
		var at Anchor
		for axis, into := range map[string]*float64{"x": &at.X, "y": &at.Y} {
			number, there := anchor[axis]
			if !there || string(number) == "null" || json.Unmarshal(number, into) != nil {
				return New("anchor needs numeric x and y")
			}
		}
		w.Context.Anchor = &at
	}

	if said, there := present["code"]; there && string(said) != "null" {
		var code map[string]json.RawMessage
		if err := json.Unmarshal(said, &code); err != nil || code == nil {
			return New("code is not a domain and a reason")
		}
		var read Code
		if err := unmarshalIfThere(code, "domain", &read.Domain); err != nil {
			return err
		}
		if err := unmarshalIfThere(code, "reason", &read.Reason); err != nil {
			return err
		}
		w.Code = &read
	}

	if why := w.unmade(); why != "" {
		return New(why)
	}
	*e = Error{w: w}
	return nil
}

// 「[Fable 5.2] unmarshalIfThere reads the member of exactly this name, when it is there」
// 「[Fable 5.2] and not null.」
func unmarshalIfThere(from map[string]json.RawMessage, name string, into any) error {
	said, there := from[name]
	if !there || string(said) == "null" {
		return nil
	}
	if err := json.Unmarshal(said, into); err != nil {
		return Wrapf(err, "%s is not what it should be", name)
	}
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

// 「[Fable 5.2] read is the members this package reads of each object it reads, and」
// 「[Fable 5.2] inside is which of those members is itself an object it reads.」
var (
	read = map[string][]string{
		"":        {"id", "severity", "context", "title", "why", "code", "path", "trace", "raw", "at", "source", "ffi_call", "location", "js_stack", "raw_stderr", "requires_reload"},
		"context": {"surface", "region", "anchor"},
		"anchor":  {"x", "y"},
		"code":    {"domain", "reason"},
	}
	inside = map[string]map[string]string{
		"":        {"context": "context", "code": "code"},
		"context": {"anchor": "anchor"},
	}
)

// 「[Fable 5.2] repeated is the first member this package reads that is in its object」
// 「[Fable 5.2] twice, or empty. A member it does not read may repeat: it is not read.」
func repeated(b []byte, read map[string][]string, inside map[string]map[string]string) string {
	type frame struct {
		object  string // which object of read this is, or "?" for one this package does not read
		list    bool
		wantKey bool
		key     string
		seen    map[string]bool
	}
	var open []*frame
	dec := json.NewDecoder(bytes.NewReader(b))
	// 「[Fable 5.2] Numbers are kept as written: one too large for a float does not end the scan.」
	dec.UseNumber()
	for {
		token, err := dec.Token()
		if err != nil {
			return ""
		}
		var in *frame
		if len(open) > 0 {
			in = open[len(open)-1]
		}
		opens, closes := false, false
		if delim, isDelim := token.(json.Delim); isDelim {
			opens = delim == '{' || delim == '['
			closes = !opens
		}
		if closes {
			open = open[:len(open)-1]
			continue
		}
		// 「[Fable 5.2] In an object, a string where a name is due is the name; anything else is its value.」
		if in != nil && !in.list && in.wantKey {
			name, _ := token.(string)
			in.key, in.wantKey = name, false
			for _, member := range read[in.object] {
				if member != name {
					continue
				}
				if in.seen[name] {
					if in.object == "" {
						return name
					}
					return in.object + "." + name
				}
				in.seen[name] = true
			}
			continue
		}
		if opens {
			object := "?"
			switch {
			case in == nil:
				object = ""
			case in.list:
				object = in.object
			default:
				if child, reads := inside[in.object][in.key]; reads {
					object = child
				}
			}
			open = append(open, &frame{object: object, list: token.(json.Delim) == '[', wantKey: token.(json.Delim) == '{', seen: map[string]bool{}})
		}
		if in != nil && !in.list {
			in.wantKey = true
		}
	}
}
