module Error exposing
    ( Anchor
    , Code
    , Context
    , DragOffset
    , Error
    , Link
    , ListConfig
    , Severity(..)
    , ViewConfig
    , clickAnchorDecoder
    , decode
    , dragOffsetDecoder
    , key
    , styles
    , view
    , viewList
    , viewLogLine
    )

{-| The Error primitive — single source of truth for rendering failures
across every layer (Elm decode failures, JS catches, an FFI envelope's
`errors` field, Rust panic envelopes).

`src/lib.rs` in this repository is the same value in Rust, and the tests
either side are what keep them agreeing.

The contract:

  - **One type, one render.** Every layer that emits a failure
    produces an `Error`. Every surface that displays a failure goes
    through `Error.view`. No bespoke "show this red" divs.
  - **Overlay at the originating surface.** The render is a terminal-
    style block anchored at the surface where the failure happened —
    `context.surface` + `context.region`. NOT a side drawer.
  - **Dark red background, monospace, severity ribbon, structured
    content.**

The Error type carries all the context the developer needs to act on
the failure without opening browser devtools:

  - `id`: stable identity across re-renders + persistence.
  - `severity`: Info / Warn / Error / Panic.
  - `context`: which surface + region surfaced this — used for
    placement.
  - `title`: one-line summary the developer reads first.
  - `why`: the cause chain — for a decode failure the field path +
    expected vs got; for an FFI failure the call + arg.
  - `trace`: the chain of events leading up to the failure, drained
    from whatever trace bus the emitter keeps.
  - `raw`: optional sample of the failing payload — useful for decode
    failures where the developer wants to see what came in.
  - `at`: a timestamp, in whatever form the emitter has. Empty when it
    has no clock, because an invented one would be a lie.


# The value

@docs Error, Severity, Context, Anchor, Code, Link


# Reading one off the wire

@docs decode, key


# Drawing it

@docs view, ViewConfig, viewList, ListConfig, viewLogLine, styles


# Moving it

@docs clickAnchorDecoder, DragOffset, dragOffsetDecoder

-}

import Dict exposing (Dict)
import Html exposing (Html, button, div, node, span, text)
import Html.Attributes as A exposing (class)
import Html.Events as E
import Html.Keyed
import Json.Decode as D


{-| One failure, whole. Every layer that can fail emits this, and every
surface that shows a failure renders this — there is no second shape and no
place where it degrades to a sentence.
-}
type alias Error =
    { id : String
    , severity : Severity
    , context : Context
    , title : String
    , why : String
    , trace : List String
    , raw : Maybe String
    , at : String
    , code : Maybe Code
    , path : Maybe String
    , source : Maybe String
    , call : Maybe String
    , location : Maybe String
    , jsStack : Maybe String
    , rawStderr : Maybe String
    , requiresReload : Bool
    , chain : List Link
    , before : List Link
    , passed : List Link
    }


{-| What a program reads: a reason, and the domain whose word it is.
-}
type alias Code =
    { domain : String
    , reason : String
    }


{-| One thing said, by whom, and from which line of code. Empty is not said.
-}
type alias Link =
    { source : String
    , location : String
    , message : String
    }


{-| A closed set of four. An unknown label fails the decode rather than
falling back to `Info` — a failure that arrives mislabelled is worse than
one that arrives loudly broken.
-}
type Severity
    = Info
    | Warn
    | LevelError
    | Panic


{-| Where it happened, which is what decides where it is drawn. `surface` is
the placement, `region` narrows it, and `anchor` is the cursor when there was
one.
-}
type alias Context =
    { surface : String
    , region : Maybe String
    , anchor : Maybe Anchor
    }


{-| Pixel position the overlay anchors at, captured from
`MouseEvent.clientX/clientY` at the moment the failing action fired.
Developer mental model: *"I click on
something, it doesn't work, error right there where my cursor is."*
The Error opens AT this position rather than at the surface's
bounding box, so the read is local to the interaction.

`Nothing` for port-triggered failures (async payload decode failures
where no cursor was involved) — those fall back to surface-bounding-
box anchoring.
-}
type alias Anchor =
    { x : Float
    , y : Float
    }


{-| Stable identity for keyed render. Same role as `Card.key`. The
same Error in the LOG mirror and at the contextual overlay maps to
the SAME DOM node — a re-render doesn't destroy + reconstruct it.
-}
key : Error -> String
key e =
    e.id



-- DECODER ------------------------------------------------------------


{-| Decode the typed Error from any cross-boundary envelope. The wire
shape is the same on the JS side (port payloads, FFI envelope's
`errors` field, panic envelopes) and (forthcoming Slice 4) on the
Rust side via serde — bytes-compatible.
-}
decode : D.Decoder Error
decode =
    D.map2 (\context surface -> context == Nothing && surface /= Nothing)
        (D.maybe (D.field "context" (D.succeed ())))
        (D.maybe (D.field "surface" (D.succeed ())))
        |> D.andThen
            (\defined ->
                if defined then
                    decodeDefined

                else
                    decodeBefore
            )


