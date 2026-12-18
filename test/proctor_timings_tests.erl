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
    ?assertEqual({error, {invalid_line, 1}}, proctor_timings:load(File)).

numbered_test() ->
    File = file("numbered"),
    ok = file:write_file(File, ~"ct test/a_SUITE 1\n\nsecret token\nct test/b_SUITE 2\n"),
    ?assertEqual({error, {invalid_line, 3}}, proctor_timings:load(File)).

linked_test() ->
    File = file("timings_link"),
    Target = file("timings_link_target"),
    ok = file:write_file(Target, ~"ct test/a_SUITE 1\n"),
    ok = file:make_symlink(Target, File),
    ?assertEqual({error, not_a_file}, proctor_timings:load(File)).

planted_test() ->
    File = file("planted"),
    Victim = file("planted_victim"),
    ok = file:write_file(Victim, ~"untouched"),
    _ = file:delete(File ++ ".tmp"),
    ok = file:make_symlink(Victim, File ++ ".tmp"),
    ?assertEqual(ok, proctor_timings:save(File, #{{ct, "a"} => 1})),
    ?assertEqual({ok, ~"untouched"}, file:read_file(Victim)),
    ?assertEqual({ok, #{{ct, "a"} => 1}}, proctor_timings:load(File)),
    ok = file:delete(File ++ ".tmp").

exclusive_test() ->
    File = file("exclusive"),
    Draft = file("exclusive_draft"),
    Victim = file("exclusive_victim"),
    ok = file:write_file(Victim, ~"untouched"),
    ok = file:make_symlink(Victim, Draft),
    ?assertEqual({error, eexist}, proctor_timings:save(File, Draft, #{{ct, "a"} => 1})),
    ?assertEqual({ok, ~"untouched"}, file:read_file(Victim)),
    ?assertMatch({ok, _}, file:read_link(Draft)),
    ?assertNot(filelib:is_file(File)),
    ok = file:delete(Draft),
    ok = file:write_file(Draft, ~"mine"),
    ?assertEqual({error, eexist}, proctor_timings:save(File, Draft, #{{ct, "a"} => 1})),
    ?assertEqual({ok, ~"mine"}, file:read_file(Draft)).

discarded_test() ->
    Dir = file("discarded_dir"),
    Draft = file("discarded_draft"),
    ok = filelib:ensure_path(Dir),
    ?assertMatch({error, _}, proctor_timings:save(Dir, Draft, #{{ct, "a"} => 1})),
    ?assertNot(filelib:is_file(Draft)).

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
        ?_assertEqual({error, {invalid_line, 1}}, loaded(Line))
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

detail_test() ->
    File = file("detail"),
    ok = proctor_timings:clear(File),
    ?assertEqual({ok, #{}}, proctor_timings:detail(File)),
    ok = proctor_timings:append(File, eunit, "cart", 300, 40, 7),
    ok = proctor_timings:append(File, ct, "a_SUITE", 20),
    ?assertEqual(
        {ok, #{{eunit, "cart"} => {300, 40, 7}, {ct, "a_SUITE"} => {20, 0, 0}}},
        proctor_timings:detail(File)
    ),
    ?assertEqual(
        {ok, #{{eunit, "cart"} => 300, {ct, "a_SUITE"} => 20}}, proctor_timings:load(File)
    ),
    ok = proctor_timings:clear(File),
    ?assertEqual({ok, #{}}, proctor_timings:detail(File)).

combine_test() ->
    Base = #{{ct, "kept"} => 1, {ct, "gone"} => 2, {ct, "slower"} => 3, {eunit, "kept"} => 4},
    First = #{{ct, "kept"} => 1, {ct, "slower"} => 30, {ct, "new"} => 5, {eunit, "kept"} => 4},
    Second = Base#{{eunit, "kept"} => 40, {eunit, "new"} => 6},
    ?assertEqual(
        #{
            {ct, "kept"} => 1,
            {ct, "slower"} => 30,
            {ct, "new"} => 5,
            {eunit, "kept"} => 40,
            {eunit, "new"} => 6
        },
        proctor_timings:combine(Base, [First, Second])
    ),
    ?assertEqual(Base, proctor_timings:combine(Base, [Base, Base])),
    ?assertEqual(Base, proctor_timings:combine(Base, [])).

combine_last_test() ->
    Base = #{{ct, "a"} => 1, {ct, "b"} => 2},
    ?assertEqual(
        #{{ct, "a"} => 30, {ct, "b"} => 2},
        proctor_timings:combine(Base, [Base#{{ct, "a"} => 20}, Base#{{ct, "a"} => 30}])
    ),
    ?assertEqual(
        #{{ct, "a"} => 20, {ct, "b"} => 2},
        proctor_timings:combine(Base, [#{{ct, "b"} => 2}, Base#{{ct, "a"} => 20}])
    ).

file(Name) ->
    File = filename:absname(filename:join(["_build", "test", "proctor_tests", Name])),
    ok = filelib:ensure_dir(File),
    _ = file:delete(File),
    File.
