-module(proctor_quarantine).
-moduledoc """
Decides which failed tests a quarantine list holds.

The list is `{quarantine, [Name]}` in the `proctor` entry of rebar.config.
A name is written as proctor prints a test: `Suite:Case`,
`Suite:Group/Inner:Case`, or for EUnit `Module:Test`. The name of a suite,
module or group stands for every test under it. A quarantined test still
runs; when it fails, it is named, and the run fails only for the other tests.
""".

-include("proctor_retry.hrl").

-export([entries/1, covered/3, held/3]).

-doc """
Reads the quarantine list of a `proctor` entry, or `error` when it is not a list of names.

```erlang
1> proctor_quarantine:entries(["shop_SUITE:pay", "cart_SUITE", "cart_SUITE"]).
{ok,["cart_SUITE","shop_SUITE:pay"]}
2> proctor_quarantine:entries([cart_SUITE]).
error
```
""".
-spec entries(term()) -> {ok, [string()]} | error.
entries(Entries) when is_list(Entries) ->
    case [Name || {ok, Name} <- [name(Entry) || Entry <- Entries]] of
        Names when length(Names) =:= length(Entries) -> {ok, lists:usort(Names)};
        _ -> error
    end;
entries(_Entries) ->
    error.

-doc """
Whether the list holds a test, given by its name. An EUnit test run under a
module of another name, such as `cart:cart_tests:total_test/0`, is also held
by the name without that module.

```erlang
1> proctor_quarantine:covered(ct, ["cart_SUITE"], "cart_SUITE:fast/totals:sum").
true
2> proctor_quarantine:covered(eunit, ["cart_tests:total_test"],
                              "cart:cart_tests:total_test/0").
true
```
""".
-spec covered(proctor_timings:kind(), [string()], string()) -> boolean().
covered(ct, Entries, Name) ->
    lists:any(fun(Entry) -> under(Entry, Name) end, Entries);
covered(eunit, Entries, Name) ->
    Plain = plain(Name),
    Names = [Plain | qualified(string:split(Plain, ":"))],
    lists:any(fun(Entry) -> lists:any(fun(Test) -> under(Entry, Test) end, Names) end, Entries).

-doc """
The failed tests, when the list holds each of them, or `none`.

```erlang
1> proctor_quarantine:held(ct, ["cart_SUITE"], ["cart_SUITE:sum"]).
{ok,["cart_SUITE:sum"]}
2> proctor_quarantine:held(ct, ["cart_SUITE"], ["cart_SUITE:sum", "shop_SUITE:pay"]).
none
```
""".
-spec held(proctor_timings:kind(), [string()], [string()]) -> {ok, [string()]} | none.
held(_Kind, _Entries, []) ->
    none;
held(_Kind, [], _Failed) ->
    none;
held(Kind, Entries, Failed) ->
    case lists:all(fun(Name) -> covered(Kind, Entries, Name) end, Failed) of
        true -> {ok, lists:usort(Failed)};
        false -> none
    end.

name([Char | _] = Entry) when is_integer(Char) ->
    case unicode:characters_to_list(Entry) of
        [_ | _] = Name when is_list(Name) ->
            case [Control || Control <- Name, Control < $\s orelse Control =:= 127] of
                [] -> {ok, Name};
                _ -> error
            end;
        _ ->
            error
    end;
name(_Entry) ->
    error.

plain(Name) ->
    case lists:suffix(?CANCELLED, Name) of
        true -> lists:sublist(Name, length(Name) - length(?CANCELLED));
        false -> Name
    end.

qualified([_Unit, Test]) ->
    case string:split(Test, ":") of
        [_Module, _Rest] -> [Test];
        _ -> []
    end;
qualified(_Parts) ->
    [].

under(Entry, Entry) -> true;
under(Entry, Name) -> lists:prefix(Entry ++ ":", Name) orelse lists:prefix(Entry ++ "/", Name).
