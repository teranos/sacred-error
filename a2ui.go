package sacred

// "that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"
// "would rather have that relationship be explicit"
// "sacred needs to cohere with A2UI idea of presenting an error to the user"
//
// 「[Fable 5.2] A2UI v1.0's `error` message (https://a2ui.org/specification/v1.0-a2ui/#error),」
// 「[Fable 5.2] and how an Error is written as one and received from one.」

import (
	"encoding/json"
)

// 「[Fable 5.2] A2UIDomain is whose word an A2UI error's code is.」
const A2UIDomain = "a2ui.org"

// 「[Fable 5.2] A2UIError is the payload under A2UI's top-level `error` key. SurfaceID」
// 「[Fable 5.2] and FunctionCallID are mutually exclusive there, and so they are here.」
type A2UIError struct {
	Code           string  `json:"code"`
	Message        string  `json:"message"`
	SurfaceID      string  `json:"surfaceId,omitempty"`
	FunctionCallID string  `json:"functionCallId,omitempty"`
	Path           *string `json:"path,omitempty"`
}

// 「[Fable 5.2] AsA2UI is e as A2UI's `error`: its code, its title as the message, where」
// 「[Fable 5.2] it happened as the surface or the call that failed, and its path. A2UI」
// 「[Fable 5.2] requires a code, and an Error made without one is not given one here.」
func (e Error) AsA2UI() (A2UIError, error) {
	if e.w.Code == nil {
		return A2UIError{}, Newf("%q has no code, and A2UI's error requires one", e.w.Title)
	}
	said := A2UIError{Code: e.w.Code.Reason, Message: e.w.Title, Path: copied(e.w.Path)}
	if e.w.FFICall != "" {
		said.FunctionCallID = e.w.FFICall
	} else {
		said.SurfaceID = e.w.Context.Surface
	}
	return said, nil
}

// 「[Fable 5.2] ReceiveA2UI is the A2UI `error` message asked answered with. Its code,」
// 「[Fable 5.2] message, surface, call and path are the renderer's. A2UI's error has no」
// 「[Fable 5.2] id, time or severity, so those are this layer's: the why says it came as」
// 「[Fable 5.2] an A2UI error, and the message is kept whole as the raw. An answer that」
// 「[Fable 5.2] is not an A2UI error is this layer's finding, as with Receive.」
func (o *Origin) ReceiveA2UI(asked, answered string) Error {
	var message struct {
		Error *A2UIError `json:"error"`
	}
	err := json.Unmarshal([]byte(answered), &message)
	why := ""
	switch {
	case err != nil:
		why = err.Error()
	case message.Error == nil:
		why = "it has no error"
	case message.Error.Code == "":
		why = "its error has no code"
	case message.Error.Message == "":
		why = "its error has no message"
	case message.Error.SurfaceID != "" && message.Error.FunctionCallID != "":
		why = "its error names both a surface and a function call"
	}
	if why != "" {
		return o.make(What{
			Severity: Err,
			Context:  Context{Surface: asked},
			Title:    asked + " did not answer with an A2UI error",
			Why:      why,
			Raw:      whole(answered),
		}, callerOf(2))
	}
	said := message.Error
	surface := said.SurfaceID
	if surface == "" {
		surface = asked
	}
	return o.make(What{
		Severity: Err,
		Context:  Context{Surface: surface},
		Title:    said.Message,
		Why:      asked + " said so as an A2UI error",
		Code:     Code{Domain: A2UIDomain, Reason: said.Code},
		Path:     said.Path,
		FFICall:  said.FunctionCallID,
		Raw:      whole(answered),
	}, callerOf(2))
}

// 「[Fable 5.2] A2UI is the severity as A2UI's ValidationResult spells it: error, warning」
// 「[Fable 5.2] or info. A2UI has no panic, and a panic is an error there.」
func (s Severity) A2UI() string {
	switch s {
	case Warn:
		return "warning"
	case Info:
		return "info"
	}
	return "error"
}

// 「[Fable 5.2] FromA2UISeverity reads A2UI's spelling. A label outside its three is not one.」
func FromA2UISeverity(label string) (Severity, bool) {
	switch label {
	case "error":
		return Err, true
	case "warning":
		return Warn, true
	case "info":
		return Info, true
	}
	return "", false
}
