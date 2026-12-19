-module(proctor_tags).
-moduledoc """
Tags of EUnit modules.

A module is tagged with an attribute, with atoms:

```erlang
-module(price_bench_tests).
-tags([bench]).
```

`read/1` finds the attribute in a source file without compiling it, as the
modules to run are chosen before rebar3 compiles them. A module whose `tags`
attribute is not an atom or a list of atoms is `malformed`, and runs whatever
the tags asked for.
""".

-export([read/1, runs/3]).

-export_type([tags/0]).

-type tags() :: [string()] | malformed.

-doc "The tags in the `tags` attributes of a source file. A file that cannot be read has none.".
-spec read(file:filename_all()) -> tags().
read(File) ->
    case file:read_file(File) of
        {ok, Content} -> found(forms(text(Content), 1, []));
        {error, _} -> []
    end.

-doc """
Whether a module with these tags runs: it has one of the tags in `Only`, or
`Only` is empty, and none of those in `Exclude`.
""".
-spec runs(tags(), [string()], [string()]) -> boolean().
runs(malformed, _Only, _Exclude) ->
    true;
runs(Tags, Only, Exclude) ->
    (Only =:= [] orelse [] =/= [Tag || Tag <- Tags, lists:member(Tag, Only)]) andalso
        [] =:= [Tag || Tag <- Tags, lists:member(Tag, Exclude)].

text(Content) ->
    case unicode:characters_to_list(Content) of
        Text when is_list(Text) -> Text;
        _ -> binary_to_list(Content)
    end.

forms(Text, Location, Found) ->
    case erl_scan:tokens([], Text, Location) of
        {done, {ok, Tokens, End}, Rest} -> forms(Rest, End, attribute(Tokens) ++ Found);
        {done, {error, _, End}, Rest} -> forms(Rest, End, Found);
        {done, {eof, _}, _} -> Found;
        {more, _} -> Found
    end.

attribute([{'-', _}, {atom, _, tags}, {'(', _} | Rest]) ->
    case lists:reverse(Rest) of
        [{dot, Dot}, {')', _} | Inner] ->
            [erl_parse:parse_term(lists:reverse(Inner, [{dot, Dot}]))];
        _ ->
            [error]
    end;
attribute(_Tokens) ->
    [].

found([]) ->
    [];
found([Attribute | Attributes]) ->
    joined(Attribute, found(Attributes)).

joined(_Attribute, malformed) -> malformed;
joined({ok, Tag}, Tags) when is_atom(Tag) -> lists:usort([atom_to_list(Tag) | Tags]);
joined({ok, [_ | _] = List}, Tags) -> listed([Tag || Tag <- List, is_atom(Tag)], List, Tags);
joined(_Attribute, _Tags) -> malformed.

listed(Atoms, List, Tags) when length(Atoms) =:= length(List) ->
    lists:usort([atom_to_list(Tag) || Tag <- Atoms] ++ Tags);
listed(_Atoms, _List, _Tags) ->
    malformed.
