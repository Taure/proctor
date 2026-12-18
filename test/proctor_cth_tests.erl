-module(proctor_cth_tests).

-include_lib("eunit/include/eunit.hrl").

measured_test() ->
    File = file("cth_measured"),
    {ok, State} = proctor_cth:init(id, File),
    {config, Started} = proctor_cth:pre_init_per_suite(a_SUITE, config, State),
    ok = timer:sleep(20),
    {Config, Started} = proctor_cth:pre_init_per_testcase(a_SUITE, run, [{kept, 1}], Started),
    ok = timer:sleep(20),
    {passed, Started} = proctor_cth:post_end_per_testcase(a_SUITE, run, Config, passed, Started),
    {failed, Started} = proctor_cth:post_end_per_testcase(a_SUITE, run, [], failed, Started),
    {skipped, Started} = proctor_cth:post_end_per_testcase(b_SUITE, run, Config, skipped, Started),
    {returned, Ended} = proctor_cth:post_end_per_suite(a_SUITE, config, returned, Started),
    {ok, #{{ct, "a_SUITE"} := Millis} = Timings} = proctor_timings:load(File),
    {ok, #{{ct, "a_SUITE"} := {Millis, Inside, 1}}} = proctor_timings:detail(File),
    ?assertEqual(1, proplists:get_value(kept, Config)),
    ?assertEqual(1, map_size(Timings)),
    ?assert(Millis >= 40),
    ?assert(Inside >= 20 andalso Inside =< Millis),
    ?assertEqual(State, Ended).

skipped_test() ->
    File = file("cth_skipped"),
    {ok, State} = proctor_cth:init(id, File),
    Skip = {skip, off},
    Save = {skip_and_save, off, []},
    {config, One} = proctor_cth:pre_init_per_suite(a_SUITE, config, State),
    {Skip, Ended} = proctor_cth:post_init_per_suite(a_SUITE, config, Skip, One),
    {config, Two} = proctor_cth:pre_init_per_suite(b_SUITE, config, Ended),
    {Save, Ended} = proctor_cth:post_init_per_suite(b_SUITE, config, Save, Two),
    {config, Three} = proctor_cth:pre_init_per_suite(c_SUITE, config, Ended),
    ?assertEqual({[], Three}, proctor_cth:post_init_per_suite(c_SUITE, config, [], Three)),
    ?assertEqual(State, Ended),
    {ok, Timings} = proctor_timings:load(File),
    ?assertEqual([{ct, "a_SUITE"}, {ct, "b_SUITE"}], lists:sort(maps:keys(Timings))),
    ?assertMatch({ok, #{{ct, "a_SUITE"} := {_, 0, 0}}}, proctor_timings:detail(File)).

opaque_test() ->
    {ok, State} = proctor_cth:init(id, file("cth_opaque")),
    ?assertEqual({config, State}, proctor_cth:pre_init_per_testcase(a_SUITE, run, config, State)),
    ?assertEqual(
        {returned, State}, proctor_cth:post_end_per_testcase(a_SUITE, run, config, returned, State)
    ).

unstarted_test() ->
    File = file("cth_unstarted"),
    {ok, State} = proctor_cth:init(id, File),
    ?assertEqual(
        {returned, State}, proctor_cth:post_end_per_suite(a_SUITE, config, returned, State)
    ),
    ?assertEqual({ok, #{}}, proctor_timings:load(File)).

file(Name) ->
    File = filename:absname(filename:join(["_build", "test", "proctor_tests", Name])),
    ok = filelib:ensure_dir(File),
    ok = proctor_timings:clear(File),
    File.