{-| The shape before error.proto. Its why is one link, and its trace does not
say which lines came afterwards.
-}
decodeBefore : D.Decoder Error
decodeBefore =
    D.succeed Error
        |> required "id" filled
        |> required "severity" decodeSeverity
        |> required "context" decodeContext
        |> required "title" filled
        |> required "why" D.string
        |> with (optional "trace" (D.list D.string) |> D.map (Maybe.withDefault []))
        |> with (optional "raw" D.string)
        |> required "at" D.string
        |> with (optional "code" decodeCode)
        |> with (optional "path" D.string)
        |> with (optional "source" D.string)
        |> with (optional "ffi_call" D.string)
        |> with (optional "location" D.string)
        |> with (optional "js_stack" D.string)
        |> with (optional "raw_stderr" D.string)
        |> with (optional "requires_reload" D.bool |> D.map (Maybe.withDefault False))
        |> with (D.succeed [])
        |> with (D.succeed [])
        |> with (D.succeed [])
        |> D.map
            (\e ->
                { e
                    | chain =
                        List.filter ((/=) (Link "" "" ""))
                            [ Link (Maybe.withDefault "" e.source) (Maybe.withDefault "" e.location) e.why ]
                    , before =
                        List.map (Link "" "") e.trace
                            ++ (case Maybe.withDefault "" e.rawStderr of
                                    "" ->
                                        []

                                    stderr_ ->
                                        [ Link "stderr" "" stderr_ ]
                               )
                            ++ List.filter (.message >> (/=) "")
                                [ Link "js_stack" "" (Maybe.withDefault "" e.jsStack)
                                , Link "at"
                                    ""
                                    (if isTime e.at then
                                        ""

                                     else
                                        e.at
                                    )
                                , Link "requires_reload"
                                    ""
                                    (if e.requiresReload && e.code /= Nothing then
                                        "true"

                                     else
                                        ""
                                    )
                                ]
                    , code =
                        if e.requiresReload && e.code == Nothing then
                            Just reload

                        else
                            e.code
                }
            )


{-| The shape of error.proto.
-}
decodeDefined : D.Decoder Error
decodeDefined =
    D.map3 (\c b p -> { chain = c, before = b, passed = p })
        (links "chain")
        (links "before")
        (links "passed")
        |> D.andThen
            (\l ->
                let
                    first of_ =
                        List.head l.chain |> Maybe.map of_ |> Maybe.andThen unlessEmpty
                in
                D.succeed Error
                    |> required "id" filled
                    |> required "severity" decodeDefinedSeverity
                    |> with
                        (D.map3 Context
                            (D.field "surface" filled)
                            (said "region")
                            (optional "anchor" decodeDefinedAnchor)
                        )
                    |> required "title" filled
                    |> with (D.succeed (String.join ": " (List.map .message l.chain)))
                    |> with (D.succeed (List.map .message (l.before ++ l.passed)))
                    |> with (said "raw")
                    |> with (optional "at" time |> D.map (Maybe.withDefault ""))
                    |> with (optional "code" decodeCode)
                    |> with (optional "path" D.string)
                    |> with (D.succeed (first .source))
                    |> with (said "call")
                    |> with (D.succeed (first .location))
                    |> with (D.succeed Nothing)
                    |> with (D.succeed Nothing)
                    |> with (D.succeed False)
                    |> with (D.succeed l.chain)
                    |> with (D.succeed l.before)
                    |> with (D.succeed l.passed)
                    |> D.map (\e -> { e | requiresReload = e.code == Just reload || List.member (Link "requires_reload" "" "true") e.before })
            )


with : D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
with aDec fDec =
    D.map2 (\f a -> f a) fDec aDec


required : String -> D.Decoder a -> D.Decoder (a -> b) -> D.Decoder b
required field aDec fDec =
    with (D.field field aDec) fDec


{-| Absent and null are absent. What is there and is not what it should be fails.
-}
optional : String -> D.Decoder a -> D.Decoder (Maybe a)
optional field dec =
    D.maybe (D.field field D.value)
        |> D.andThen
            (\there ->
                case there of
                    Nothing ->
                        D.succeed Nothing

                    Just _ ->
                        D.field field (D.nullable dec)
            )


said : String -> D.Decoder (Maybe String)
said field =
    optional field D.string |> D.map (Maybe.andThen unlessEmpty)


unlessEmpty : String -> Maybe String
unlessEmpty s =
    if s == "" then
        Nothing

    else
        Just s


filled : D.Decoder String
filled =
    D.string
        |> D.andThen
            (\s ->
                if s == "" then
                    D.fail "it is empty"

                else
                    D.succeed s
            )


{-| The code of an Error a person gets past by reloading the page.
-}
reload : Code
reload =
    Code "laye" "RELOAD_REQUIRED"


decodeCode : D.Decoder Code
decodeCode =
    D.map2 Code (D.field "domain" filled) (D.field "reason" filled)


links : String -> D.Decoder (List Link)
links field =
    let
        word name =
            optional name D.string |> D.map (Maybe.withDefault "")
    in
    optional field (D.list (keyed (D.map3 Link (word "source") (word "location") (word "message"))))
        |> D.map (Maybe.withDefault [])


