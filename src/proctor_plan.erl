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

-type unit() :: string().
-type weights() :: #{unit() => pos_integer()}.
-type plan() :: [[unit()]].

-doc """
Gives every unit a weight in milliseconds.

A unit without a timing gets the median of the timings that are known, so a
new suite is assumed to be an ordinary one.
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
""".
-spec split(weights(), pos_integer()) -> plan().
split(Weights, Count) when is_integer(Count), Count > 0 ->
    Heaviest = lists:sort([{-Weight, Unit} || Unit := Weight <- Weights]),
    Shards = place(Heaviest, [{0, Index, []} || Index <- lists:seq(1, Count)]),
    [lists:sort(Units) || {_, _, Units} <- lists:keysort(2, Shards)].

-doc "Parses a shard given as `Index/Count`, such as `2/4`.".
-spec shard(string()) -> {ok, {pos_integer(), pos_integer()}} | error.
shard(Text) ->
    case [string:to_integer(Part) || Part <- string:split(Text, "/", all)] of
        [{Index, []}, {Count, []}] when
            is_integer(Index), is_integer(Count), Index >= 1, Index =< Count
        ->
            {ok, {Index, Count}};
        _ ->
            error
    end.

-doc """
A short fingerprint of a plan.

Jobs that print the same digest ran shards of the same plan.
""".
-spec digest(plan()) -> string().
digest(Plan) ->
    Lines = [[lists:join(",", Units), "\n"] || Units <- Plan],
    Hash = crypto:hash(sha256, encoded(unicode:characters_to_binary(Lines))),
    binary_to_list(binary:encode_hex(binary:part(Hash, 0, 4), lowercase)).

-spec encoded(binary() | tuple()) -> binary().
encoded(Text) when is_binary(Text) -> Text.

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
