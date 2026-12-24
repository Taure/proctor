-module(proctor_order).
-moduledoc """
A random order that a seed brings back.

`shuffle/3` puts a list in an order that depends on the seed, on the scope
and on each item, and on nothing else: not on the machine, the release of
Erlang/OTP or the time. Two items keep their order towards each other when
others are left out, so a failure found in a full run with a seed is still
there when fewer suites or test cases run with that seed.

The scope keeps apart lists that share items, such as the test cases of two
suites.
""".

-export([seed/1, pick/0, shuffle/3, keyed/3]).

-export_type([seed/0]).

-define(LIMIT, 4294967295).
-define(RANGE, 4294967296).
-define(PICKED, 999999).

-doc "A seed: a whole number.".
-type seed() :: non_neg_integer().

-doc """
Reads a seed as given on a command line: a whole number, or `random`.

```erlang
1> proctor_order:seed("42").
{ok,42}
2> proctor_order:seed("random").
{ok,random}
3> proctor_order:seed("-1").
error
```
""".
-spec seed(string()) -> {ok, seed() | random} | error.
seed("random") ->
    {ok, random};
seed(Value) ->
    case string:to_integer(Value) of
        {Seed, []} when Seed >= 0, Seed =< ?LIMIT -> {ok, Seed};
        _ -> error
    end.

-doc "A seed nobody chose, short enough to type again.".
-spec pick() -> seed().
pick() ->
    rand:uniform(?PICKED).

-doc """
The items in the order that the seed gives them within the scope.

```erlang
1> proctor_order:shuffle([a, b, c, d], 42, suite).
[a,c,d,b]
2> proctor_order:shuffle([a, c, d], 42, suite).
[a,c,d]
```
""".
-spec shuffle([Item], seed(), term()) -> [Item].
shuffle(Items, Seed, Scope) ->
    keyed([{Item, Item} || Item <- Items], Seed, Scope).

-doc """
The items of `{Key, Item}` pairs in the order that the seed gives their keys
within the scope. An item that changes keeps its place as long as its key
stays, such as a group under its name.
""".
-spec keyed([{term(), Item}], seed(), term()) -> [Item].
keyed(Pairs, Seed, Scope) ->
    Placed = [{erlang:phash2({Seed, Scope, Key}, ?RANGE), Item} || {Key, Item} <- Pairs],
    [Item || {_, Item} <- lists:keysort(1, Placed)].
