-module(proctor_timings_tests).

-include_lib("eunit/include/eunit.hrl").

missing_test() ->
    ?assertEqual({ok, #{}}, proctor_timings:load(file("missing"))).

unreadable_test() ->
    ?assertMatch({error, eisdir}, proctor_timings:load(filename:dirname(file("dir")))).

round_trip_test() ->
    File = file("round_trip"),
    Timings = #{
        {ct, "test/a_SUITE"} => 351,
        {ct, "apps/my shop/test/b_SUITE"} => 0,
        {eunit, "cart"} => 12,
        {eunit, [107, 246, 107]} => 3
    },
    ?assertEqual(ok, proctor_timings:save(File, Timings)),
    ?assertEqual({ok, Timings}, proctor_timings:load(File)).

sorted_test() ->
    File = file("sorted"),
    ok = proctor_timings:save(File, #{{eunit, "b"} => 2, {ct, "z"} => 9, {eunit, "a"} => 1}),
    ?assertEqual({ok, ~"ct z 9\neunit a 1\neunit b 2\n"}, file:read_file(File)).

lenient_test() ->
    File = file("lenient"),
    ok = file:write_file(File, ~"ct a 1\r\n\r\n\nct b 2"),
    ?assertEqual({ok, #{{ct, "a"} => 1, {ct, "b"} => 2}}, proctor_timings:load(File)).

invalid_test_() ->
    [
        ?_assertEqual({error, {invalid_line, Line}}, loaded(Line))
     || Line <- [
            ~"prop a 1",
            ~"ct a",
            ~"ct a x",
            ~"ct a -1",
            ~"ct a 1.5",
            ~"ct  1",
            ~"cta1"
        ]
    ].

loaded(Line) ->
    File = file("invalid"),
    ok = file:write_file(File, Line),
    proctor_timings:load(File).

append_test() ->
    File = file("append"),
    _ = file:delete(File),
    ok = proctor_timings:append(File, ct, "a_SUITE", 5),
    ok = proctor_timings:append(File, ct, "b_SUITE", 7),
    ok = proctor_timings:append(File, ct, "a_SUITE", 9),
    ?assertEqual({ok, #{{ct, "a_SUITE"} => 9, {ct, "b_SUITE"} => 7}}, proctor_timings:load(File)).

known_test() ->
    Timings = #{{ct, "a"} => 1, {eunit, "b"} => 2},
    ?assertEqual(#{"a" => 1}, proctor_timings:known(ct, Timings)),
    ?assertEqual(#{"b" => 2}, proctor_timings:known(eunit, Timings)),
    ?assertEqual(#{}, proctor_timings:known(ct, #{})).

merge_test() ->
    Timings = #{{ct, "kept"} => 1, {ct, "gone"} => 2, {ct, "slower"} => 3, {eunit, "gone"} => 4},
    ?assertEqual(
        #{{ct, "kept"} => 1, {ct, "slower"} => 30, {ct, "new"} => 5, {eunit, "gone"} => 4},
        proctor_timings:merge(ct, ["kept", "slower", "new"], #{"slower" => 30, "new" => 5}, Timings)
    ).

file(Name) ->
    File = filename:absname(filename:join(["_build", "test", "proctor_tests", Name])),
    ok = filelib:ensure_dir(File),
    File.
