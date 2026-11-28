package sacred

import (
	"testing"

	"github.com/stretchr/testify/assert"
)

// "each step in the thread should only say their thing, nothing more"
// 「[Opus 5.5] What a hop passes on is what it received, and one line of its own.」
func TestAHopAddsOnlyItsOwnLine(t *testing.T) {
	in := Error{ID: "err-1", Severity: Warn, Context: Context{Surface: "reach"}, Title: "the line was refused", Why: "it is ROOT's", Trace: []string{"kapteyn refused it"}, At: "2026-11-28T12:00:00Z"}
	out := Pass(in, "q carried it to kapteyn")

	want := in
	want.Trace = []string{"kapteyn refused it", "q carried it to kapteyn"}
	assert.Equal(t, want, out)
	assert.Equal(t, []string{"kapteyn refused it"}, in.Trace, "passing changed what was received")
}
