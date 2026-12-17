-module(proctor_timings_tests).

-include_lib("eunit/include/eunit.hrl").

missing_test() ->
    ?assertEqual({ok, #{}}, proctor_timings:load(file("missing"))).

not_a_file_test() ->
    ?assertEqual({error, not_a_file}, proctor_timings:load(filename:dirname(file("dir")))).

too_large_test() ->
    File = file("too_large"),
    ok = file:write_file(File, lists:duplicate(70000, ~"ct test/a_SUITE 1\n")),
    ?assertEqual({error, too_large}, proctor_timings:load(File)).

encoding_test() ->
    File = file("encoding"),
    ok = file:write_file(File, <<"ct test/", 255, 254, " 5\n">>),
    ?assertEqual(
        {error, {invalid_line, <<"ct test/", 255, 254, " 5">>}}, proctor_timings:load(File)
    ).

shortened_test() ->
    File = file("shortened"),
    ok = file:write_file(File, binary:copy(~"x", 500)),
    ?assertEqual({error, {invalid_line, binary:copy(~"x", 80)}}, proctor_timings:load(File)).

nested_test() ->
    File = filename:join([filename:dirname(file("nested")), "nested_dir", "deep", "timings"]),
    _ = file:del_dir_r(filename:dirname(filename:dirname(File))),
    ?assertEqual(ok, proctor_timings:save(File, #{{ct, "a"} => 1})),
    ?assertEqual({ok, #{{ct, "a"} => 1}}, proctor_timings:load(File)),
    ?assertEqual({ok, ["timings"]}, file:list_dir(filename:dirname(File))).

unwritable_test() ->
    File = filename:join(file("unwritable_blocker"), "timings"),
    ok = file:write_file(filename:dirname(File), ~""),
    ?assertMatch({error, _}, proctor_timings:save(File, #{{ct, "a"} => 1})).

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
    _ = file:delete(File),
    File.
