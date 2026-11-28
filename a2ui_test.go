package sacred

import (
	"encoding/json"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// "sacred needs to cohere with A2UI idea of presenting an error to the user"
// 「[Fable 5.2] An Error is A2UI's error, field for field, where A2UI has the field.」
func TestAnErrorIsWrittenAsA2UIsError(t *testing.T) {
	made := here.Make(What{
		Severity: Err,
		Context:  Context{Surface: "user_profile_card"},
		Title:    "Expected stringOrPath, got integer",
		Code:     Code{Domain: A2UIDomain, Reason: "VALIDATION_FAILED"},
		Path:     At("/components/0/text"),
	})
	said, err := made.AsA2UI()
	require.NoError(t, err)
	wire, err := json.Marshal(map[string]any{"error": said})
	require.NoError(t, err)
	// 「[Fable 5.2] The spec's own example, "Standard validation error format".」
	assert.JSONEq(t, `{"error":{"code":"VALIDATION_FAILED","surfaceId":"user_profile_card","path":"/components/0/text","message":"Expected stringOrPath, got integer"}}`, string(wire))
}

// 「[Fable 5.2] A2UI requires a code. An Error made without one is not given one.」
func TestAnErrorWithNoCodeIsNotWrittenAsA2UI(t *testing.T) {
	_, err := here.Make(What{Severity: Err, Context: Context{Surface: "s"}, Title: "the store is gone"}).AsA2UI()
	require.Error(t, err)
	assert.Contains(t, err.Error(), "the store is gone")
}

// 「[Fable 5.2] What the renderer said is the renderer's; what A2UI does not carry is said」
// 「[Fable 5.2] to be this layer's, and the message is kept whole.」
func TestAnA2UIErrorIsReceived(t *testing.T) {
	// 「[Fable 5.2] The spec's own example, "error (Function Invocation Error)".」
	answered := `{"version":"1.0","error":{"code":"INVALID_FUNCTION_CALL","message":"Malformed callRendererFunction payload.","functionCallId":"delete_file_call_9"}}`
	received := here.ReceiveA2UI("the renderer", answered)

	code, coded := received.Code()
	require.True(t, coded)
	assert.Equal(t, Code{Domain: "a2ui.org", Reason: "INVALID_FUNCTION_CALL"}, code)
	assert.Equal(t, "Malformed callRendererFunction payload.", received.Title())
	assert.Equal(t, "delete_file_call_9", received.FFICall())
	assert.Equal(t, "the renderer said so as an A2UI error", received.Why())
	assert.Equal(t, answered, received.Raw())
	assert.Equal(t, "here", received.Source())

	back, err := received.AsA2UI()
	require.NoError(t, err)
	assert.Equal(t, A2UIError{Code: "INVALID_FUNCTION_CALL", Message: "Malformed callRendererFunction payload.", FunctionCallID: "delete_file_call_9"}, back, "what came is not what goes back")
}

// 「[Fable 5.2] An answer that is not an A2UI error is this layer's finding, kept whole.」
func TestWhatIsNoA2UIErrorIsThisLayersFinding(t *testing.T) {
	for name, answered := range map[string]string{
		"no error":     `{"version":"1.0","action":{}}`,
		"no code":      `{"error":{"message":"m"}}`,
		"no message":   `{"error":{"code":"VALIDATION_FAILED"}}`,
		"both ids":     `{"error":{"code":"c","message":"m","surfaceId":"s","functionCallId":"f"}}`,
		"not JSON":     "<html>",
		"a sacred one": `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}`,
	} {
		t.Run(name, func(t *testing.T) {
			received := here.ReceiveA2UI("the renderer", answered)
			assert.Equal(t, "the renderer did not answer with an A2UI error", received.Title())
			assert.Equal(t, answered, received.Raw())
			assert.NotEmpty(t, received.Why())
		})
	}
}

// 「[Fable 5.2] A2UI spells warn as warning, and has no panic.」
func TestSeverityInA2UIsSpelling(t *testing.T) {
	assert.Equal(t, "warning", Warn.A2UI())
	assert.Equal(t, "error", Panic.A2UI())
	for _, label := range []string{"error", "warning", "info"} {
		s, ok := FromA2UISeverity(label)
		require.True(t, ok)
		assert.Equal(t, label, s.A2UI())
	}
	_, ok := FromA2UISeverity("warn")
	assert.False(t, ok)
}

// 「[Fable 5.2] The two fields cross with the rest, and an Error without them still reads.」
func TestCodeAndPathCross(t *testing.T) {
	made := here.Make(What{Severity: Warn, Context: Context{Surface: "reach:grant"}, Title: "the line was refused", Code: Code{Domain: "qntx", Reason: "not_allowed"}, Path: At("/path")})
	crossed, err := json.Marshal(made)
	require.NoError(t, err)
	received := here.Receive("peer", string(crossed))
	code, coded := received.Code()
	require.True(t, coded)
	assert.Equal(t, Code{Domain: "qntx", Reason: "not_allowed"}, code)
	path, pathed := received.Path()
	require.True(t, pathed)
	assert.Equal(t, "/path", path)
	_, coded = here.Receive("peer", `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}`).Code()
	assert.False(t, coded)
	// 「[Fable 5.2] A code that is a bare string, or half a code, is not the shape.」
	for _, code := range []string{`"not_allowed"`, `{"reason":"not_allowed"}`, `{"domain":"qntx"}`} {
		answered := `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","code":` + code + `}`
		assert.Equal(t, "peer did not answer with an Error", here.Receive("peer", answered).Title(), code)
	}
}
