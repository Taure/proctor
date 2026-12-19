%% Waits in tests for a condition instead of sleeping a fixed time.
%%
%% -include_lib("proctor/include/wait.hrl").
%%
%% ?wait_until(Expr) and ?wait_until(Expr, Timeout) evaluate Expr until it is
%% true, and return ok. ?wait_match(Pattern, Expr) and
%% ?wait_match(Pattern, Expr, Timeout) evaluate Expr until its value matches
%% Pattern, which may have a guard, and return that value. Expr is evaluated
%% at once, then every ?PROCTOR_WAIT_INTERVAL milliseconds. After Timeout
%% milliseconds, 4000 when not given, the macro fails with
%% {wait_until_failed, Info} or {wait_match_failed, Info}, where Info names
%% the module, line, expression, timeout and the last value.
%%
%% The macros expand in the test module, so no fun is handed to another
%% module, and they can be nested. The expression and pattern in Info are
%% the source tokens joined by spaces, such as "{ ok , _ }". An exception
%% from Expr ends the wait. The default stays under the 5 s after which EUnit
%% cancels a test.

-ifndef(PROCTOR_WAIT_HRL).
-define(PROCTOR_WAIT_HRL, true).

-ifndef(PROCTOR_WAIT_INTERVAL).
-define(PROCTOR_WAIT_INTERVAL, 10).
-endif.

-ifndef(PROCTOR_WAIT_TIMEOUT).
-define(PROCTOR_WAIT_TIMEOUT, 4000).
-endif.

-define(wait_until(Expr), ?wait_until(Expr, ?PROCTOR_WAIT_TIMEOUT)).

-define(wait_until(Expr, Timeout),
    (fun() ->
        {__ProctorCheck, __ProctorLimit} = {fun() -> (Expr) end, fun() -> (Timeout) end},
        __ProctorTimeout =
            case __ProctorLimit() of
                __ProctorGiven when is_integer(__ProctorGiven), __ProctorGiven >= 0 ->
                    __ProctorGiven;
                __ProctorGiven ->
                    erlang:error({badarg, {timeout, __ProctorGiven}})
            end,
        __ProctorDeadline = erlang:monotonic_time(millisecond) + __ProctorTimeout,
        (fun __ProctorWait() ->
            case __ProctorCheck() of
                true ->
                    ok;
                __ProctorValue ->
                    case erlang:monotonic_time(millisecond) >= __ProctorDeadline of
                        true ->
                            erlang:error(
                                {wait_until_failed, [
                                    {module, ?MODULE},
                                    {line, ?LINE},
                                    {expression, (??Expr)},
                                    {timeout, __ProctorTimeout},
                                    {value, __ProctorValue}
                                ]}
                            );
                        false ->
                            receive
                            after ?PROCTOR_WAIT_INTERVAL -> __ProctorWait()
                            end
                    end
            end
        end)()
    end)()
).

-define(wait_match(Guard, Expr), ?wait_match(Guard, Expr, ?PROCTOR_WAIT_TIMEOUT)).

-define(wait_match(Guard, Expr, Timeout),
    (fun() ->
        {__ProctorCheck, __ProctorLimit} = {fun() -> (Expr) end, fun() -> (Timeout) end},
        __ProctorTimeout =
            case __ProctorLimit() of
                __ProctorGiven when is_integer(__ProctorGiven), __ProctorGiven >= 0 ->
                    __ProctorGiven;
                __ProctorGiven ->
                    erlang:error({badarg, {timeout, __ProctorGiven}})
            end,
        __ProctorDeadline = erlang:monotonic_time(millisecond) + __ProctorTimeout,
        (fun __ProctorWait() ->
            __ProctorValue = __ProctorCheck(),
            case __ProctorValue of
                Guard ->
                    __ProctorValue;
                _ ->
                    case erlang:monotonic_time(millisecond) >= __ProctorDeadline of
                        true ->
                            erlang:error(
                                {wait_match_failed, [
                                    {module, ?MODULE},
                                    {line, ?LINE},
                                    {expression, (??Expr)},
                                    {pattern, (??Guard)},
                                    {timeout, __ProctorTimeout},
                                    {value, __ProctorValue}
                                ]}
                            );
                        false ->
                            receive
                            after ?PROCTOR_WAIT_INTERVAL -> __ProctorWait()
                            end
                    end
            end
        end)()
    end)()
).

-endif.
