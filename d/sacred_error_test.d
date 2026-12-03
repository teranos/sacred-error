/// 「[Fable 5.2] The D half's tests, as a program built with `-betterC` the way ground is:」
///
///     「[Fable 5.2] ldc2 -betterC -i -Id d/sacred_error_test.d -of=sacred_error_test && ./sacred_error_test」
module sacred_error_test;

import core.stdc.locale : LC_ALL, setlocale;
import core.stdc.stdio : printf;
import core.stdc.stdlib : free;
import sacred_error;
import sacred_report : readDsn;

@nogc nothrow:

__gshared Origin here = Origin("here", null);

bool eq(const(char)[] a, const(char)[] b)
{
    if (a.length != b.length)
        return false;
    foreach (i, c; a)
        if (c != b[i])
            return false;
    return true;
}

bool holds(const(char)[] text, const(char)[] part)
{
    if (part.length > text.length)
        return false;
    foreach (i; 0 .. text.length - part.length + 1)
        if (eq(text[i .. i + part.length], part))
            return true;
    return false;
}

// 「[Fable 5.2] The same JSON `src/lib.rs`, `error.test.ts` and the Swift tests read.」
enum fromRust = `{"id":"err-test-1","severity":"error","context":{"surface":"rust-ffi","region":"deckbuilder","anchor":{"x":100,"y":50}},"title":"deck preset rejected","why":"preset[2].cards is empty","trace":["build_preset_decks"],"raw":"{\"id\":\"x\",\"cards\":[]}","at":"1234us"}`;

/// 「[Fable 5.2] What is received is what is passed on.」
void whatIsReceivedIsWhatIsPassedOn()
{
    auto received = here.receive("build_preset_decks", fromRust);
    assert(eq(received.id, "err-test-1"));
    assert(received.severity == Severity.error);
    assert(eq(received.context.region, "deckbuilder"));
    assert(received.context.placed && received.context.anchor.x == 100 && received.context.anchor.y == 50);
    assert(eq(received.title, "deck preset rejected"));
    assert(eq(received.raw, `{"id":"x","cards":[]}`));
    assert(received.trace.length == 1 && eq(received.trace[0], "build_preset_decks"));
    auto crossed = received.json();
    assert(eq(crossed, fromRust), "what was received is not what is passed on");
    free(crossed.ptr);
    received.release();
}

// "make it so the system cannot lie"
/// 「[Fable 5.2] An answer that is no Error is this layer's finding, with the answer whole.」
void anAnswerThatIsNoErrorIsThisLayersFinding()
{
    static immutable string[] answers = [
        `{"id":"x","severity":"mild","context":{"surface":"s"},"title":"t","why":"","at":"1"}`,
        `{"id":"ERR-1","error":"a runtime line opens only a plugin's route","timestamp":1}`, `{"id":"x"}`,
        `{"id":"","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}`,
        `{"id":"x","severity":"warn","context":{"surface":"s"},"title":null,"why":"","at":"1"}`,
        `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"} and more`,
        "<html><title>502: Bad gateway</title></html>", "",
    ];
    foreach (answered; answers)
    {
        auto received = here.receive("ag", answered);
        assert(eq(received.title, "ag did not answer with an Error"));
        assert(eq(received.raw, answered), "the answer was not kept whole");
        assert(eq(received.source, "here"), "the finding is not this layer's");
        assert(received.severity == Severity.error);
        assert(received.why.length != 0);
        received.release();
    }
}

/// 「[Fable 5.2] An answer that is not text is kept, every byte.」
void anAnswerThatIsNotTextIsKeptWhole()
{
    static immutable char[3] bytes = [0xff, 0xfe, 'x'];
    auto received = here.receive("peer", bytes[]);
    assert(eq(received.raw, "not UTF-8, as base64: //54"));
    received.release();
}

/// 「[Fable 5.2] What a layer makes says who and where, and invents no time.」
void whatIsMadeSaysWhoAndWhere()
{
    What what;
    what.severity = Severity.warn;
    what.context.surface = "errored";
    what.title = "the press was not sent";
    what.why = "mycelia's socket is gone";
    auto first = here.make(what);
    auto second = here.make(what);
    assert(eq(first.source, "here"));
    assert(!eq(first.id, second.id));
    assert(first.at.length == 0, "a time was invented");
    assert(holds(first.location, "sacred_error_test.d:"));
    assert(first.trace.length == 0);
    first.release();
    second.release();
}

