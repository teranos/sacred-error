/// 「[Fable 5.2] The D half's tests, as a program built with `-betterC` the way ground is:」
///
///     「[Fable 5.2] ldc2 -betterC -i -Id d/sacred_error_test.d -of=sacred_error_test && ./sacred_error_test」
module sacred_error_test;

import core.stdc.locale : LC_ALL, setlocale;
import core.stdc.stdio : FILE, fclose, fopen, fread, printf, snprintf;
import core.stdc.stdlib : free, malloc;
import core.stdc.string : strlen;
import core.sys.posix.dirent : closedir, opendir, readdir;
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
    // "Everything that sends to sentry needs to come under centralised management"
    // 「[Opus 5.5] A DSN with a path: Sentry's rule is that the last segment is the project and what」
    // 「[Opus 5.5] is before it the mount, which the address keeps. A node takes errors so.」
    n = 0;
    foreach (part; 0 .. 3)
        foreach (c; part == 0 ? "https://ground" : part == 1 ? "\x40" : "node.invalid/ix/sentry/1")
            dsn[n++] = c;
    auto m = readDsn(dsn[0 .. n]);
    assert(m.ok, "a DSN with a mount was not read");
    assert(eq(m.host, "node.invalid"), m.host);
    assert(eq(m.project, "1"), m.project);
    assert(eq(into[0 .. m.url(into[])], "https://node.invalid/ix/sentry/api/1/envelope/"));
    assert(holds(into[0 .. m.header(into[])], dsn[0 .. n]), "the DSN is not on the opening line");
    static immutable string[7] no = ["", "sentry.invalid/42", "https://sentry.invalid/42", "https://key", "https://k\"\x40h/1",
                                     "https://k\x40h/ix/sentry/", "https://k\x40h/ix/sentry/one"];
    // 「[Opus 5.5] A mount with a query or a fragment in it would put the address outside the path.」
    static immutable string[2] cut = ["https://k\x40h/m#x/1", "https://k\x40h/m?x/1"];
    foreach (text; cut)
        assert(!readDsn(text).ok, "a mount that is no path was read as one");
    foreach (text; no)
        assert(!readDsn(text).ok, "what is no DSN was read as one");
    static assert(!readDsn("").ok);
}

/// 「[Opus 5.5] The file's text without its last line's end, in text the caller frees.」
char[] held(const(char)* folder, const(char)* name)
{
    char[600] path = void;
    snprintf(path.ptr, path.length, "%s/%s", folder, name);
    auto f = fopen(path.ptr, "rb");
    if (f is null)
        return null;
    enum most = 65_536;
    auto text = cast(char*) malloc(most);
    auto n = fread(text, 1, most, f);
    fclose(f);
    assert(n < most, "an example was not read whole");
    if (n && text[n - 1] == '\n')
        n--;
    return text[0 .. n];
}

bool ends(const(char)[] s, const(char)[] with_) => s.length >= with_.length && eq(s[$ - with_.length .. $], with_);

bool alike(const(Link)[] a, const(Link)[] b)
{
    if (a.length != b.length)
        return false;
    foreach (i, ref link; a)
        if (!eq(link.source, b[i].source) || !eq(link.location, b[i].location) || !eq(link.message, b[i].message))
            return false;
    return true;
}