{-| Only an object: what has no fields has none that are missing.
-}
keyed : D.Decoder a -> D.Decoder a
keyed dec =
    D.keyValuePairs D.value |> D.andThen (\_ -> dec)


decodeDefinedAnchor : D.Decoder Anchor
decodeDefinedAnchor =
    let
        axis name =
            optional name D.float |> D.map (Maybe.withDefault 0)
    in
    keyed (D.map2 Anchor (axis "x") (axis "y"))


{-| A time as RFC 3339 writes one.
-}
time : D.Decoder String
time =
    D.string
        |> D.andThen
            (\s ->
                if isTime s then
                    D.succeed s

                else
                    D.fail "at is not a time"
            )


isTime : String -> Bool
isTime s =
    let
        digits t =
            t /= "" && String.all Char.isDigit t

        number from to =
            String.slice from to s |> String.toInt |> Maybe.withDefault -1

        shaped shape t =
            String.length shape
                == String.length t
                && List.all identity
                    (List.map2
                        (\want c ->
                            if want == '0' then
                                Char.isDigit c

                            else
                                want == c
                        )
                        (String.toList shape)
                        (String.toList t)
                    )

        year =
            number 0 4

        leap =
            modBy 4 year == 0 && (modBy 100 year /= 0 || modBy 400 year == 0)

        most =
            case number 5 7 of
                2 ->
                    if leap then
                        29

                    else
                        28

                4 ->
                    30

                6 ->
                    30

                9 ->
                    30

                11 ->
                    30

                _ ->
                    31

        zone t =
            t
                == "Z"
                || ((shaped "+00:00" t || shaped "-00:00" t)
                        && (String.slice 1 3 t <= "23")
                        && (String.slice 4 6 t <= "59")
                   )

        rest =
            String.dropLeft 19 s

        fractioned =
            if String.startsWith "." rest then
                let
                    zoneAt =
                        String.toList (String.dropLeft 1 rest) |> countDigits 0
                in
                digits (String.slice 1 (1 + zoneAt) rest) && zone (String.dropLeft (1 + zoneAt) rest)

            else
                zone rest
    in
    shaped "0000-00-00T00:00:00" (String.left 19 s)
        && (number 5 7 >= 1 && number 5 7 <= 12)
        && (number 8 10 >= 1 && number 8 10 <= most)
        && (number 11 13 <= 23 && number 14 16 <= 59 && number 17 19 <= 59)
        && fractioned


countDigits : Int -> List Char -> Int
countDigits n chars =
    case chars of
        c :: more ->
            if Char.isDigit c then
                countDigits (n + 1) more

            else
                n

        [] ->
            n


decodeDefinedSeverity : D.Decoder Severity
decodeDefinedSeverity =
    oneOfLabels
        [ ( "SEVERITY_INFO", Info )
        , ( "SEVERITY_WARN", Warn )
        , ( "SEVERITY_ERROR", LevelError )
        , ( "SEVERITY_PANIC", Panic )
        ]


decodeSeverity : D.Decoder Severity
decodeSeverity =
    oneOfLabels [ ( "info", Info ), ( "warn", Warn ), ( "error", LevelError ), ( "panic", Panic ) ]


oneOfLabels : List ( String, Severity ) -> D.Decoder Severity
oneOfLabels labels =
    D.string
        |> D.andThen
            (\s ->
                case Dict.get s (Dict.fromList labels) of
                    Just severity ->
                        D.succeed severity

                    Nothing ->
                        D.fail ("unknown severity " ++ s)
            )


decodeContext : D.Decoder Context
decodeContext =
    D.map3 Context
        (D.field "surface" filled)
        (optional "region" D.string)
        (optional "anchor" decodeAnchor)


decodeAnchor : D.Decoder Anchor
decodeAnchor =
    D.map2 Anchor
        (D.field "x" D.float)
        (D.field "y" D.float)


{-| Decoder you can attach to a DOM event (typically `click`) via
`Html.Events.on "click" clickAnchorDecoder` so the Msg constructor
receives the cursor position. The shape mirrors `MouseEvent`'s
`clientX`/`clientY`. Call site:

    onClickCapturingAnchor : (Anchor -> msg) -> Html.Attribute msg
    onClickCapturingAnchor toMsg =
        Html.Events.on "click" (D.map toMsg Error.clickAnchorDecoder)

-}
clickAnchorDecoder : D.Decoder Anchor
clickAnchorDecoder =
    D.map2 Anchor
        (D.field "clientX" D.float)
        (D.field "clientY" D.float)


{-| Cursor position WITHIN the event target — the grab-offset for
drag. `MouseEvent.offsetX/Y` reports the click coordinates relative
to the target element's padding-edge. For a titlebar click, that's
the cursor's position inside the titlebar, which (since the titlebar
sits at the top of the box) is approximately the cursor's position
inside the box.

