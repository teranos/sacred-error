package sacred

import (
	"encoding/base64"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

var here = From("here")

// 「[Opus 5.5] What the Rust side writes decodes into the same fields, and the value is」
// 「[Opus 5.5] the error: nothing on the way turned it into a sentence.」
func TestTheShapeCrossesWhole(t *testing.T) {
	wire := `{"id":"err-ats-duckdb-1","severity":"error","context":{"surface":"ats-duckdb","region":"write"},` +
		`"title":"failed to write an access token object s3://bucket/x.json","why":"HTTP Error: Bad Request (HTTP code 400)",` +
		`"raw":"Write { .. }","at":"1","source":"duckdb","ffi_call":"duckdb_tokens_put","location":"s3://bucket/x.json"}`

	received := here.Receive("duckdb_tokens_put", wire)
	assert.Equal(t, "ats-duckdb", received.Context().Surface)
	assert.Equal(t, "write", received.Context().Region)
	assert.Equal(t, "duckdb", received.Source())
	assert.Equal(t, "duckdb_tokens_put", received.FFICall())
	assert.Equal(t, "HTTP Error: Bad Request (HTTP code 400)", received.Why())
	assert.Equal(t, "failed to write an access token object s3://bucket/x.json (duckdb said: HTTP Error: Bad Request (HTTP code 400)) via duckdb_tokens_put raw: Write { .. }", received.Error())

	again, err := json.Marshal(received)
	require.NoError(t, err)
	assert.JSONEq(t, wire, string(again), "what was received is not what is passed on")
}

// "make it so the system cannot lie"
// 「[Fable 5.2] An answer that is not an Error is this layer's own finding. The other」
// 「[Fable 5.2] layer's words are kept whole, and nothing is made in its name.」
func TestAnAnswerThatIsNoErrorIsThisLayersFinding(t *testing.T) {
	for name, answered := range map[string]string{
		"a severity outside the set": `{"id":"x","severity":"mild","context":{"surface":"s"},"title":"t","why":"","at":"1"}`,
		"another shape":              `{"id":"ERR-1","error":"a runtime line opens only a plugin's route","timestamp":1}`,
		"an id and nothing else":     `{"id":"x"}`,
		"text":                       "panic reached the duckdb_storage_put FFI boundary: index out of range",
		"a page":                     "<html><title>502: Bad gateway</title></html>",
		"nothing":                    "",
	} {
		t.Run(name, func(t *testing.T) {
			received := here.Receive("kapteyn POST /api/reach", answered)
			assert.Equal(t, "kapteyn POST /api/reach did not answer with an Error", received.Title())
			assert.Equal(t, answered, received.Raw(), "the answer was not kept whole")
			assert.Equal(t, "here", received.Source(), "the finding is not this layer's")
			assert.Equal(t, Err, received.Severity())
			assert.NotEmpty(t, received.Why())
			assert.Contains(t, received.Error(), answered, "the answer is not in what is read")
		})
	}
}

// 「[Fable 5.2] What a layer makes carries what only this package knows: an id of its」
// 「[Fable 5.2] own, the time, the layer's name, and the line of code that made it.」
func TestWhatIsMadeSaysWhoWhenAndWhere(t *testing.T) {
	first := here.Make(What{Severity: Warn, Context: Context{Surface: "reach:grant"}, Title: "the line was refused", Why: "not allowed, path"})
	second := here.Make(What{Severity: Warn, Context: Context{Surface: "reach:grant"}, Title: "the line was refused"})

	assert.Equal(t, "here", first.Source())
	assert.NotEqual(t, first.ID(), second.ID())
	assert.NotEmpty(t, first.At())
	assert.Contains(t, first.Location(), "TestWhatIsMadeSaysWhoWhenAndWhere")
	assert.Empty(t, first.Trace())
}

// 「[Fable 5.2] A What that does not say what broke or where is itself what broke.」
func TestAWhatThatSaysNothingIsItselfTheError(t *testing.T) {
	made := here.Make(What{Why: "the store is gone"})
	assert.Equal(t, Panic, made.Severity())
	assert.Equal(t, "an Error was made that is not one", made.Title())
	assert.Contains(t, made.Raw(), "the store is gone", "what was given is not kept")
}

// 「[Fable 5.2] An Error nothing made does not cross a boundary.」
func TestAnErrorNothingMadeDoesNotCross(t *testing.T) {
	_, err := json.Marshal(Error{})
	require.Error(t, err)
}

// 「[Opus 5.5] Wrapping for context keeps the value reachable underneath.」
func TestContextWrapsAndTheValueStays(t *testing.T) {
	wire := `{"id":"x","severity":"error","context":{"surface":"ats-duckdb","region":"read"},"title":"failed to read the Users under p","why":"","at":"1"}`
	err := Wrapf(here.Receive("duckdb_users_read", wire), "failed to resolve the User reached by %q", "google:1")

	var shaped Error
	require.True(t, As(err, &shaped))
	assert.Equal(t, "read", shaped.Context().Region)
	assert.Contains(t, err.Error(), "google:1")
	assert.Contains(t, err.Error(), "failed to read the Users under p")
}

// 「[Fable 5.2] A null where a string belongs is not the shape, here as in every half.」
func TestANullIsNotAString(t *testing.T) {
	for _, field := range []string{"id", "title", "why", "at"} {
		wire := map[string]any{"id": "x", "severity": "warn", "context": map[string]any{"surface": "s"}, "title": "t", "why": "w", "at": "1"}
		wire[field] = nil
		answered, err := json.Marshal(wire)
		require.NoError(t, err)
		assert.Equal(t, "peer did not answer with an Error", here.Receive("peer", string(answered)).Title(), "%s was null and it was taken as an Error", field)
	}
}

// 「[Fable 5.2] What the maker still holds is not the Error's.」
func TestTheMakersCursorIsNotTheErrors(t *testing.T) {
	at := &Anchor{X: 40, Y: 60}
	made := here.Make(What{Severity: Err, Context: Context{Surface: "painter", Anchor: at}, Title: "the partition was not written"})
	at.X = 999
	assert.Equal(t, &Anchor{X: 40, Y: 60}, made.Context().Anchor)
}

// 「[Fable 5.2] An answer that is not text is kept, every byte.」
func TestAnAnswerThatIsNotTextIsKeptWhole(t *testing.T) {
	answered := string([]byte{0xff, 0xfe, 'x'})
	received := here.Receive("peer", answered)
	crossed, err := json.Marshal(received)
	require.NoError(t, err)
	var again Error
	require.NoError(t, json.Unmarshal(crossed, &again))
	kept, err := base64.StdEncoding.DecodeString(strings.TrimPrefix(again.Raw(), NotText))
	require.NoError(t, err)
	assert.Equal(t, answered, string(kept))
}

// 「[Fable 5.2] The empty JSON pointer points at the whole document. It is a path, and crosses.」
func TestAnEmptyPathIsAPath(t *testing.T) {
	made := here.Make(What{Severity: Warn, Context: Context{Surface: "s"}, Title: "the document is not valid", Path: At("")})
	crossed, err := json.Marshal(made)
	require.NoError(t, err)
	assert.Contains(t, string(crossed), `"path":""`, "the empty path was dropped")

	path, pathed := here.Receive("peer", string(crossed)).Path()
	assert.True(t, pathed)
	assert.Empty(t, path)

	_, pathed = here.Make(What{Severity: Warn, Context: Context{Surface: "s"}, Title: "t"}).Path()
	assert.False(t, pathed, "a path was given to an Error that had none")

	said, err := here.Make(What{Severity: Warn, Context: Context{Surface: "s"}, Title: "t", Code: Code{Domain: "a2ui.org", Reason: "VALIDATION_FAILED"}, Path: At("")}).AsA2UI()
	require.NoError(t, err)
	wire, err := json.Marshal(said)
	require.NoError(t, err)
	assert.Contains(t, string(wire), `"path":""`)
}

// 「[Fable 5.2] What the maker still holds of the path is not the Error's.」
func TestTheMakersPathIsNotTheErrors(t *testing.T) {
	path := At("/a")
	made := here.Make(What{Severity: Warn, Context: Context{Surface: "s"}, Title: "t", Path: path})
	*path = "/changed"
	got, _ := made.Path()
	assert.Equal(t, "/a", got)
}

// "make it so the system cannot lie"
// 「[Fable 5.2] A member that is there twice is not the shape: two halves of a context」
// 「[Fable 5.2] are not read as one context nobody wrote.」
func TestAMemberThatIsThereTwiceIsNotTheShape(t *testing.T) {
	for name, answered := range map[string]string{
		"two contexts": `{"id":"x","severity":"warn","context":{"surface":"s"},"context":{"region":"r"},"title":"t","why":"","at":"1"}`,
		"two surfaces": `{"id":"x","severity":"warn","context":{"surface":"s","surface":"z"},"title":"t","why":"","at":"1"}`,
		"two titles":   `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","title":"u","why":"","at":"1"}`,
		"two reasons":  `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","code":{"domain":"d","reason":"a","reason":"b"}}`,
		"two xs":       `{"id":"x","severity":"warn","context":{"surface":"s","anchor":{"x":1,"x":2,"y":3}},"title":"t","why":"","at":"1"}`,
	} {
		t.Run(name, func(t *testing.T) {
			received := here.Receive("peer", answered)
			assert.Equal(t, "peer did not answer with an Error", received.Title())
			assert.Contains(t, received.Why(), "is there twice")
			assert.Equal(t, answered, received.Raw())
		})
	}
	// 「[Fable 5.2] A member this package does not read may repeat, and a line of a trace」
	// 「[Fable 5.2] that reads like a member is a line.」
	for name, answered := range map[string]string{
		"an unread member twice": `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","extra":1,"extra":2}`,
		"unread objects":         `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","extra":{"id":1,"id":2,"context":{"surface":1,"surface":2}}}`,
		"trace lines":            `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","trace":["title","title","id"]}`,
		"a value like a member":  `{"id":"title","severity":"warn","context":{"surface":"title"},"title":"title","why":"title","at":"1"}`,
	} {
		t.Run(name, func(t *testing.T) {
			assert.Equal(t, "x", strings.Replace(here.Receive("peer", answered).ID(), "title", "x", 1), answered)
		})
	}
}

// 「[Fable 5.2] What the review of this change found in the scan for a repeat.」
func TestTheScanForARepeatIsNotLedAstray(t *testing.T) {
	for name, answered := range map[string]string{
		"after a number too large for a float": `{"id":"x","severity":"warn","extra":1e1000,"context":{"surface":"s"},"context":{"region":"r"},"title":"t","why":"","at":"1"}`,
		"after an empty name":                  `{"id":"x","severity":"warn","context":{"surface":"s"},"why":"","at":"1","":"padding","title":"a","title":"b"}`,
	} {
		t.Run(name, func(t *testing.T) {
			received := here.Receive("peer", answered)
			assert.Equal(t, "peer did not answer with an Error", received.Title())
			assert.Contains(t, received.Why(), "is there twice")
		})
	}
	for name, answered := range map[string]string{
		"a member named like a path":                `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","context.anchor":{"x":1,"x":2}}`,
		"an empty name, then a value like a member": `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","":"id"}`,
	} {
		t.Run(name, func(t *testing.T) {
			received := here.Receive("peer", answered)
			assert.Equal(t, "x", received.ID(), received.Why())
		})
	}
}

// "make it so the system cannot lie"
// 「[Fable 5.2] A member is read by its exact name. One that differs in case is a member」
// 「[Fable 5.2] this package does not read, here as in every half.」
func TestAMemberIsReadByItsExactName(t *testing.T) {
	answered := `{"id":"x","severity":"warn","context":{"surface":"s","Surface":"z","Region":"r"},"Context":{"region":"elsewhere"},"title":"t","Title":"another","why":"","Why":"another","at":"1","Code":{"domain":"d","reason":"r"},"Trace":["a"]}`
	received := here.Receive("peer", answered)
	assert.Equal(t, "x", received.ID(), received.Why())
	assert.Equal(t, "t", received.Title())
	assert.Empty(t, received.Why())
	assert.Equal(t, Context{Surface: "s"}, received.Context())
	assert.Empty(t, received.Trace())
	_, coded := received.Code()
	assert.False(t, coded)

	for name, answered := range map[string]string{
		"only ID":      `{"ID":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}`,
		"only Surface": `{"id":"x","severity":"warn","context":{"Surface":"s"},"title":"t","why":"","at":"1"}`,
		"a null":       `null`,
		"a list":       `[]`,
	} {
		t.Run(name, func(t *testing.T) {
			assert.Equal(t, "peer did not answer with an Error", here.Receive("peer", answered).Title())
		})
	}
}

// "so it could be an id we later look up in QNTX Errors and sentry."
// 「[Opus 5.6] Two programs of one name, each at its first Error at one time.」
func TestTwoErrorsOfOneNameHaveTwoIDs(t *testing.T) {
	at := time.Date(2027, 1, 1, 9, 0, 0, 0, time.UTC)
	made := func(title string) string {
		origin := From("qntx")
		origin.now = func() time.Time { return at }
		return origin.Make(What{Severity: Err, Context: Context{Surface: "here"}, Title: title}).ID()
	}
	assert.NotEqual(t, made("etcd did not answer"), made("NATS did not answer"))
}