/// 「[Opus 5.5] Every example reads as its .reads.json says, crosses as it came, and takes only a hop's line.」
void everyExampleIsReadAndPassedOnWhole()
{
    enum folder = "examples/read";
    auto d = opendir(folder);
    assert(d !is null, "run from the repository's root");
    int n;
    while (auto entry = readdir(d))
    {
        auto name = entry.d_name.ptr[0 .. strlen(entry.d_name.ptr)];
        if (!ends(name, ".json") || ends(name, ".reads.json"))
            continue;
        n++;
        auto given = held(folder, entry.d_name.ptr);
        char[300] readsName = void;
        snprintf(readsName.ptr, readsName.length, "%.*s.reads.json", cast(int) name.length - 5, name.ptr);
        auto reads = held(folder, readsName.ptr);
        auto came = here.receive("peer", given);
        auto e = here.receive("peer", given);
        auto shaped = defined(came);
        auto want = here.receive("peer", reads);
        printf("%s\n", entry.d_name.ptr);
        assert(eq(e.id, want.id), "its id");
        assert(e.severity == want.severity, "its severity");
        assert(eq(e.title, want.title), "its title");
        assert(eq(e.context.surface, want.context.surface) && eq(e.context.region, want.context.region), "where");
        assert(e.context.placed == want.context.placed, "its anchor");
        assert(!e.context.placed || e.context.anchor == want.context.anchor, "its anchor's place");
        assert(want.at.length == 0 || eq(e.at, want.at), "its time");
        assert(eq(shaped.code.domain, want.code.domain) && eq(shaped.code.reason, want.code.reason), "its code");
        assert(shaped.made && eq(shaped.id, want.id) && eq(shaped.title, want.title) && shaped.severity == want.severity);
        assert(eq(shaped.at, want.at) && eq(shaped.raw, want.raw) && eq(shaped.ffiCall, want.ffiCall));
        assert(alike(shaped.chain, want.chain) && alike(shaped.before, want.before) && alike(shaped.passed, want.passed));
        assert(shaped.context.placed == want.context.placed && shaped.context.anchor == want.context.anchor);
        assert(eq(shaped.context.region, want.context.region) && eq(shaped.path, want.path));
        assert((shaped.path is null) == (want.path is null));
        assert(shaped.requiresReload == e.requiresReload && shaped.requiresReload == want.requiresReload);
        came.release();
        shaped.release();
        assert((e.path is null) == (want.path is null) && eq(e.path, want.path), "its path");
        assert(eq(e.raw, want.raw) && eq(e.ffiCall, want.ffiCall), "its raw or its call");
        assert(alike(e.chain, want.chain), "its chain");
        assert(alike(e.before, want.before), "its before");
        assert(alike(e.passed, want.passed), "its passed");
        auto crossed = e.json();
        auto again = here.receive("peer", crossed);
        auto twice = again.json();
        assert(eq(crossed, twice), "it changed as it crossed");
        if (name[0 .. 4] == "new-")
            assert(eq(crossed, given), "what was received is not what is passed on");

        auto hopped = pass(e, "one \"more\" hop");
        assert(hopped.made && eq(hopped.id, e.id));
        auto lines = hopped.trace;
        assert(lines.length == e.trace.length + 1 && eq(lines[$ - 1], "one \"more\" hop"));
        auto after = hopped.json();
        assert(!holds(given, "colour") || (holds(after, "colour") && holds(after, "mood")), "a later member was dropped");
        auto two = pass(hopped, "");
        assert(two.trace.length == e.trace.length + 2, "a second hop");
        assert(name[0 .. 4] != "new-" || (two.passed.length == e.passed.length + 2 && two.before.length == e.before.length));
        auto unmoved = e.json();
        assert(eq(unmoved, crossed), "a hop changed the Error it was given");
        auto placed = anchored(e, Anchor(7, 8));
        assert(placed.context.placed);
        assert(e.context.placed ? placed.context.anchor == e.context.anchor : placed.context.anchor == Anchor(7, 8));
        free(given.ptr);
        free(reads.ptr);
        free(crossed.ptr);
        free(twice.ptr);
        free(after.ptr);
        free(unmoved.ptr);
        e.release();
        want.release();
        again.release();
        hopped.release();
        two.release();
        placed.release();
    }
    closedir(d);
    assert(n > 0, "no example was read");

    // 「[Opus 5.5] Said here too, so a field both sides left unread is not taken as alike.」
    auto given = held(folder, "new-full.json");
    auto e = here.receive("peer", given);
    assert(e.chain.length == 2 && eq(e.chain[1].message, "connection refused — “é”"));
    assert(eq(e.chain[0].source, "qntx") && eq(e.chain[0].location, "server/phones.go:212"));
    assert(e.before.length == 1 && eq(e.before[0].message, "a press came in"));
    assert(e.passed.length == 1 && eq(e.passed[0].source, "laye"));
    assert(eq(e.ffiCall, "tell") && eq(e.context.region, "press") && e.path !is null && eq(e.raw, "{\"a\":1}\n"));
    assert(eq(e.why, "could not tell the phone: connection refused — “é”"));
    free(given.ptr);
    e.release();
}

void everyRefusedExampleIsKeptWhole(const(char)* folder)
{
    auto d = opendir(folder);
    assert(d !is null, "run from the repository's root");
    int n;
    while (auto entry = readdir(d))
    {
        auto name = entry.d_name.ptr[0 .. strlen(entry.d_name.ptr)];
        if (!ends(name, ".json"))
            continue;
        n++;
        auto given = held(folder, entry.d_name.ptr);
        auto e = here.receive("peer", given);
        printf("%s\n", entry.d_name.ptr);
        assert(eq(e.title, "peer did not answer with an Error"), "it was taken as an Error");
        assert(eq(e.raw, given), "it was not kept whole");
        free(given.ptr);
        e.release();
    }
    closedir(d);
    assert(n > 0, "no example was read");
}

/// 「[Opus 5.5] What is made is in the shape before until its origin is told otherwise.」
void anOriginMakesTheNewShapeOnlyWhenToldTo()
{
    What what;
    what.severity = Severity.warn;
    what.context.surface = "s";
    what.title = "t";
    what.why = "w";
    auto off = here.make(what);
    auto text = off.json();
    assert(holds(text, `"context"`));
    free(text.ptr);
    off.release();
    auto on = Origin("on", null);
    on.defined = true;
    auto made = on.make(what);
    text = made.json();
    assert(!holds(text, `"context"`) && holds(text, `"SEVERITY_WARN"`));
    assert(made.chain.length == 1 && eq(made.chain[0].source, "on") && eq(made.why, "w"));
    assert(holds(made.location, "sacred_error_test.d:"));
    free(text.ptr);
    made.release();
    what.requiresReload = true;
    auto dead = on.make(what);
    assert(dead.requiresReload);
    dead.release();
    what.code = Code("d", "R");
    auto coded = on.make(what);
    assert(coded.requiresReload && eq(coded.code.reason, "R"), "a code of its own lost the reload");
    coded.release();
}

extern (C) int main()
{
    anOriginMakesTheNewShapeOnlyWhenToldTo();
    everyExampleIsReadAndPassedOnWhole();
    everyRefusedExampleIsKeptWhole("examples/refused");
    everyRefusedExampleIsKeptWhole("examples/twice");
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
    printf("16 passed\n");
    return 0;
}
