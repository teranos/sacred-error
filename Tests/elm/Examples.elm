port module Examples exposing (main)

{-| Reads each example and says how it reads, for examples.mjs to hold to its .reads.json.
-}

import Error exposing (Error, Link, Severity(..))
import Json.Decode as D
import Json.Encode as E
import Platform


port said : E.Value -> Cmd msg


main : Program (List ( String, String )) () ()
main =
    Platform.worker
        { init = \given -> ( (), said (E.object (List.map (Tuple.mapSecond read) given)) )
        , update = \_ m -> ( m, Cmd.none )
        , subscriptions = \_ -> Sub.none
        }


read : String -> E.Value
read text =
    case D.decodeString Error.decode text of
        Ok e ->
            view e

        Err _ ->
            E.null


view : Error -> E.Value
view e =
    let
        maybe name =
            Maybe.map (\s -> [ ( name, E.string s ) ]) >> Maybe.withDefault []

        list name links =
            if List.isEmpty links then
                []

            else
                [ ( name, E.list link links ) ]

        axis name n =
            if n == 0 then
                []

            else
                [ ( name, E.float n ) ]
    in
    E.object
        ([ ( "id", E.string e.id )
         , ( "severity", E.string (severity e.severity) )
         , ( "title", E.string e.title )
         , ( "surface", E.string e.context.surface )
         ]
            ++ (if String.length e.at > 1 then
                    [ ( "at", E.string e.at ) ]

                else
                    []
               )
            ++ (e.code |> Maybe.map (\c -> [ ( "code", E.object [ ( "domain", E.string c.domain ), ( "reason", E.string c.reason ) ] ) ]) |> Maybe.withDefault [])
            ++ list "chain" e.chain
            ++ list "before" e.before
            ++ list "passed" e.passed
            ++ maybe "region" e.context.region
            ++ (e.context.anchor |> Maybe.map (\a -> [ ( "anchor", E.object (axis "x" a.x ++ axis "y" a.y) ) ]) |> Maybe.withDefault [])
            ++ maybe "path" e.path
            ++ maybe "raw" e.raw
            ++ maybe "call" e.call
        )


link : Link -> E.Value
link l =
    [ ( "source", l.source ), ( "location", l.location ), ( "message", l.message ) ]
        |> List.filter (\( _, s ) -> s /= "")
        |> List.map (Tuple.mapSecond E.string)
        |> E.object


severity : Severity -> String
severity s =
    case s of
        Info ->
            "SEVERITY_INFO"

        Warn ->
            "SEVERITY_WARN"

        LevelError ->
            "SEVERITY_ERROR"

        Panic ->
            "SEVERITY_PANIC"