/// 「[Fable 5.2] A What that says nothing is itself the Error.」
void aWhatThatSaysNothingIsItselfTheError()
{
    What what;
    what.why = "the store is gone";
    auto made = here.make(what);
    assert(made.severity == Severity.panic);
    assert(eq(made.title, "an Error was made that is not one"));
    assert(holds(made.raw, "the store is gone"), "what was given is not kept");
    made.release();
}

// "each step in the thread should only say their thing, nothing more"
/// 「[Fable 5.2] A hop adds only its own line.」
void aHopAddsOnlyItsOwnLine()
{
    auto came = here.receive("mycelia", fromRust);
    auto passed = pass(came, "ground was handed it by ag");
    assert(came.trace.length == 1, "passing changed what was received");
    assert(passed.trace.length == 2 && eq(passed.trace[1], "ground was handed it by ag"));
    auto crossed = passed.json();
    enum want = `{"id":"err-test-1","severity":"error","context":{"surface":"rust-ffi","region":"deckbuilder","anchor":{"x":100,"y":50}},"title":"deck preset rejected","why":"preset[2].cards is empty","trace":["build_preset_decks","ground was handed it by ag"],"raw":"{\"id\":\"x\",\"cards\":[]}","at":"1234us"}`;
    assert(eq(crossed, want), "a hop changed more than the trace");
    free(crossed.ptr);
    came.release();
    passed.release();
}

/// 「[Fable 5.2] The cursor is added where there was none, and never moved.」
void theCursorIsAddedOnceAndNeverMoved()
{
    What what;
    what.severity = Severity.error;
    what.context.surface = "painter";
    what.title = "the partition was not written";
    auto made = here.make(what);
    auto placed = anchored(made, Anchor(40, 60));
    auto again = anchored(placed, Anchor(1, 1));
    assert(!made.context.placed);
    assert(placed.context.placed && placed.context.anchor.x == 40 && placed.context.anchor.y == 60);
    assert(again.context.anchor.x == 40 && again.context.anchor.y == 60);
    made.release();
    placed.release();
    again.release();
}

// "Stringly-typed envelopes. A failure crossing a layer boundary must be the `Error` type, not a free-form string."
/// 「[Fable 5.2] A code is a reason and its domain, and crosses with the rest.」
void aCodeIsAReasonAndItsDomain()
{
    What what;
    what.severity = Severity.warn;
    what.context.surface = "reach:grant";
    what.title = "the line was refused";
    what.code = Code("qntx", "not_allowed");
    what.path = "/path";
    auto made = here.make(what);
    auto crossed = made.json();
    auto received = here.receive("peer", crossed);
    assert(eq(received.code.domain, "qntx") && eq(received.code.reason, "not_allowed"));
    assert(eq(received.path, "/path"));
    assert(eq(received.id, made.id));
    free(crossed.ptr);
    made.release();
    received.release();

    static immutable string[] halves = [`"not_allowed"`, `{"reason":"not_allowed"}`, `{"domain":"qntx","reason":""}`];
    foreach (code; halves)
    {
        char[256] answered = void;
        enum head = `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","code":`;
        size_t n;
        foreach (c; head)
            answered[n++] = c;
        foreach (c; code)
            answered[n++] = c;
        answered[n++] = '}';
        auto refused = here.receive("peer", answered[0 .. n]);
        assert(eq(refused.title, "peer did not answer with an Error"));
        refused.release();
    }

    What half;
    half.severity = Severity.warn;
    half.context.surface = "s";
    half.title = "t";
    half.code = Code("", "not_allowed");
    auto unmade = here.make(half);
    assert(unmade.severity == Severity.panic && eq(unmade.why, "its code names no domain"));
    unmade.release();
}

