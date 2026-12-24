-module(proctor_plan).
-moduledoc """
Splits test units into shards of roughly equal run time.

A unit is whatever the test runner is asked to run: a Common Test suite path
or an EUnit module name. The plan depends only on the unit names and their
weights, so every job that sees the same names and the same timings file
computes the same plan.
""".

-export([weights/2, split/2, shard/1, digest/1]).

-export_type([unit/0, weights/0, plan/0]).

-doc "A unit: a Common Test suite path or an EUnit module name.".
-type unit() :: string().
-doc "The weight of each unit in milliseconds.".
-type weights() :: #{unit() => pos_integer()}.
-doc "The units of each shard, shard 1 first.".
-type plan() :: [[unit()]].

-doc """
Gives every unit a weight in milliseconds.

A unit without a timing gets the median of the timings that are known, so a
new suite is assumed to be an ordinary one.

```erlang
1> proctor_plan:weights(["a_SUITE", "b_SUITE", "c_SUITE"],
                        #{"a_SUITE" => 900, "b_SUITE" => 100}).
#{"a_SUITE" => 900,"b_SUITE" => 100,"c_SUITE" => 100}
```
""".
-spec weights([unit()], #{unit() => non_neg_integer()}) -> weights().
weights(Units, Timings) ->
    Known = [maps:get(Unit, Timings) || Unit <- Units, is_map_key(Unit, Timings)],
    Fallback = median(Known),
    #{Unit => max(1, maps:get(Unit, Timings, Fallback)) || Unit <- Units}.

-doc """
Splits the units into `Count` shards.

The heaviest unit is placed first, each one on the shard that is lightest so
far. Ties are broken by unit name and shard number.

```erlang
1> Weights = #{"a_SUITE" => 900, "b_SUITE" => 100,
               "c_SUITE" => 500, "d_SUITE" => 400}.
2> proctor_plan:split(Weights, 2).
[["a_SUITE","b_SUITE"],["c_SUITE","d_SUITE"]]
```
""".
-spec split(weights(), pos_integer()) -> plan().
split(Weights, Count) when is_integer(Count), Count > 0 ->
    Heaviest = lists:sort([{-Weight, Unit} || Unit := Weight <- Weights]),
    Shards = place(Heaviest, [{0, Index, []} || Index <- lists:seq(1, Count)]),
    [lists:sort(Units) || {_, _, Units} <- lists:keysort(2, Shards)].

-doc """
Parses a shard given as `Index/Count`, such as `2/4`. The count is at most 1024.

```erlang
1> proctor_plan:shard("2/4").
{ok,{2,4}}
2> proctor_plan:shard("5/4").
error
```
""".
-spec shard(string()) -> {ok, {pos_integer(), pos_integer()}} | error.
shard(Text) ->
    case [string:to_integer(Part) || Part <- string:split(Text, "/", all)] of
        [{Index, []}, {Count, []}] when
            is_integer(Index), is_integer(Count), Index >= 1, Index =< Count, Count =< 1024
        ->
            {ok, {Index, Count}};
        _ ->
            error
    end.

-doc """
A short fingerprint of a plan.

Jobs that print the same digest ran shards of the same plan.

```erlang
1> proctor_plan:digest([["a_SUITE"], ["b_SUITE", "c_SUITE"]]).
"9f7cce8e"
```
""".
-spec digest(plan()) -> string().
digest(Plan) ->
    Lines = [[lists:join(",", Units), "\n"] || Units <- Plan],
    <<Text/binary>> = unicode:characters_to_binary(Lines),
    Hash = crypto:hash(sha256, Text),
    binary_to_list(binary:encode_hex(binary:part(Hash, 0, 4), lowercase)).

-type shard() :: {non_neg_integer(), pos_integer(), [unit()]}.
-spec place([{neg_integer(), unit()}], [shard()]) -> [shard()].

place([], Shards) ->
    Shards;
place([{Negated, Unit} | Rest], Shards) ->
    {Load, Index, Units} = Lightest = lists:min(Shards),
    place(Rest, [{Load - Negated, Index, [Unit | Units]} | lists:delete(Lightest, Shards)]).

-spec median([non_neg_integer()]) -> non_neg_integer().
median([]) ->
    1;
median(Values) ->
    lists:nth((length(Values) + 1) div 2, lists:sort(Values)).