Used by `ErrorDragStarted` to capture the grab-offset directly from
the DOM event — avoids having to know where the box actually
rendered (which depends on the corner-flip logic).
-}
type alias DragOffset =
    { offsetX : Float
    , offsetY : Float
    }


{-| Read a [`DragOffset`](#DragOffset) off a `mousedown`, so the box moves
from where it was grabbed rather than jumping its corner to the cursor.
-}
dragOffsetDecoder : D.Decoder DragOffset
dragOffsetDecoder =
    D.map2 DragOffset
        (D.field "offsetX" D.float)
        (D.field "offsetY" D.float)



-- VIEW ---------------------------------------------------------------


{-| Render config. Mirrors `Card.Config`'s polymorphic-msg pattern so
the parent wires its concrete Msg in:

  - `onDismiss errorId` — close button click
  - `onDragStart errorId anchor` — titlebar mousedown captures the
    cursor position so the parent can compute the drag offset
  - `position` — when present, overrides `error.context.anchor`
    (used to render the dragged position). When `Nothing`, the
    renderer falls back to `error.context.anchor` (the cursor where
    the failure occurred).
  - `viewport` — used to decide which CORNER of the box the cursor
    anchors to. Classic-OS context-menu behavior: open down-right
    normally; flip to down-left when click is near the right edge,
    up-right when near the bottom edge, up-left in the bottom-right
    corner. The box itself is never shifted away from the cursor —
    only the choice of which corner the cursor sits on.
-}
type alias ViewConfig msg =
    { onDismiss : String -> msg
    , onDragStart : String -> DragOffset -> msg
    , position : Maybe Anchor
    , viewport : { w : Float, h : Float }
    , -- Optional build watermark. Per developer mental model the
      -- error window should carry build/commit info as a tiny
      -- minifooter so it's immediately obvious WHICH build
      -- produced the failure. `Nothing` = no footer (build info
      -- not yet loaded). String is rendered verbatim.
      buildLabel : Maybe String
    }


{-| Canonical render — a classic-OS-style window overlay anchored at
the failing interaction:

  - Titlebar at top, severity-tinted, with the failure label.
  - Square close button (×) pinned to the upper-right corner.
  - Titlebar is the drag handle (mousedown starts drag).
  - Body: `error: <title>` → `why: <reason>` → `trace: <chain>`.
  - Anchor: spawns AT the cursor where the failure originated. No
    clamping; off-screen overflow recovered via drag.

`onDismiss` wires the close button. `onDragStart` wires the titlebar
mousedown for drag. Dismissal is a state
transition on the same DOM element, not destroy + reconstruct.
-}
view : ViewConfig msg -> Error -> Html msg
view cfg e =
    let
        positionAttrs =
            case cfg.position of
                Just dragged ->
                    -- User dragged the box; use the exact position
                    -- they put it at. No flip — respect their choice.
                    [ A.class "tsot-error-anchored"
                    , A.style "left" (String.fromFloat dragged.x ++ "px")
                    , A.style "top" (String.fromFloat dragged.y ++ "px")
                    ]

                Nothing ->
                    case e.context.anchor of
                        Just cursor ->
                            cornerAnchorAttrs cursor cfg.viewport

                        Nothing ->
                            -- Port-triggered (no cursor anchor):
                            -- center on screen, in-your-face, no
                            -- cropping. The bottom-left fallback
                            -- before this lost information at the
                            -- viewport edge — exactly the failure
                            -- mode the axiom forbids (errors are
                            -- sacred, never collapsed/cropped).
                            centerScreenAttrs
    in
    div
        ([ class "tsot-error"
         , class ("tsot-error--" ++ severityClass e.severity)
         , A.attribute "data-error-id" e.id
         , A.attribute "data-surface" e.context.surface
         , -- Clicks inside the overlay must NOT bubble to the global
           -- `Browser.Events.onClick` cursor capture — otherwise
           -- clicking inside the overlay would re-anchor the next
           -- error to the click point inside this overlay. The empty
           -- string id is a no-op in the parent's update (no live
           -- Error has id "").
           E.stopPropagationOn "click" (D.succeed ( cfg.onDismiss "", True ))
         ]
            ++ (case e.context.region of
                    Just r ->
                        [ A.attribute "data-region" r ]

                    Nothing ->
                        []
               )
            ++ positionAttrs
        )
        [ viewTitlebar cfg e
        , div [ class "tsot-error-body" ]
            (viewField "error:" e.title [ class "tsot-error-title" ]
                :: viewField "why:" e.why [ class "tsot-error-why" ]
                :: viewTrace e.trace
                ++ viewRaw e.raw
            )
        , viewBuildFooter cfg.buildLabel
        ]


{-| Tiny build/commit minifooter so the developer immediately knows
which build produced the failure. Per the developer mental model:
errors are sacred, and "what build was running" is a sacred bit of
context every error carries with it.
-}
viewBuildFooter : Maybe String -> Html msg
viewBuildFooter maybeLabel =
    case maybeLabel of
        Just label ->
            div [ class "tsot-error-buildfooter" ] [ text label ]

        Nothing ->
            text ""


