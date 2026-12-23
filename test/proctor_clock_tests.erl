-module(proctor_clock_tests).

-include_lib("eunit/include/eunit.hrl").

clock_test_() ->
    {foreach, fun() -> ok end, fun(_) -> proctor_clock:stop() end, [
        {"without a clock the time is real", fun real/0},
        {"time stands still until advance", fun still/0},
        {"advance moves every unit of time", fun units/0},
        {"a timer fires when it falls due", fun fires/0},
        {"timers fire in order, each at its own time", fun order/0},
        {"a timer set while handling one fires in the same advance", fun cascade/0},
        {"start_timer sends a timeout tuple", fun start_timer/0},
        {"an absolute timer fires at its time", fun absolute/0},
        {"cancel and read a timer", fun cancel/0},
        {"a real timer passes through cancel and read", fun real_timer/0},
        {"timers lists what is pending", fun timers/0},
        {"a spawned process sees the clock", fun child/0},
        {"a gen_server started by the test sees the clock", fun server/0},
        {"a process outside the tree sees real time until joined", fun join/0},
        {"two clocks at once stay apart", fun apart/0},
        {"the clock goes with its owner", fun owner_exits/0},
        {"advance without a clock raises", fun no_clock/0},
        {"a busy process fails the advance", fun busy/0},
        {"bad timer arguments raise badarg", fun badarg/0}
    ]}.

real() ->
    Before = erlang:monotonic_time(),
    Now = proctor_clock:monotonic_time(),
    ?assert(Now >= Before),
    ?assert(proctor_clock:system_time(second) >= erlang:system_time(second) - 1),
    Ref = proctor_clock:send_after(0, self(), real),
    ?assert(is_reference(Ref)),
    ?assertEqual(
        real,
        receive
            real -> real
        end
    ).

still() ->
    ok = proctor_clock:start(),
    Mono = proctor_clock:monotonic_time(),
    System = proctor_clock:system_time(),
    timer:sleep(5),
    ?assertEqual(Mono, proctor_clock:monotonic_time()),
    ?assertEqual(System, proctor_clock:system_time()).

units() ->
    ok = proctor_clock:start(),
    Mono = proctor_clock:monotonic_time(millisecond),
    System = proctor_clock:system_time(millisecond),
    Native = proctor_clock:monotonic_time(),
    ok = proctor_clock:advance(1500),
    ?assertEqual(Mono + 1500, proctor_clock:monotonic_time(millisecond)),
    ?assertEqual(System + 1500, proctor_clock:system_time(millisecond)),
    ?assertEqual(
        Native + erlang:convert_time_unit(1500, millisecond, native),
        proctor_clock:monotonic_time()
    ),
    ?assertEqual(
        erlang:convert_time_unit(proctor_clock:system_time(), native, second),
        proctor_clock:system_time(second)
    ).

fires() ->
    ok = proctor_clock:start(),
    _ = proctor_clock:send_after(100, self(), tick),
    ok = proctor_clock:advance(99),
    ?assertEqual([], flush()),
    ok = proctor_clock:advance(1),
    ?assertEqual([tick], flush()).

order() ->
    ok = proctor_clock:start(),
    Start = proctor_clock:monotonic_time(millisecond),
    Self = self(),
    Recorder = spawn_link(fun() -> record(Self, []) end),
    _ = [proctor_clock:send_after(Ms, Recorder, Ms) || Ms <- [30, 10, 20, 10]],
    ok = proctor_clock:advance(25),
    Recorder ! {done, self()},
    Seen =
        receive
            {seen, S} -> S
        end,
    ?assertEqual([{10, 10}, {10, 10}, {20, 20}], [{Ms, At - Start} || {Ms, At} <- Seen]),
    ?assertEqual(Start + 25, proctor_clock:monotonic_time(millisecond)).

record(Test, Seen) ->
    receive
        {done, Test} ->
            Test ! {seen, lists:reverse(Seen)};
        Ms ->
            record(Test, [{Ms, proctor_clock:monotonic_time(millisecond)} | Seen])
    end.

cascade() ->
    ok = proctor_clock:start(),
    Self = self(),
    Ticker = spawn_link(fun() -> tick(Self, 3) end),
    _ = proctor_clock:send_after(10, Ticker, tick),
    ok = proctor_clock:advance(35),
    ?assertEqual([{tick, 1}, {tick, 2}, {tick, 3}], flush()),
    ?assertEqual([{5, Ticker, tick}], proctor_clock:timers()).

tick(Test, Max) ->
    receive
        tick -> tick(Test, Max, 1)
    end.

tick(Test, Max, N) ->
    Test ! {tick, N},
    _ = proctor_clock:send_after(10, self(), tick),
    receive
        tick when N < Max -> tick(Test, Max, N + 1);
        tick -> ok
    end.

start_timer() ->
    ok = proctor_clock:start(),
    Ref = proctor_clock:start_timer(5, self(), hello),
    ok = proctor_clock:advance(5),
    ?assertEqual([{timeout, Ref, hello}], flush()).

absolute() ->
    ok = proctor_clock:start(),
    At = proctor_clock:monotonic_time(millisecond) + 50,
    _ = proctor_clock:send_after(At, self(), abs, [{abs, true}]),
    _ = proctor_clock:start_timer(At + 1, self(), abs, [{abs, true}]),
    ok = proctor_clock:advance(50),
    ?assertEqual([abs], flush()),
    ok = proctor_clock:advance(1),
    ?assertMatch([{timeout, _, abs}], flush()).

