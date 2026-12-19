-module(proctor_listener_tests).

-include_lib("eunit/include/eunit.hrl").

group_test() ->
    File = file("listener_group"),
    Started = proctor_listener:handle_begin(group, module([1], "cart"), state(File)),
    Inner = proctor_listener:handle_begin(group, module([1, 1], "cart_tests"), Started),
    ok = timer:sleep(20),
    First = proctor_listener:handle_end(test, [{id, [1, 1, 1]}, {time, 7}], Inner),
    Second = proctor_listener:handle_end(test, [{id, [1, 1, 2]}, {time, 5}], First),
    Untimed = proctor_listener:handle_end(test, [{id, [1, 1, 3]}], Second),
    Unfinished = proctor_listener:handle_end(group, module([1, 1], "cart_tests"), Untimed),
    ?assertEqual({ok, #{}}, proctor_timings:load(File)),
    Ended = proctor_listener:handle_end(group, module([1], "cart"), Unfinished),
    {ok, #{{eunit, "cart"} := Millis} = Timings} = proctor_timings:load(File),
    ?assertEqual(1, map_size(Timings)),
    ?assert(Millis >= 20),
    ?assertEqual({ok, #{{eunit, "cart"} => {Millis, 12, 3}}}, proctor_timings:detail(File)),
    ?assertEqual(state(File), Ended).

single_test() ->
    File = file("listener_single"),
    Started = proctor_listener:handle_begin(test, module([2], "price_tests"), state(File)),
    _ = proctor_listener:handle_end(test, [{time, 4} | module([2], "price_tests")], Started),
    ?assertMatch({ok, #{{eunit, "price_tests"} := {_, 4, 1}}}, proctor_timings:detail(File)).

other_test() ->
    File = file("listener_other"),
    Data = [{id, [1]}, {desc, ~"file \"shop.app\""}],
    Started = proctor_listener:handle_begin(group, Data, state(File)),
    Unnamed = proctor_listener:handle_begin(test, [{id, [1, 1]}, {desc, undefined}], Started),
    _ = proctor_listener:handle_end(group, Data, Unnamed),
    ?assertEqual(state(File), Unnamed),
    ?assertEqual({ok, #{}}, proctor_timings:load(File)).

cancelled_test() ->
    File = file("listener_cancelled"),
    Started = proctor_listener:handle_begin(group, module([1], "cart"), state(File)),
    Kept = proctor_listener:handle_cancel(test, [{id, [1, 1]}], Started),
    ?assertEqual(Started, Kept),
    Cancelled = proctor_listener:handle_cancel(group, module([1], "cart"), Kept),
    ?assertEqual(state(File), Cancelled),
    ?assertEqual({ok, #{}}, proctor_timings:load(File)),
    ?assertEqual(ok, proctor_listener:terminate({ok, []}, Cancelled)).

failed_test() ->
    File = file("listener_failed"),
    Started = proctor_listener:handle_begin(group, module([1], "cart"), noted(File)),
    Failed = [
        {id, [1, 1]}, {status, {error, {error, bad, []}}}, {source, {cart_tests, total_test, 0}}
    ],
    Next = proctor_listener:handle_end(test, Failed, Started),
    Passed = [{id, [1, 2]}, {status, ok}, {source, {cart, other_test, 0}}],
    Kept = proctor_listener:handle_end(test, Passed, Next),
    Unexplained = proctor_listener:handle_cancel(group, [{id, [1, 3]}, {reason, undefined}], Kept),
    Setup = proctor_listener:handle_cancel(
        group, [{id, [1, 4]}, {reason, {abort, x}}], Unexplained
    ),
    Described = [{id, [1, 5]}, {reason, timeout}, {desc, ~"slow one\nsecond line"}],
    _ = proctor_listener:handle_cancel(test, Described, Setup),
    Loose = proctor_listener:handle_end(test, [{id, [2]}, {status, {skipped, x}}], noted(File)),
    ?assertEqual(noted(File), Loose),
    ?assertEqual(
        [
            {"", "setup"},
            {"cart", "cart_tests:total_test/0"},
            {"cart", "setup (cancelled)"},
            {"cart", "slow one (cancelled)"}
        ],
        proctor_retry:notes(File ++ ".failed")
    ),
    ?assertEqual([{"cart", "other_test/0"}], proctor_retry:notes(File ++ ".passed")).

state(File) ->
    #{file => File, notes => false, current => none}.

noted(File) ->
    (state(File))#{notes := true}.

quiet_test() ->
    File = file("listener_quiet"),
    Started = proctor_listener:handle_begin(group, module([1], "cart"), state(File)),
    Failed = [{id, [1, 1]}, {status, {error, {error, bad, []}}}, {source, {cart, x, 0}}],
    _ = proctor_listener:handle_end(test, Failed, Started),
    ?assertEqual([], proctor_retry:notes(File ++ ".failed")).

module(Id, Name) ->
    [{id, Id}, {desc, unicode:characters_to_binary(["module '", Name, "'"])}].

file(Name) ->
    File = filename:absname(filename:join(["_build", "test", "proctor_tests", Name])),
    ok = filelib:ensure_dir(File),
    ok = proctor_timings:clear(File),
    File.