/// 「[Fable 5.2] An Error nothing made does not cross, and what is escaped comes back as it was.」
void whatIsWrittenIsWhatIsRead()
{
    SacredError nothing;
    assert(nothing.write(null) == 0);
    assert(pass(nothing, "a hop").made == false);

    What what;
    what.severity = Severity.error;
    what.context.surface = "errored";
    what.title = "it said \"no\"\n\tand a tab \\ and a bell \x07";
    what.why = "café \U0001F600";
    auto made = here.make(what);
    auto crossed = made.json();
    auto received = here.receive("peer", crossed);
    assert(eq(received.title, what.title));
    assert(eq(received.why, what.why));
    free(crossed.ptr);
    made.release();
    received.release();

    auto escaped = here.receive("peer",
            `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"café 😀","why":"","at":"1","unknown":{"a":[1,true,null,"x"]}}`);
    assert(eq(escaped.title, "café \U0001F600"));
    escaped.release();
}

/// 「[Fable 5.2] What CodeRabbit found: each is a way the D half could say what is not so.」
void whatTheReaderRefusesAndKeeps()
{
    // 「[Fable 5.2] A member that is there twice, a number JSON does not have, a place that is not finite.」
    static immutable string[] notOne = [
        `{"id":"x","severity":"warn","context":{"surface":"s"},"context":{"surface":"s","region":"r"},"title":"t","why":"","at":"1"}`,
        `{"id":"x","severity":"warn","context":{"surface":"s","surface":"z"},"title":"t","why":"","at":"1"}`,
        `{"id":"x","severity":"warn","context":{"surface":"s","anchor":{"x":01,"y":2}},"title":"t","why":"","at":"1"}`,
        `{"id":"x","severity":"warn","context":{"surface":"s","anchor":{"x":1e400,"y":2}},"title":"t","why":"","at":"1"}`,
        `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1","more":01}`,
    ];
    foreach (answered; notOne)
    {
        auto received = here.receive("peer", answered);
        assert(eq(received.title, "peer did not answer with an Error"), answered);
        assert(eq(received.raw, answered));
        received.release();
    }

    // 「[Fable 5.2] An Error whose text is not UTF-8 is not passed on as broken text.」
    static immutable char[] broken = `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t` ~ "\xff" ~ `","why":"","at":"1"}`;
    auto notText = here.receive("peer", broken);
    assert(eq(notText.title, "peer did not answer with an Error"));
    assert(holds(notText.raw, "not UTF-8, as base64: "));
    notText.release();

    // 「[Fable 5.2] A long number that is a number is read.」
    auto longOne = here.receive("peer",
            `{"id":"x","severity":"warn","context":{"surface":"s","anchor":{"x":1.000000000000000000000000000000000000000000000000000000000000000,"y":1e+2}},"title":"t","why":"","at":"1"}`);
    assert(longOne.made && eq(longOne.id, "x") && longOne.context.anchor.x == 1 && longOne.context.anchor.y == 100);
    longOne.release();

    // 「[Fable 5.2] An empty path is the whole document, and crosses.」
    auto rooted = here.receive("peer",
            `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","path":"","at":"1"}`);
    assert(rooted.path !is null && rooted.path.length == 0);
    auto crossed = rooted.json();
    assert(holds(crossed, `"path":""`), "the empty path was dropped");
    free(crossed.ptr);
    rooted.release();

    // 「[Fable 5.2] An empty hop is a hop.」
    auto came = here.receive("peer", `{"id":"x","severity":"warn","context":{"surface":"s"},"title":"t","why":"","at":"1"}`);
    auto passed = pass(came, "");
    assert(passed.trace.length == 1 && passed.trace[0].length == 0);
    came.release();
    passed.release();

    // 「[Fable 5.2] A long name does not push the count off the id.」
    static immutable char[300] longName = 'n';
    auto wordy = Origin(longName[], null);
    What what;
    what.severity = Severity.warn;
    what.context.surface = "s";
    what.title = "t";
    auto first = wordy.make(what);
    auto second = wordy.make(what);
    assert(!eq(first.id, second.id), "two Errors have one id");
    first.release();
    second.release();

    // 「[Fable 5.2] A place that is not finite is not a place, in a make or after it.」
    What nowhere = what;
    nowhere.context.placed = true;
    nowhere.context.anchor = Anchor(double.infinity, 1);
    nowhere.requiresReload = true;
    auto refused = here.make(nowhere);
    assert(refused.severity == Severity.panic && eq(refused.why, "its anchor is not a finite place"));
    assert(!refused.context.placed);
    assert(holds(refused.raw, `"requires_reload":true`) && holds(refused.raw, `"anchor"`), "what was given is not kept whole");
    auto text = refused.json();
    // 「[Fable 5.2] The snapshot in raw is text and says inf; the Error's own context carries no such place.」
    assert(holds(text, `"context":{"surface":"s"}`), "what was written is not JSON");
    free(text.ptr);
    refused.release();
    auto made = here.make(what);
    auto unplaced = anchored(made, Anchor(double.nan, 1));
    assert(unplaced.made && eq(unplaced.id, made.id), "the Error was let go of with its place");
    assert(!unplaced.context.placed);
    made.release();
    unplaced.release();
}