{-| Port-triggered errors (no cursor anchor) used to fall back to
"surface bounding box" anchoring — in practice that meant bottom-
left of the screen, with the overlay's outer `overflow: hidden`
cropping the body text. Truth-destroying. The axiom forbids it.

New fallback: center on screen, fixed position, with a high z-index
so the overlay covers whatever surface it came from. The body's
`max-height: 80vh` + `overflow-y: auto` lets it scroll if the
content is huge, but the box itself is large enough that ordinary
errors fit without scrolling.
-}
centerScreenAttrs : List (Html.Attribute msg)
centerScreenAttrs =
    [ A.class "tsot-error-anchored"
    , A.class "tsot-error-centered"
    , A.style "top" "50%"
    , A.style "left" "50%"
    , A.style "transform" "translate(-50%, -50%)"
    ]


{-| Decide which corner of the box the cursor sits on so the box
opens INTO the viewport. Classic-OS context-menu behavior:

  - Down-right (normal): cursor at the box's top-LEFT corner —
    emit `left = cursor.x + 8; top = cursor.y + 8`.
  - Down-left (cursor near right edge): cursor at top-RIGHT corner —
    emit `right = viewport.w - cursor.x + 8; top = cursor.y + 8`.
  - Up-right (cursor near bottom edge): cursor at bottom-LEFT corner —
    emit `left = cursor.x + 8; bottom = viewport.h - cursor.y + 8`.
  - Up-left (bottom-right corner of viewport): cursor at bottom-RIGHT
    corner — emit `right = ...; bottom = ...`.

`approxBoxW`/`approxBoxH` estimate the rendered size for the flip
decision. The box itself sizes via `.tsot-error` CSS; constants
match closely enough that the flip fires when the box WOULD overflow.

The cursor is always on a corner of the box; the box never shifts
AWAY from the cursor. Only the direction it opens changes.
-}
cornerAnchorAttrs :
    Anchor
    -> { w : Float, h : Float }
    -> List (Html.Attribute msg)
cornerAnchorAttrs cursor viewport =
    let
        approxBoxW =
            -- .tsot-error width is 28rem at 16px root = 448px.
            448

        approxBoxH =
            -- Conservative minimum so we flip when there's not
            -- enough room for even a minimal box below the cursor.
            -- Real boxes can be taller; user can drag if needed.
            120

        offset =
            8

        flipHorizontal =
            cursor.x + offset + approxBoxW > viewport.w

        flipVertical =
            cursor.y + offset + approxBoxH > viewport.h

        horizontalStyle =
            if flipHorizontal then
                A.style "right"
                    (String.fromFloat (viewport.w - cursor.x + offset) ++ "px")

            else
                A.style "left" (String.fromFloat (cursor.x + offset) ++ "px")

        verticalStyle =
            if flipVertical then
                A.style "bottom"
                    (String.fromFloat (viewport.h - cursor.y + offset) ++ "px")

            else
                A.style "top" (String.fromFloat (cursor.y + offset) ++ "px")
    in
    [ A.class "tsot-error-anchored"
    , horizontalStyle
    , verticalStyle
    ]


{-| Classic-OS titlebar — severity-tinted bar across the top with the
window label, a square × close button pinned to the upper-right
corner, and the whole bar acting as the drag handle (mousedown
starts drag). Close-button mousedown stops propagation so it
doesn't also trigger a drag.
-}
viewTitlebar : ViewConfig msg -> Error -> Html msg
viewTitlebar cfg e =
    div
        [ class "tsot-error-titlebar"
        , E.on "mousedown" (D.map (cfg.onDragStart e.id) dragOffsetDecoder)
        ]
        [ span [ class "tsot-error-titlebar-label" ]
            [ text (severityLabel e.severity ++ " — " ++ e.context.surface) ]
        , button
            [ class "tsot-error-titlebar-close"
            , A.attribute "aria-label" "close"
            , E.onClick (cfg.onDismiss e.id)
            , -- Stop mousedown bubbling so the close button doesn't
              -- ALSO start a drag on the titlebar behind it.
              E.stopPropagationOn "mousedown" (D.succeed ( cfg.onDismiss "", True ))
            ]
            [ text "\u{00D7}" ]
        ]




viewField : String -> String -> List (Html.Attribute msg) -> Html msg
viewField label value valueAttrs =
    div [ class "tsot-error-field" ]
        [ span [ class "tsot-error-label" ] [ text label ]
        , span ([ class "tsot-error-value" ] ++ valueAttrs) [ text value ]
        ]


viewTrace : List String -> List (Html msg)
viewTrace trace =
    if List.isEmpty trace then
        []

    else
        [ div [ class "tsot-error-field tsot-error-field--trace" ]
            [ span [ class "tsot-error-label" ] [ text "trace:" ]
            , div [ class "tsot-error-trace" ]
                (List.map
                    (\line ->
                        div [ class "tsot-error-trace-line" ] [ text line ]
                    )
                    trace
                )
            ]
        ]


