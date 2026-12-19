-module(proctor_wait_defaults_tests).

-include_lib("eunit/include/eunit.hrl").

-define(PROCTOR_WAIT_TIMEOUT, 100).
-define(PROCTOR_WAIT_INTERVAL, 1).
-include("wait.hrl").

timeout_test() ->
    {wait_until_failed, Info} = failure(fun() -> ?wait_until(false) end),
    ?assertEqual(100, proplists:get_value(timeout, Info)).

interval_test() ->
    Counter = counters:new(1, []),
    {wait_until_failed, _} = failure(fun() ->
        ?wait_until(
            begin
                counters:add(Counter, 1, 1),
                false
            end
        )
    end),
    ?assert(counters:get(Counter, 1) > 10).

failure(Run) ->
    try Run() of
        Value -> {returned, Value}
    catch
        error:Reason -> Reason
    end.
