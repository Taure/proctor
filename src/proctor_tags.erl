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
attribute is not an atom or a list of atoms, or stands between `-if`,
`-ifdef` or `-ifndef` and `-endif`, is `malformed`, and runs whatever the
tags asked for.
""".

-export([read/1, runs/3, joined/1]).

-export_type([tags/0]).

-doc "The tags of a module, or `malformed` when its `tags` attribute could not be read.".
-type tags() :: [string()] | malformed.

-doc "The tags in the `tags` attributes of a source file. A file that cannot be read has none.".
-spec read(file:filename_all()) -> tags().
read(File) ->
    case file:read_file(File) of
        {ok, Content} -> found(forms(text(Content) ++ "\n", 1, 0, []));
        {error, _} -> []
    end.

-doc """
The tags of modules that run as one: `malformed` when one of them is.

```erlang
1> proctor_tags:joined([["db"], ["slow", "db"]]).
["db","slow"]
2> proctor_tags:joined([["db"], malformed]).
malformed
```
""".
-spec joined([tags()]) -> tags().
joined([]) ->
    [];
joined([malformed | _]) ->
    malformed;
joined([Tags | Rest]) ->
    case joined(Rest) of
        malformed -> malformed;
        Others -> lists:usort(Tags ++ Others)
    end.

-doc """
Whether a module with these tags runs: it has one of the tags in `Only`, or
`Only` is empty, and none of those in `Exclude`.

```erlang
1> proctor_tags:runs(["db", "slow"], ["db"], ["slow"]).
false
2> proctor_tags:runs(["db"], [], ["slow"]).
true
```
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

%% Depth counts the conditional blocks around a form: the preprocessor may
%% drop a tags attribute inside one, so it counts as malformed.
forms(Text, Location, Depth, Found) ->
    case erl_scan:tokens([], Text, Location) of
        {done, {ok, Tokens, End}, Rest} ->
            {Next, Tags} = attribute(Tokens, Depth),
            forms(Rest, End, Next, Tags ++ Found);
        {done, {error, _, End}, Rest} ->
            forms(Rest, End, Depth, Found);
        {done, {eof, _}, _} ->
            Found;
        {more, _} ->
            Found
    end.

attribute([{'-', _}, {'if', _} | _], Depth) ->
    {Depth + 1, []};
attribute([{'-', _}, {atom, _, Open} | _], Depth) when Open =:= ifdef; Open =:= ifndef ->
    {Depth + 1, []};
attribute([{'-', _}, {atom, _, endif} | _], Depth) ->
    {max(Depth - 1, 0), []};
attribute([{'-', _}, {atom, _, tags} | _], Depth) when Depth > 0 ->
    {Depth, [error]};
attribute([{'-', _}, {atom, _, tags} | Rest], Depth) ->
    {Depth, [erl_parse:parse_term(Rest)]};
attribute(_Tokens, Depth) ->
    {Depth, []}.

found([]) ->
    [];
found([Attribute | Attributes]) ->
    joined(Attribute, found(Attributes)).

joined(_Attribute, malformed) ->
    malformed;
joined({ok, Tag}, Tags) when is_atom(Tag) -> lists:usort([atom_to_list(Tag) | Tags]);
joined({ok, List}, Tags) when is_list(List) ->
    case atoms(List) of
        true -> lists:usort([atom_to_list(Tag) || Tag <- List] ++ Tags);
        false -> malformed
    end;
joined(_Attribute, _Tags) ->
    malformed.

atoms([]) -> true;
atoms([Tag | Rest]) when is_atom(Tag) -> atoms(Rest);
atoms(_List) -> false.