viewRaw : Maybe String -> List (Html msg)
viewRaw raw =
    case raw of
        Just sample ->
            [ div [ class "tsot-error-field tsot-error-field--raw" ]
                [ span [ class "tsot-error-label" ] [ text "raw:" ]
                , Html.pre [ class "tsot-error-raw" ] [ text sample ]
                ]
            ]

        Nothing ->
            []






{-| List-level render config. The high-level entry point for any
consumer rendering a `List Error` (e.g. an app's top-level overlay
layer). Bundles the per-error config + the parent's drag-override
state so the primitive owns layout end-to-end:

  - `onDismiss` / `onDragStart` — same as `ViewConfig`.
  - `viewport` — used both by per-error corner-flip AND by the
    cascade so a cascading-on-spam list never walks off-screen
    (sacred-errors axiom: errors land in front of the user).
  - `buildLabel` — same as `ViewConfig`.
  - `positions` — Dict of error-id → user-dragged anchor. Errors
    in this dict skip cascade and render at the dragged position.
    Parent updates this on `onDragStart` / `ErrorDragMoved` /
    `ErrorDragEnded`.

The parent doesn't compute layout. Just supply the inputs.
-}
type alias ListConfig msg =
    { onDismiss : String -> msg
    , onDragStart : String -> DragOffset -> msg
    , viewport : { w : Float, h : Float }
    , buildLabel : Maybe String
    , positions : Dict String Anchor
    }


{-| Render a `List Error` as a keyed top-level overlay layer. This
is the entry point every consumer should call — it owns:

  - Filtering to only the errors carrying a cursor anchor (the
    anchored set; surface-anchored errors go through the per-surface
    `view` calls inline at the surface that owns them).
  - The cascade algorithm: when spam-clicking generates many errors
    at the same cursor pixel, each successive window steps diagonally
    by (24, 24) so titlebars and × close buttons stay grabbable.
  - Viewport-awareness: the cascade wraps SNAKE-STYLE within the
    viewport rather than walking off-screen. After the viewport is
    full it falls back to overlap rather than violating the
    sacred-errors "land in front of the user" axiom.
  - Per-error drag-overrides (`positions`).
  - `Html.Keyed` identity so the same Error.id maps to the same DOM
    node across re-renders.
-}
viewList : ListConfig msg -> List Error -> Html msg
viewList cfg errors =
    let
        anchored =
            List.filter (\e -> e.context.anchor /= Nothing) errors

        -- Walk the list in order, accumulating each error's
        -- rendered top-left so later errors cascade away from
        -- earlier ones' positions. Drag overrides skip the cascade
        -- but still count as occupied positions for subsequent
        -- errors.
        layoutStep e ( occupied, acc ) =
            let
                topLeft =
                    case Dict.get e.id cfg.positions of
                        Just dragged ->
                            dragged

                        Nothing ->
                            case e.context.anchor of
                                Just cursor ->
                                    effectivePosition cfg.viewport occupied cursor

                                Nothing ->
                                    { x = 0, y = 0 }
            in
            ( topLeft :: occupied
            , ( e, topLeft ) :: acc
            )

        ( _, withPositions ) =
            List.foldl layoutStep ( [], [] ) anchored

        viewOne ( e, pos ) =
            ( key e
            , view
                { onDismiss = cfg.onDismiss
                , onDragStart = cfg.onDragStart
                , position = Just pos
                , viewport = cfg.viewport
                , buildLabel = cfg.buildLabel
                }
                e
            )
    in
    Html.Keyed.node "div"
        [ class "tsot-anchored-errors" ]
        -- foldl reverses; re-reverse for stable render order.
        (List.map viewOne (List.reverse withPositions))


{-| Internal: compute the box's rendered top-left position from
the cursor anchor, corner-flipping near viewport edges and cascade-
offsetting away from `existing` positions (which are themselves
top-lefts of previously-placed boxes).

Unifies corner-flip + cascade. When the natural (cursor + 8, +8)
position would clip the viewport right/bottom edge, the box opens
to the LEFT or UP respectively. Cascade then walks diagonally from
that flipped natural position; when the cascade would itself walk
off-screen, the snake wraps to the next column. After the viewport
is exhausted the natural top-left is returned — sacred-errors
axiom forbids off-screen placement even when the viewport is full;
overlap is the lesser evil.

The 80% overlap threshold: a candidate position is acceptable iff
its overlap area with EVERY existing rectangle is ≤ 80% of the new
rectangle's area. Single isolated errors land exactly at the
(corner-flipped) natural position.
-}
effectivePosition : { w : Float, h : Float } -> List Anchor -> Anchor -> Anchor
effectivePosition viewport existing cursor =
    let
        boxW =
            448

        boxH =
            180

        boxArea =
            boxW * boxH

        offset =
            8

        slack =
            12

        -- Corner-flipped natural top-left from cursor.
        naturalX =
            if cursor.x + offset + boxW > viewport.w - slack then
                cursor.x - offset - boxW

            else
                cursor.x + offset

        naturalY =
            if cursor.y + offset + boxH > viewport.h - slack then
                cursor.y - offset - boxH

            else
                cursor.y + offset

        natural =
            { x = naturalX, y = naturalY }

        ovArea a b =
            let
                dx =
                    max 0 (min (a.x + boxW) (b.x + boxW) - max a.x b.x)

                dy =
                    max 0 (min (a.y + boxH) (b.y + boxH) - max a.y b.y)
            in
            dx * dy

        overlapTooMuch cur a =
            ovArea cur a / boxArea > 0.8

        fitsInViewport cur =
            (cur.x + boxW <= viewport.w - slack)
                && (cur.y + boxH <= viewport.h - slack)
                && (cur.x >= slack)
                && (cur.y >= slack)

        -- Snake-cascade from natural. Columns wrap when the
        -- accumulated Y offset would push the box past the
        -- viewport's bottom.
        rowsAvailable =
            max 1
                (floor ((viewport.h - slack - natural.y - boxH) / 24))

        candidate n =
            let
                col =
                    n // rowsAvailable

                row =
                    modBy rowsAvailable n
            in
            { x = natural.x + toFloat (col * 32)
            , y = natural.y + toFloat (row * 24)
            }

        firstValid n =
            if n > 999 then
                natural

            else
                let
                    cur =
                        candidate n
                in
                if not (fitsInViewport cur) then
                    natural

                else if List.any (overlapTooMuch cur) existing then
                    firstValid (n + 1)

                else
                    cur
    in
    firstValid 0


