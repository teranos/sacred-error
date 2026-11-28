package sacred

// "it means threaded through"
// "each step in the thread should only say their thing, nothing more"
//
// 「[Opus 5.5] A hop never makes a new Error out of one it received: it passes the same」
// 「[Opus 5.5] Error on and adds one line to its trace, saying only what that hop did.」

// 「[Opus 5.5] Pass is e as it came, with hop added to its trace. Nothing else of e changes.」
func Pass(e Error, hop string) Error {
	trace := make([]string, 0, len(e.w.Trace)+1)
	trace = append(trace, e.w.Trace...)
	e.w.Trace = append(trace, hop)
	return e
}
