# sacred-error

One typed failure, in four languages, with one renderer.

`src/lib.rs` is a Rust crate, `src/error.ts` a TypeScript module,
「[Opus 5.5] `src/Error.elm` an Elm package, `Sources/SacredError` a Swift package, and」
「[Opus 5.5] `error.go` a Go package. They are the same value: what serde writes, the」
「[Opus 5.5] others read, down to the spelling of a severity. The tests on each」
side are the whole of the contract, and an unknown severity fails the decode
everywhere rather than defaulting to something survivable.

`src/element.ts` is the render, as a custom element. A `<sacred-error>` mounts
in Svelte, in Elm, and in a plain page, so a failure looks the same wherever
it surfaces — which is the half of the axiom that a shared type alone does
not buy.

[`ERROR.md`](ERROR.md) is the axiom — what it forbids, what it requires, and
what the render looks like, including where the overlay opens.

## Taking it

Rust:

    [dependencies.sacred-error]
    git = "https://github.com/teranos/sacred-error"
    rev = "..."

TypeScript:

    bun add github:teranos/sacred-error

Swift, in `Package.swift` or an XcodeGen `packages:` entry:

    .package(url: "https://github.com/teranos/sacred-error", revision: "...")

「[Opus 5.5] Go:」

    go get github.com/teranos/sacred-error

    import errors "github.com/teranos/sacred-error"

Elm:

    "dependencies": {
        "direct": { "teranos/sacred-error": "..." }
    }

## What belongs here, and what doesn't

Here: the shape, the decoder, the render path, the stylesheet the render
carries with it.

Not here: the buffer. Each consumer keeps its own, with its own id prefix —
`err-rust`, `err-roam`, `err-csa` — because a thread-local cannot be
parameterised at runtime and the clock differs per binary. That leaves each
consumer's error module at roughly fifty lines over these types.

「[Opus 5.5] Also here, for Go: how code holds a failure on its way up, not only what it」
「[Opus 5.5] emits at the edge.」

"but i want sacred-error to be the one"

「[Opus 5.5] `carry.go` builds and wraps over cockroachdb/errors, for stacks, details and」
「[Opus 5.5] sentinels. It replaces [`teranos/errors`](https://github.com/teranos/errors).」

## Building

    nix develop

「[Opus 5.5] Then `cargo test`, `bun test`, `go test ./...` and `elm make --docs=docs.json`.」
「[Opus 5.5] `swift test` runs with Xcode's Swift, outside the nix shell. All five run in CI」
「[Opus 5.5] (`.github/workflows/agree.yml`). `elm make` is」
Elm's own package validator and it is stricter than the compiler: every
exposed value needs documentation, and the module needs to list all of them.