{-| Stripped historical mirror for the LOG drawer. Same content but
inline, no overlay positioning, no dismiss affordance. Used for
recovering past errors in a session timeline. NOT for live attention
— that's `view`.
-}
viewLogLine : Error -> Html msg
viewLogLine e =
    div [ class "tsot-error-log-line" ]
        [ span [ class ("tsot-error-tag tsot-error--" ++ severityClass e.severity) ]
            [ text (severityLabel e.severity) ]
        , text " "
        , span [ class "tsot-error-log-surface" ] [ text e.context.surface ]
        , text " — "
        , span [ class "tsot-error-log-title" ] [ text e.title ]
        , text " · "
        , span [ class "tsot-error-log-why" ] [ text e.why ]
        ]


severityClass : Severity -> String
severityClass s =
    case s of
        Info ->
            "info"

        Warn ->
            "warn"

        LevelError ->
            "error"

        Panic ->
            "panic"


severityLabel : Severity -> String
severityLabel s =
    case s of
        Info ->
            "info"

        Warn ->
            "warn"

        LevelError ->
            "error"

        Panic ->
            "PANIC"



-- STYLES -------------------------------------------------------------


{-| All Error-internal CSS — the visual contract of the primitive.
Returned as a `<style>` element that Main mounts once at the top of
the page (same pattern as `Card.styles`). The CSS travels with the
module; new components that adopt the Error primitive don't need to
copy any styling.
-}
styles : Html msg
styles =
    node "style" [] [ text errorCss ]