cancel() ->
    ok = proctor_clock:start(),
    Ref = proctor_clock:send_after(100, self(), never),
    ok = proctor_clock:advance(40),
    ?assertEqual(60, proctor_clock:read_timer(Ref)),
    ?assertEqual(60, proctor_clock:cancel_timer(Ref)),
    ?assertEqual(false, proctor_clock:cancel_timer(Ref)),
    ?assertEqual(false, proctor_clock:read_timer(Ref)),
    ok = proctor_clock:advance(100),
    ?assertEqual([], flush()).

real_timer() ->
    ok = proctor_clock:start(),
    Ref = erlang:send_after(60000, self(), never),
    ?assert(is_integer(proctor_clock:read_timer(Ref))),
    ?assert(is_integer(proctor_clock:cancel_timer(Ref))),
    ?assertEqual(false, proctor_clock:read_timer(Ref)).

timers() ->
    ok = proctor_clock:start(),
    _ = proctor_clock:send_after(20, self(), b),
    _ = proctor_clock:send_after(10, self(), a),
    ?assertEqual([{10, self(), a}, {20, self(), b}], proctor_clock:timers()).

child() ->
    ok = proctor_clock:start(),
    Mono = proctor_clock:monotonic_time(),
    Self = self(),
    _ = spawn_link(fun() ->
        _ = spawn_link(fun() -> Self ! {child, proctor_clock:monotonic_time()} end),
        receive
            stop -> ok
        end
    end),
    ?assertEqual(
        Mono,
        receive
            {child, M} -> M
        end
    ).

server() ->
    ok = proctor_clock:start(),
    {ok, Pid} = proctor_clock_server:start_link(self()),
    ok = proctor_clock:advance(999),
    ?assertEqual([], flush()),
    ok = proctor_clock:advance(1),
    ?assertEqual([{beat, 1}], flush()),
    ok = proctor_clock:advance(3000),
    ?assertEqual([{beat, 2}, {beat, 3}, {beat, 4}], flush()),
    ok = gen_server:stop(Pid).

join() ->
    Self = self(),
    Owner = spawn_link(fun() ->
        ok = proctor_clock:start(),
        Self ! {mono, proctor_clock:monotonic_time()},
        receive
            {join, Who} -> ok = proctor_clock:join(Who)
        end,
        Self ! joined,
        receive
            stop -> ok
        end
    end),
    Mono =
        receive
            {mono, M} -> M
        end,
    ?assertNotEqual(Mono, proctor_clock:monotonic_time()),
    Owner ! {join, self()},
    receive
        joined -> ok
    end,
    ?assertEqual(Mono, proctor_clock:monotonic_time()),
    Owner ! stop.

apart() ->
    Self = self(),
    Pids = [
        spawn_link(fun() ->
            ok = proctor_clock:start(),
            _ = proctor_clock:send_after(N * 10, self(), N),
            ok = proctor_clock:advance(N * 10),
            Self ! {N, flush(), proctor_clock:timers()}
        end)
     || N <- [1, 2, 3]
    ],
    ?assertEqual(3, length(Pids)),
    ?assertEqual(
        [{1, [1], []}, {2, [2], []}, {3, [3], []}],
        lists:sort([
            receive
                {N, F, T} -> {N, F, T}
            end
         || N <- [1, 2, 3]
        ])
    ).

owner_exits() ->
    Self = self(),
    {Owner, Ref} = spawn_monitor(fun() ->
        ok = proctor_clock:start(),
        _ = proctor_clock:send_after(10, self(), x),
        Self ! started
    end),
    receive
        started -> ok
    end,
    receive
        {'DOWN', Ref, process, Owner, _} -> ok
    end,
    _ = sys:get_state(proctor_clock_keeper),
    ?assertEqual([], ets:match_object(proctor_clock, {{timer, Owner, '_', '_'}, '_'})),
    ?assertEqual([], ets:lookup(proctor_clock, {now, Owner})).

no_clock() ->
    ?assertError(no_clock, proctor_clock:advance(1)),
    ?assertError(no_clock, proctor_clock:join(self())),
    ?assertError(no_clock, proctor_clock:timers()).

busy() ->
    ok = application:set_env(proctor, clock_settle_limit, 50),
    ok = proctor_clock:start(),
    Spinner = spawn_link(fun() -> spin(proctor_clock:monotonic_time()) end),
    _ = proctor_clock:send_after(1, Spinner, go),
    ?assertMatch({busy, [Spinner]}, catch_error(fun() -> proctor_clock:advance(1) end)),
    ok = application:unset_env(proctor, clock_settle_limit),
    unlink(Spinner),
    exit(Spinner, kill).

spin(_) ->
    receive
        go -> spin()
    end.

spin() ->
    spin().

badarg() ->
    ok = proctor_clock:start(),
    ?assertError(badarg, proctor_clock:send_after(-1, self(), x)),
    ?assertError(badarg, apply(proctor_clock, send_after, [1, self(), x, [{other, 1}]])),
    ?assertError(badarg, apply(proctor_clock, start_timer, [a, self(), x])),
    ?assertError(badarg, apply(proctor_clock, send_after, [1, "dest", x])).

catch_error(Fun) ->
    try Fun() of
        Result -> {returned, Result}
    catch
        error:Reason -> Reason
    end.

flush() ->
    receive
        Msg -> [Msg | flush()]
    after 0 -> []
    end.