/// 「[Fable 5.2] A number is JSON's number whatever the host's locale says a decimal point is.」
void aNumberIsReadAndWrittenInNoLocale()
{
    // 「[Fable 5.2] A locale with a decimal comma, where this host has one.」
    static immutable(char)*[3] commas = ["de_DE.UTF-8", "nl_NL.UTF-8", "fr_FR.UTF-8"];
    bool set;
    foreach (name; commas)
        if (setlocale(LC_ALL, name) !is null)
        {
            set = true;
            break;
        }
    auto received = here.receive("peer",
            `{"id":"x","severity":"warn","context":{"surface":"s","anchor":{"x":1.5,"y":-0.25}},"title":"t","why":"","at":"1"}`);
    assert(received.made && eq(received.id, "x"));
    assert(received.context.anchor.x == 1.5 && received.context.anchor.y == -0.25, "a number was read by the host's locale");
    auto crossed = received.json();
    assert(holds(crossed, `"anchor":{"x":1.5,"y":-0.25}`), "a number was written by the host's locale");
    free(crossed.ptr);
    received.release();
    setlocale(LC_ALL, "C");
    if (!set)
        printf("no locale with a decimal comma on this host: read and written in C only\n");
}

/// 「[Opus 5.5] A DSN is read whole or not at all, and says where to post and how an envelope opens.」
void aDsnSaysWhereToPost()
{
    char[64] dsn = void;
    size_t n;
    foreach (part; 0 .. 3)
        foreach (c; part == 0 ? "https://key" : part == 1 ? "\x40" : "sentry.invalid/42")
            dsn[n++] = c;
    auto d = readDsn(dsn[0 .. n]);
    assert(d.ok, "a DSN was not read");
    char[128] into = void;
    assert(eq(into[0 .. d.url(into[])], "https://sentry.invalid/api/42/envelope/"));
    auto h = into[0 .. d.header(into[])];
    assert(holds(h, dsn[0 .. n]) && h[$ - 1] == '\n', "the DSN is not on the opening line");
    assert(d.url(into[0 .. 5]) == 0, "an address was cut");
    static immutable string[5] no = ["", "sentry.invalid/42", "https://sentry.invalid/42", "https://key", "https://k\"\x40h/1"];
    foreach (text; no)
        assert(!readDsn(text).ok, "what is no DSN was read as one");
    static assert(!readDsn("").ok);
}

extern (C) int main()
{
    aDsnSaysWhereToPost();
    whatIsReceivedIsWhatIsPassedOn();
    anAnswerThatIsNoErrorIsThisLayersFinding();
    anAnswerThatIsNotTextIsKeptWhole();
    whatIsMadeSaysWhoAndWhere();
    aWhatThatSaysNothingIsItselfTheError();
    aHopAddsOnlyItsOwnLine();
    theCursorIsAddedOnceAndNeverMoved();
    aCodeIsAReasonAndItsDomain();
    whatIsWrittenIsWhatIsRead();
    whatTheReaderRefusesAndKeeps();
    aNumberIsReadAndWrittenInNoLocale();
    printf("12 passed\n");
    return 0;
}
