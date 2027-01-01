package sacred

// "it means threaded through"
// "An Error is the entity any layer emits when something breaks intention."
// "each adding things only they can now"
// "make it so the system cannot lie"
//
// 「[Fable 5.2] A layer has three things it can do with an Error, and they are here: make」
// 「[Fable 5.2] its own where something broke, receive one from the layer it asked, and pass」
// 「[Fable 5.2] one on with its line. What a layer cannot know, it cannot write: the id, the」
// 「[Fable 5.2] time, who made it and from which line of code are filled in here.」

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"hash/fnv"
	"runtime"
	"sync/atomic"
	"time"
	"unicode/utf8"
)

// 「[Fable 5.2] Origin is one layer that makes Errors: a binary, a plugin, a peer. It is」
// 「[Fable 5.2] named once, and every Error it makes carries that name as its source.」
type Origin struct {
	name string
	made atomic.Uint64
	now  func() time.Time
}

// 「[Fable 5.2] From names the layer.」
// 「[Opus 5.5] What it makes is in the shape of error.proto.」
func From(name string) *Origin {
	return &Origin{name: name, now: time.Now}
}

// 「[Fable 5.2] What is what the layer where it broke knows, and only that.」
type What struct {
	Severity Severity
	Context  Context
	// 「[Fable 5.2] Title is what did not happen, as the person meets it.」
	Title string
	// 「[Fable 5.2] Why is what was said of it: the cause's own words.」
	Why string
	// 「[Fable 5.2] Code is what a program reads of it, with whose word it is. The zero」
	// 「[Fable 5.2] Code is no code.」
	Code Code
	// 「[Fable 5.2] Path is the JSON pointer to what failed: A2UI's `path`. At gives one;」
	// 「[Fable 5.2] nil is no path, and At("") is the whole document.」
	Path *string
	// 「[Fable 5.2] Raw is the payload that failed, whole.」
	Raw     string
	FFICall string
	// 「[Fable 5.2] Location is where in the code, when it is not the line that calls」
	// 「[Fable 5.2] Make: a recovered panic's own location.」
	Location       string
	JSStack        string
	RawStderr      string
	RequiresReload bool
}

// "so it could be an id we later look up in QNTX Errors and sentry."
// 「[Opus 5.6] printOf is a print of what an Error says (FNV-1a, 32 bits), in its id: two programs of one」
// 「[Opus 5.6] name count from 1 each, and at one time made the same id for what are two Errors.」
func printOf(what What, location string) uint32 {
	print := fnv.New32a()
	fmt.Fprintf(print, "%v\x00%s", what, location)
	return print.Sum32()
}

// 「[Fable 5.2] Make is the Error of something that broke here. The id, the time, the」
// 「[Fable 5.2] source and the line of code that called are this package's to say. A What」
// 「[Fable 5.2] that leaves out its severity, where, or title is itself what broke, and the」
// 「[Fable 5.2] Error says so at panic severity with what was given kept in its raw.」
func (o *Origin) Make(what What) Error {
	return o.make(what, callerOf(2))
}

func (o *Origin) make(what What, location string) Error {
	at := o.now().UTC()
	if what.Location != "" {
		location = what.Location
	}
	// 「[Fable 5.2] The cursor is copied in: what the caller still holds is not the Error's.」
	if what.Context.Anchor != nil {
		at := *what.Context.Anchor
		what.Context.Anchor = &at
	}
	w := wire{
		ID:             fmt.Sprintf("%s-%d-%d-%08x", o.name, at.UnixMilli(), o.made.Add(1), printOf(what, location)),
		Severity:       what.Severity,
		Context:        what.Context,
		Title:          what.Title,
		Why:            what.Why,
		Code:           coded(what.Code),
		Path:           copied(what.Path),
		Raw:            what.Raw,
		At:             at.Format(time.RFC3339Nano),
		Source:         o.name,
		FFICall:        what.FFICall,
		Location:       location,
		JSStack:        what.JSStack,
		RawStderr:      what.RawStderr,
		RequiresReload: what.RequiresReload,
	}
	if missing := w.unmade(); missing != "" {
		w.Raw = fmt.Sprintf("%+v", what)
		w.Why = missing
		w.Title = "an Error was made that is not one"
		w.Severity = Panic
		if w.Context.Surface == "" {
			w.Context.Surface = o.name
		}
	}
	return Error{w: w}.Defined()
}

// 「[Fable 5.2] Receive is what the layer this one asked answered with, when it failed.」
// 「[Fable 5.2] The other layer's Error comes back as it made it. An answer that is not an」
// 「[Fable 5.2] Error is this layer's own finding: it says that asked did not answer with」
// 「[Fable 5.2] one and why not, and keeps the answer whole as its raw. It never makes the」
// 「[Fable 5.2] other layer's Error for it.」
func (o *Origin) Receive(asked, answered string) Error {
	var received Error
	err := json.Unmarshal([]byte(answered), &received)
	if err == nil {
		return received
	}
	return o.make(What{
		Severity: Err,
		Context:  Context{Surface: asked},
		Title:    asked + " did not answer with an Error",
		Why:      err.Error(),
		Raw:      whole(answered),
	}, callerOf(2))
}

// 「[Fable 5.2] callerOf is the function and line that called into this package.」
func callerOf(skip int) string {
	pc, _, line, ok := runtime.Caller(skip)
	if !ok {
		return ""
	}
	fn := runtime.FuncForPC(pc)
	if fn == nil {
		return ""
	}
	return fmt.Sprintf("%s:%d", fn.Name(), line)
}

// 「[Fable 5.2] NotText marks a raw that was not UTF-8: JSON would repair its bytes, so」
// 「[Fable 5.2] they are kept as base64 after this mark, every one of them.」
const NotText = "not UTF-8, as base64: "

func whole(answered string) string {
	if utf8.ValidString(answered) {
		return answered
	}
	return NotText + base64.StdEncoding.EncodeToString([]byte(answered))
}

// 「[Fable 5.2] coded is a copy of the code a What gives, or nil for the zero Code.」
func coded(code Code) *Code {
	if code == (Code{}) {
		return nil
	}
	return &code
}

// 「[Fable 5.2] copied is a path of the Error's own: what the caller still holds is not it.」
func copied(path *string) *string {
	if path == nil {
		return nil
	}
	own := *path
	return &own
}
