package sacred

import (
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// 「[Opus 5.5] view is an Error as error.proto has it, whichever shape it arrived in.」
func view(e Error) map[string]any {
	v := map[string]any{"id": e.ID(), "title": e.Title(), "surface": e.Context().Surface}
	for label, severity := range severities {
		if severity == e.Severity() {
			v["severity"] = label
		}
	}
	if at := e.At(); len(at) > 1 {
		v["at"] = at
	}
	if code, coded := e.Code(); coded {
		v["code"] = code
	}
	for name, of := range map[string][]Link{"chain": e.Chain(), "before": e.Before(), "passed": e.Passed()} {
		if len(of) > 0 {
			v[name] = of
		}
	}
	for name, said := range map[string]string{"region": e.Context().Region, "raw": e.Raw(), "call": e.FFICall()} {
		if said != "" {
			v[name] = said
		}
	}
	if at := e.Context().Anchor; at != nil {
		axes := map[string]float64{}
		if at.X != 0 {
			axes["x"] = at.X
		}
		if at.Y != 0 {
			axes["y"] = at.Y
		}
		v["anchor"] = axes
	}
	if path, there := e.Path(); there {
		v["path"] = path
	}
	return v
}

func examples(t *testing.T, kind string) map[string]string {
	files, err := filepath.Glob(filepath.Join("examples", kind, "*.json"))
	require.NoError(t, err)
	require.NotEmpty(t, files, "no example was read")
	read := map[string]string{}
	for _, file := range files {
		b, err := os.ReadFile(file)
		require.NoError(t, err)
		read[filepath.Base(file)] = strings.TrimSuffix(string(b), "\n")
	}
	return read
}

func TestEveryExampleIsReadAndPassedOnWhole(t *testing.T) {
	all := examples(t, "read")
	for name, given := range all {
		if strings.HasSuffix(name, ".reads.json") {
			continue
		}
		t.Run(name, func(t *testing.T) {
			var e Error
			require.NoError(t, json.Unmarshal([]byte(given), &e))
			reads, err := json.Marshal(view(e.Defined()))
			require.NoError(t, err)
			assert.JSONEq(t, all[strings.TrimSuffix(name, ".json")+".reads.json"], string(reads))

			crossed, err := json.Marshal(e)
			require.NoError(t, err)
			assert.JSONEq(t, given, string(crossed))

			hopped, err := json.Marshal(Pass(e, "one more hop"))
			require.NoError(t, err)
			var after, was map[string]any
			require.NoError(t, json.Unmarshal(hopped, &after))
			require.NoError(t, json.Unmarshal([]byte(given), &was))
			list := "trace"
			if strings.HasPrefix(name, "new-") {
				list = "passed"
			}
			before, _ := was[list].([]any)
			lines := after[list].([]any)
			require.Len(t, lines, len(before)+1)
			assert.Equal(t, before, append([]any(nil), lines[:len(before)]...))
			delete(after, list)
			delete(was, list)
			assert.Equal(t, was, after, "a hop changed more than its line")
			still, err := json.Marshal(e)
			require.NoError(t, err)
			assert.JSONEq(t, given, string(still), "a hop changed the Error it was given")
		})
	}
}

func TestEveryRefusedExampleIsKeptWhole(t *testing.T) {
	refused := examples(t, "refused")
	// 「[Opus 5.5] What only a reader of text can see: a parser hands on the last of the two.」
	for name, given := range examples(t, "twice") {
		refused[name] = given
	}
	for name, given := range refused {
		t.Run(name, func(t *testing.T) {
			received := here.Receive("peer", given)
			assert.Equal(t, "peer did not answer with an Error", received.Title())
			assert.Equal(t, given, received.Raw())
		})
	}
}

// 「[Opus 5.5] A cursor is added to an Error of either shape, and only there.」
func TestACursorIsAddedInTheShapeItArrivedIn(t *testing.T) {
	var e Error
	require.NoError(t, json.Unmarshal([]byte(examples(t, "read")["new-least.json"]), &e))
	placed, err := json.Marshal(Anchored(e, Anchor{X: 1, Y: 2}))
	require.NoError(t, err)
	assert.JSONEq(t, `{"id":"a-1","severity":"SEVERITY_WARN","title":"the page was not saved","surface":"editor","anchor":{"x":1,"y":2}}`, string(placed))
}

// 「[Opus 5.5] A new Error crosses A2A whole, and comes back.」
func TestAnErrorOfTheProtoCrossesA2A(t *testing.T) {
	given := examples(t, "read")["new-full.json"]
	var e Error
	require.NoError(t, json.Unmarshal([]byte(given), &e))
	said, err := e.AsA2A()
	require.NoError(t, err)
	b, err := json.Marshal(said)
	require.NoError(t, err)
	back, err := json.Marshal(here.ReceiveA2A("peer", string(b)))
	require.NoError(t, err)
	assert.JSONEq(t, given, string(back))
}

// 「[Opus 5.5] What is made is in the shape before until its origin is told otherwise.」
func TestAnOriginMakesTheNewShapeOnlyWhenToldTo(t *testing.T) {
	what := What{Severity: Warn, Context: Context{Surface: "s"}, Title: "t", Why: "w", Raw: "r"}
	crossed, err := json.Marshal(From("off").Make(what))
	require.NoError(t, err)
	assert.Contains(t, string(crossed), `"context"`)

	made := From("on").Defined().Make(what)
	crossed, err = json.Marshal(made)
	require.NoError(t, err)
	assert.NotContains(t, string(crossed), `"context"`)
	assert.Contains(t, string(crossed), `"SEVERITY_WARN"`)
	require.Len(t, made.Chain(), 1)
	assert.Equal(t, "on", made.Source())
	assert.Equal(t, "w", made.Why())
	assert.Contains(t, made.Location(), "TestAnOriginMakes")
	assert.True(t, aTime(made.At()))

	dead := From("on").Defined().Make(What{Severity: Panic, Context: Context{Surface: "s"}, Title: "t", RequiresReload: true})
	assert.True(t, dead.RequiresReload())
	assert.Equal(t, Panic, From("on").Defined().Make(What{}).Severity())

	coded := From("on").Defined().Make(What{Severity: Err, Context: Context{Surface: "s"}, Title: "t", Code: Code{Domain: "d", Reason: "R"}, RequiresReload: true})
	code, _ := coded.Code()
	assert.Equal(t, Code{Domain: "d", Reason: "R"}, code)
	assert.True(t, coded.RequiresReload(), "a code of its own lost the reload")
	assert.False(t, made.RequiresReload())

	nowhere := From("on").Defined().Make(What{Severity: Err, Context: Context{Surface: "s", Anchor: &Anchor{X: math.Inf(1)}}, Title: "t"})
	assert.Equal(t, "t", nowhere.Title())
	assert.Nil(t, nowhere.Context().Anchor)
}