errorCss : String
errorCss =
    """
    /* --- Error overlay -------------------------------------------- */
    /* Classic-OS-style window: titlebar + body. Anchor position is
       caller-driven (position:absolute by default; the cursor-
       anchored case overrides to position:fixed via inline style). */
    .tsot-error {
      position: absolute;
      z-index: 1000;
      min-width: 18rem;
      /* Sized to fit content — no fixed width, no forced overflow
         hiding. Truth first, polish second. The previous
         `width: 28rem; overflow: hidden` cropped long error
         messages mid-sentence, exactly the failure mode the
         axiom forbids. */
      min-width: 24rem;
      max-width: min(48rem, calc(100vw - 2rem));
      background: #2a0c0c;
      border: 1px solid #4a1414;
      border-radius: 4px;
      box-shadow: 0 4px 16px rgba(0, 0, 0, 0.6);
      color: #ddd;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 0.75rem;
      line-height: 1.4;
      display: flex;
      flex-direction: column;
    }

    /* Center-screen variant — port-triggered errors with no cursor
       anchor open here. High z-index so the overlay covers the
       surface it came from; the developer can't miss it. */
    .tsot-error-centered {
      z-index: 9999;
      max-height: calc(100vh - 2rem);
    }

    /* Classic-OS titlebar — severity-tinted band across the top.
       `position: relative` so the close-button's absolute corner
       positioning anchors here. Cursor `move` signals the drag
       affordance (titlebar is the drag handle). */
    .tsot-error-titlebar {
      position: relative;
      display: flex;
      align-items: center;
      gap: 0.5rem;
      padding: 0.2rem 1.6rem 0.2rem 0.55rem;
      border-bottom: 1px solid #4a1414;
      user-select: none;
      cursor: move;
    }
    /* Cursor-anchored variant — position:fixed. The actual edge
       (left vs right, top vs bottom) is set by Elm inline so the
       cursor sits on whichever box corner has room. Classic-OS
       context-menu behavior. */
    .tsot-error-anchored {
      position: fixed;
    }

    .tsot-error--info .tsot-error-titlebar { background: linear-gradient(#1a1a3a, #0e0e22); }
    .tsot-error--warn .tsot-error-titlebar { background: linear-gradient(#3a2a0a, #1f1605); }
    .tsot-error--error .tsot-error-titlebar { background: linear-gradient(#3a0a0a, #1f0505); }
    .tsot-error--panic .tsot-error-titlebar { background: linear-gradient(#3a0a3a, #1f051f); }

    .tsot-error-titlebar-label {
      font-weight: bold;
      font-size: 0.7rem;
      letter-spacing: 0.04em;
      text-transform: uppercase;
    }
    .tsot-error--info .tsot-error-titlebar-label { color: #aaf; }
    .tsot-error--warn .tsot-error-titlebar-label { color: #fc6; }
    .tsot-error--error .tsot-error-titlebar-label { color: #f88; }
    .tsot-error--panic .tsot-error-titlebar-label { color: #f8f; }

    /* Square close button pinned to the upper-right corner of the
       titlebar — classic-OS style, flush with the window frame. */
    .tsot-error-titlebar-close {
      position: absolute;
      top: 3px;
      right: 3px;
      width: 1.1rem;
      height: 1.1rem;
      padding: 0;
      line-height: 1;
      font-size: 0.85rem;
      font-family: inherit;
      color: #ddd;
      background: #4a1414;
      border: 1px solid #6a1c1c;
      border-radius: 2px;
      cursor: pointer;
      display: inline-flex;
      align-items: center;
      justify-content: center;
    }
    .tsot-error-titlebar-close:hover { background: #6a1c1c; color: #fff; }
    .tsot-error-titlebar-close:active { background: #2a0c0c; }

    .tsot-error-body {
      padding: 0.5rem 0.7rem;
      display: flex;
      flex-direction: column;
      gap: 0.35rem;
      /* Body shows its content fully. Scroll only kicks in for
         pathological cases (huge raw payload + huge trace) where
         the box itself would exceed the viewport. The previous
         `max-height: 50vh` cropped the why field at half the
         screen even when there was plenty of room — wrong default. */
      overflow-x: auto;
      overflow-y: auto;
      max-height: 80vh;
    }
    .tsot-error-field {
      display: flex;
      gap: 0.5rem;
      align-items: baseline;
    }
    .tsot-error-field--trace,
    .tsot-error-field--raw {
      align-items: flex-start;
      flex-direction: column;
      gap: 0.2rem;
    }
    .tsot-error-label {
      color: #888;
      font-weight: bold;
      min-width: 3.5rem;
      flex: 0 0 auto;
    }
    /* Value text wraps at WORD boundaries (no `word-break:break-word`,
       which forced one-char-per-line at the cursor-anchored width). */
    .tsot-error-value {
      color: #ddd;
      white-space: pre-wrap;
      overflow-wrap: break-word;
      flex: 1 1 auto;
      min-width: 0;
    }
    .tsot-error--info .tsot-error-title { color: #aaf; }
    .tsot-error--warn .tsot-error-title { color: #fc6; }
    .tsot-error--error .tsot-error-title { color: #f88; }
    .tsot-error--panic .tsot-error-title { color: #f8f; }

    .tsot-error-why { color: #ddd; }

    /* Build/commit watermark — tiny muted footer at the bottom
       edge so every error carries the build context that produced
       it. */
    .tsot-error-buildfooter {
      padding: 0.15rem 0.7rem 0.25rem;
      color: #555;
      font-size: 0.6rem;
      line-height: 1.2;
      border-top: 1px solid #2a0c0c;
      background: #1a0606;
      user-select: text;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }

    .tsot-error-trace {
      width: 100%;
      color: #aaa;
      font-size: 0.7rem;
      padding-left: 0.6rem;
      border-left: 1px solid #4a1414;
      margin-top: 0.1rem;
    }
    .tsot-error-trace-line {
      white-space: pre-wrap;
      overflow-wrap: break-word;
    }
    .tsot-error-raw {
      width: 100%;
      color: #aaa;
      background: #1a0606;
      padding: 0.4rem 0.5rem;
      margin: 0;
      border-radius: 2px;
      overflow-x: auto;
      font-size: 0.7rem;
      white-space: pre-wrap;
      overflow-wrap: break-word;
    }

    /* --- LOG-mirror line (historical / drawer) -------------------- */
    .tsot-error-log-line {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 0.7rem;
      padding: 0.15rem 0;
      color: #ddd;
    }
    .tsot-error-tag {
      display: inline-block;
      min-width: 3.5rem;
      font-weight: bold;
      text-align: center;
      padding: 0 0.3rem;
      border-radius: 2px;
      background: rgba(255, 255, 255, 0.05);
    }
    .tsot-error-tag.tsot-error--info { color: #88f; }
    .tsot-error-tag.tsot-error--warn { color: #fc6; }
    .tsot-error-tag.tsot-error--error { color: #f66; }
    .tsot-error-tag.tsot-error--panic { color: #f0f; }
    .tsot-error-log-surface { color: #888; }
    .tsot-error-log-title { color: #ddd; }
    .tsot-error-log-why { color: #aaa; }
    """
