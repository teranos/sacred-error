package sacred

// "it means threaded through"
// "each step in the thread should only say their thing, nothing more"
//
// 「[Opus 5.5] A hop never makes a new Error out of one it received: it passes the same」
// 「[Opus 5.5] Error on and adds one line to its trace, saying only what that hop did.」

// 「[Opus 5.5] Pass is e as it came, with hop added to its trace. Nothing else of e changes.」
func Pass(e Error, hop string) Error {
	if e.given != nil {
		return e.passedBy(Link{Location: callerOf(2), Message: hop})
	}
	trace := make([]string, 0, len(e.w.Trace)+1)
	trace = append(trace, e.w.Trace...)
	e.w.Trace = append(trace, hop)
	return e
}

// 「[Fable 5.2] Anchored is e as it came, placed at the cursor, when it carries no cursor」
// 「[Fable 5.2] yet: what only the surface that took the click knows.」
func Anchored(e Error, at Anchor) Error {
	if e.w.Context.Anchor == nil {
		if e.given != nil {
			return e.with("anchor", at, func(to *Error) { to.w.Context.Anchor = &at })
		}
		e.w.Context.Anchor = &at
	}
	return e
}
