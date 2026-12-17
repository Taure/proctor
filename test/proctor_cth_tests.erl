-module(proctor_cth_tests).

-include_lib("eunit/include/eunit.hrl").

measured_test() ->
    File = file("cth_measured"),
    {ok, State} = proctor_cth:init(id, File),
    {config, Started} = proctor_cth:pre_init_per_suite(a_SUITE, config, State),
    ok = timer:sleep(20),
    {returned, Ended} = proctor_cth:post_end_per_suite(a_SUITE, config, returned, Started),
    {ok, #{{ct, "a_SUITE"} := Millis} = Timings} = proctor_timings:load(File),
    ?assertEqual(1, map_size(Timings)),
    ?assert(Millis >= 20),
    ?assertEqual(State, Ended).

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
    _ = file:delete(File),
    File.
