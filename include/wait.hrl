%% Waits in tests for a condition instead of sleeping a fixed time.
%%
%% -include_lib("proctor/include/wait.hrl").
%%
%% ?wait_until(Expr) and ?wait_until(Expr, Timeout) evaluate Expr until it is
%% true, and return ok. ?wait_match(Pattern, Expr) and
%% ?wait_match(Pattern, Expr, Timeout) evaluate Expr until its value matches
%% Pattern, which may have a guard, and return that value. Expr is evaluated
%% at once, then every ?WAIT_INTERVAL milliseconds. After Timeout
%% milliseconds, 5000 when not given, the macro fails with
%% {wait_until_failed, Info} or {wait_match_failed, Info}, where Info names
%% the module, line, expression, timeout and the last value.
%%
%% The macros expand in the test module, so no fun is handed to another
%% module, and they can be nested. The expression and pattern in Info are
%% the source tokens joined by spaces, such as "{ ok , _ }".

-ifndef(PROCTOR_WAIT_HRL).
-define(PROCTOR_WAIT_HRL, true).

-ifndef(WAIT_INTERVAL).
-define(WAIT_INTERVAL, 10).
-endif.

-ifndef(WAIT_TIMEOUT).
-define(WAIT_TIMEOUT, 5000).
-endif.

-define(wait_until(Expr), ?wait_until(Expr, ?WAIT_TIMEOUT)).

-define(wait_until(Expr, Timeout),
    (fun() ->
        __ProctorCheck = fun() -> (Expr) end,
        __ProctorDeadline = erlang:monotonic_time(millisecond) + (Timeout),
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
                                    {timeout, (Timeout)},
                                    {value, __ProctorValue}
                                ]}
                            );
                        false ->
                            receive
                            after ?WAIT_INTERVAL -> __ProctorWait()
                            end
                    end
            end
        end)()
    end)()
).

-define(wait_match(Guard, Expr), ?wait_match(Guard, Expr, ?WAIT_TIMEOUT)).

-define(wait_match(Guard, Expr, Timeout),
    (fun() ->
        __ProctorCheck = fun() -> (Expr) end,
        __ProctorDeadline = erlang:monotonic_time(millisecond) + (Timeout),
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
                                    {timeout, (Timeout)},
                                    {value, __ProctorValue}
                                ]}
                            );
                        false ->
                            receive
                            after ?WAIT_INTERVAL -> __ProctorWait()
                            end
                    end
            end
        end)()
    end)()
).

-endif.
