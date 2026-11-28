package sacred

// "that A2UI and A2A say real things about the error and it mostly alligns with sacred-error already"
// "would rather have that relationship be explicit"
//
// 「[Fable 5.2] A2A's error (https://a2a-protocol.org/latest/specification/#332-error-handling),」
// 「[Fable 5.2] and how an Error is written as one and received from one. A2A's details carry」
// 「[Fable 5.2] structured information, so the Error crosses A2A whole inside them.」

import (
	"encoding/json"
)

const (
	// 「[Fable 5.2] A2ADomain is whose word an A2A reason is.」
	A2ADomain = "a2a-protocol.org"
	// 「[Fable 5.2] The detail that names the reason and its domain.」
	A2AErrorInfo = "type.googleapis.com/google.rpc.ErrorInfo"
	// 「[Fable 5.2] The detail an Error rides in, whole, under SacredErrorDetail.」
	A2AStruct         = "type.googleapis.com/google.protobuf.Struct"
	SacredErrorDetail = "sacredError"
)

// 「[Fable 5.2] A2AError is A2A's error as it is told to a client: a human-readable」
// 「[Fable 5.2] message, and typed details, each an object naming its `@type`.」
type A2AError struct {
	Message string           `json:"message"`
	Details []map[string]any `json:"details,omitempty"`
}

// 「[Fable 5.2] AsA2A is e as A2A's error: its title as the message, its code as the」
// 「[Fable 5.2] ErrorInfo detail, and e itself, whole, as a Struct detail. A2A names a」
// 「[Fable 5.2] reason for every error, and an Error made without a code is not given one.」
func (e Error) AsA2A() (A2AError, error) {
	if e.w.Code == nil {
		return A2AError{}, Newf("%q has no code, and A2A's error names a reason", e.w.Title)
	}
	crossed, err := json.Marshal(e)
	if err != nil {
		return A2AError{}, err
	}
	var whole map[string]any
	if err := json.Unmarshal(crossed, &whole); err != nil {
		return A2AError{}, Wrap(err, "the Error did not read back")
	}
	return A2AError{
		Message: e.w.Title,
		Details: []map[string]any{
			{"@type": A2AErrorInfo, "reason": e.w.Code.Reason, "domain": e.w.Code.Domain},
			{"@type": A2AStruct, SacredErrorDetail: whole},
		},
	}, nil
}

// 「[Fable 5.2] ReceiveA2A is the A2A error asked answered with. An Error inside its」
// 「[Fable 5.2] details comes back as it was made. Without one, the message and the」
// 「[Fable 5.2] ErrorInfo's reason and domain are the other agent's; A2A's error has no id,」
// 「[Fable 5.2] time, place or severity, so those are this layer's: the why says it came as」
// 「[Fable 5.2] an A2A error, and it is kept whole as the raw. An answer that is not an A2A」
// 「[Fable 5.2] error is this layer's finding, as with Receive.」
func (o *Origin) ReceiveA2A(asked, answered string) Error {
	var said A2AError
	err := json.Unmarshal([]byte(answered), &said)
	why := ""
	var info map[string]any
	if err == nil {
		for _, detail := range said.Details {
			if inside, carried := detail[SacredErrorDetail]; carried && detail["@type"] == A2AStruct {
				crossed, err := json.Marshal(inside)
				if err != nil {
					why = err.Error()
					break
				}
				var made Error
				if err := json.Unmarshal(crossed, &made); err != nil {
					why = "the Error in its details is not one: " + err.Error()
					break
				}
				return made
			}
			if detail["@type"] == A2AErrorInfo {
				info = detail
			}
		}
	}
	reason, _ := info["reason"].(string)
	domain, _ := info["domain"].(string)
	switch {
	case why != "":
	case err != nil:
		why = err.Error()
	case said.Message == "":
		why = "it has no message"
	case info == nil:
		why = "its details name no reason"
	case reason == "":
		why = "its ErrorInfo has no reason"
	case domain == "":
		why = "its ErrorInfo names no domain"
	}
	if why != "" {
		return o.make(What{
			Severity: Err,
			Context:  Context{Surface: asked},
			Title:    asked + " did not answer with an A2A error",
			Why:      why,
			Raw:      whole(answered),
		}, callerOf(2))
	}
	return o.make(What{
		Severity: Err,
		Context:  Context{Surface: asked},
		Title:    said.Message,
		Why:      asked + " said so as an A2A error",
		Code:     Code{Domain: domain, Reason: reason},
		Raw:      whole(answered),
	}, callerOf(2))
}
