-module(proctor_wait_tests).

-include_lib("eunit/include/eunit.hrl").
-include("wait.hrl").

until_test() ->
    Counter = counters:new(1, []),
    Ticker = spawn_link(fun() -> tick(Counter) end),
    ?assertEqual(ok, ?wait_until(counters:get(Counter, 1) >= 3)),
    ?assert(counters:get(Counter, 1) >= 3),
    unlink(Ticker),
    exit(Ticker, kill).

until_at_once_test() ->
    Begun = erlang:monotonic_time(millisecond),
    ok = ?wait_until(true, 0),
    ?assert(erlang:monotonic_time(millisecond) - Begun < 50).

until_failed_test() ->
    Begun = erlang:monotonic_time(millisecond),
    {wait_until_failed, Info} = failure(fun() -> ?wait_until(1 + 1 =:= 3, 50) end),
    Waited = erlang:monotonic_time(millisecond) - Begun,
    ?assert(Waited >= 50),
    ?assert(Waited < 1000),
    ?assertEqual(?MODULE, proplists:get_value(module, Info)),
    ?assertEqual("1 + 1 =:= 3", proplists:get_value(expression, Info)),
    ?assertEqual(50, proplists:get_value(timeout, Info)),
    ?assertEqual(false, proplists:get_value(value, Info)),
    ?assert(is_integer(proplists:get_value(line, Info))).

until_value_test() ->
    {wait_until_failed, Info} = failure(fun() -> ?wait_until(lists:max([1, 2]), 0) end),
    ?assertEqual(2, proplists:get_value(value, Info)).

match_test() ->
    Counter = counters:new(1, []),
    Ticker = spawn_link(fun() -> tick(Counter) end),
    Value = ?wait_match(Count when Count >= 2, counters:get(Counter, 1)),
    ?assert(Value >= 2),
    unlink(Ticker),
    exit(Ticker, kill).

match_bound_test() ->
    Wanted = ready,
    ?assertEqual({state, ready}, ?wait_match({state, Wanted}, {state, ready}, 0)),
    {wait_match_failed, _} = failure(fun() -> ?wait_match({state, Wanted}, {state, busy}, 0) end).

interval_test() ->
    Counter = counters:new(1, []),
    {wait_until_failed, _} = failure(fun() ->
        ?wait_until(
            begin
                counters:add(Counter, 1, 1),
                false
            end,
            50
        )
    end),
    ?assert(counters:get(Counter, 1) =< 7).

line_test() ->
    {wait_until_failed, Info} = failure(fun() -> ?wait_until(false, 0) end),
    ?assertEqual(?LINE - 1, proplists:get_value(line, Info)).

exception_test() ->
    Begun = erlang:monotonic_time(millisecond),
    ?assertError(badarg, ?wait_until(list_to_existing_atom("proctor no such atom") =:= x, 1000)),
    ?assert(erlang:monotonic_time(millisecond) - Begun < 500).

match_failed_test() ->
    {wait_match_failed, Info} = failure(fun() -> ?wait_match({ok, _}, {error, busy}, 30) end),
    ?assertEqual("{ ok , _ }", proplists:get_value(pattern, Info)),
    ?assertEqual("{ error , busy }", proplists:get_value(expression, Info)),
    ?assertEqual({error, busy}, proplists:get_value(value, Info)).

default_test() ->
    ?assert(?PROCTOR_WAIT_TIMEOUT < 5000).

timeout_once_test() ->
    Counter = counters:new(1, []),
    {wait_until_failed, Info} = failure(fun() ->
        ?wait_until(false, begin
            counters:add(Counter, 1, 1),
            0
        end)
    end),
    ?assertEqual(1, counters:get(Counter, 1)),
    ?assertEqual(0, proplists:get_value(timeout, Info)).

bad_timeout_test() ->
    [
        ?assertEqual({badarg, {timeout, Bad}}, failure(fun() -> ?wait_until(true, Bad) end))
     || Bad <- [infinity, -1, 1.5]
    ],
    [
        ?assertEqual({badarg, {timeout, Bad}}, failure(fun() -> ?wait_match(ok, ok, Bad) end))
     || Bad <- [infinity, -1, 1.5]
    ].

mailbox_test() ->
    self() ! kept,
    {wait_until_failed, _} = failure(fun() -> ?wait_until(false, 20) end),
    ?assertEqual(
        kept,
        receive
            Message -> Message
        after 0 -> none
        end
    ).

nested_test() ->
    ok = ?wait_until(ok =:= ?wait_until(true, 0), 0),
    ?assertEqual(1, ?wait_match(1, ?wait_match(1, 1, 0), 0)),
    ok = ?wait_until(true, ?wait_match(10, 10, 0)).

tick(Counter) ->
    receive
    after 5 ->
        counters:add(Counter, 1, 1),
        tick(Counter)
    end.

failure(Run) ->
    try Run() of
        Value -> {returned, Value}
    catch
        error:Reason -> Reason
    end.
