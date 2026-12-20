package sacred

import (
	"encoding/json"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// "each step in the thread should only say their thing, nothing more"
// 「[Opus 5.5] What a hop passes on is what it received, and one line of its own.」
func TestAHopAddsOnlyItsOwnLine(t *testing.T) {
	in := From("kapteyn").Make(What{Severity: Warn, Context: Context{Surface: "reach:grant"}, Title: "the line was refused", Why: "it is ROOT's"})
	out := Pass(Pass(in, "q carried it to kapteyn"), "laye asked q")

	assert.Equal(t, []string{"q carried it to kapteyn", "laye asked q"}, out.Trace())
	assert.Empty(t, in.Trace(), "passing changed what was received")

	before, err := json.Marshal(in)
	require.NoError(t, err)
	after, err := json.Marshal(out)
	require.NoError(t, err)
	var was, is map[string]any
	require.NoError(t, json.Unmarshal(before, &was))
	require.NoError(t, json.Unmarshal(after, &is))
	delete(is, "passed")
	assert.Equal(t, was, is, "a hop changed more than what it passed")
}

// 「[Fable 5.2] The cursor is added where there was none, and never moved.」
func TestTheCursorIsAddedOnceAndNeverMoved(t *testing.T) {
	placed := Anchored(here.Make(What{Severity: Err, Context: Context{Surface: "painter"}, Title: "the partition was not written"}), Anchor{X: 40, Y: 60})
	assert.Equal(t, &Anchor{X: 40, Y: 60}, placed.Context().Anchor)
	assert.Equal(t, &Anchor{X: 40, Y: 60}, Anchored(placed, Anchor{X: 1, Y: 1}).Context().Anchor)
	placed.Context().Anchor.X = 999
	assert.Equal(t, &Anchor{X: 40, Y: 60}, placed.Context().Anchor, "the cursor was written through a read")
}
