package sacred

import (
	"encoding/json"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// "would rather have that relationship be explicit"
// 「[Fable 5.2] An Error crosses A2A whole: what the other agent receives is what was made.」
func TestAnErrorCrossesA2AWhole(t *testing.T) {
	made := Pass(From("kapteyn").Make(What{
		Severity: Warn,
		Context:  Context{Surface: "reach:grant"},
		Title:    "the line was refused",
		Why:      "the vault is ROOT's in the compiled table",
		Code:     Code{Domain: "qntx", Reason: "not_allowed"},
		Path:     At("/path"),
	}), "q carried it to kapteyn")

	said, err := made.AsA2A()
	require.NoError(t, err)
	assert.Equal(t, "the line was refused", said.Message)
	assert.Equal(t, map[string]any{"@type": A2AErrorInfo, "reason": "not_allowed", "domain": "qntx"}, said.Details[0])

	crossed, err := json.Marshal(said)
	require.NoError(t, err)
	received := here.ReceiveA2A("kapteyn", string(crossed))
	was, err := json.Marshal(made)
	require.NoError(t, err)
	is, err := json.Marshal(received)
	require.NoError(t, err)
	assert.JSONEq(t, string(was), string(is), "what was received is not what was made")
}

// 「[Fable 5.2] A2A names a reason for every error. An Error made without a code is not given one.」
func TestAnErrorWithNoCodeIsNotWrittenAsA2A(t *testing.T) {
	_, err := here.Make(What{Severity: Err, Context: Context{Surface: "s"}, Title: "the store is gone"}).AsA2A()
	require.Error(t, err)
	assert.Contains(t, err.Error(), "the store is gone")
}

// 「[Fable 5.2] An A2A error with no Error inside: what it says is the other agent's, and」
// 「[Fable 5.2] what A2A does not carry is said to be this layer's.」
func TestAnA2AErrorIsReceived(t *testing.T) {
	// 「[Fable 5.2] The reason and domain as a2a-go writes them (errordetails, ErrorInfo).」
	answered := `{"message":"task not found","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","domain":"a2a-protocol.org","reason":"TASK_NOT_FOUND"}]}`
	received := here.ReceiveA2A("the agent at kapteyn", answered)

	code, coded := received.Code()
	require.True(t, coded)
	assert.Equal(t, Code{Domain: A2ADomain, Reason: "TASK_NOT_FOUND"}, code)
	assert.Equal(t, "task not found", received.Title())
	assert.Equal(t, "the agent at kapteyn said so as an A2A error", received.Why())
	assert.Equal(t, answered, received.Raw())
	assert.Equal(t, "here", received.Source())
}

// 「[Fable 5.2] An answer that is not an A2A error is this layer's finding, kept whole.」
func TestWhatIsNoA2AErrorIsThisLayersFinding(t *testing.T) {
	for name, answered := range map[string]string{
		"no message":               `{"details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","domain":"a2a-protocol.org","reason":"TASK_NOT_FOUND"}]}`,
		"no reason named":          `{"message":"task not found"}`,
		"a reason, no domain":      `{"message":"m","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"TASK_NOT_FOUND"}]}`,
		"an Error that is not one": `{"message":"m","details":[{"@type":"type.googleapis.com/google.protobuf.Struct","sacredError":{"id":"x"}}]}`,
		"not JSON":                 "<html>",
	} {
		t.Run(name, func(t *testing.T) {
			received := here.ReceiveA2A("the agent", answered)
			assert.Equal(t, "the agent did not answer with an A2A error", received.Title())
			assert.Equal(t, answered, received.Raw())
			assert.NotEmpty(t, received.Why())
		})
	}
}
