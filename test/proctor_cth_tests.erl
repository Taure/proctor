-module(proctor_cth_tests).

-include_lib("eunit/include/eunit.hrl").

-export([all/0]).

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
    {config, Started} = proctor_cth:pre_init_per_suite(a_SUITE, config, State),
    ?assertEqual(Started, proctor_cth:on_tc_skip(a_SUITE, run, {tc_user_skip, off}, Started)),
    Ended = proctor_cth:on_tc_skip(a_SUITE, end_per_suite, {tc_user_skip, off}, Started),
    ?assertEqual(State, Ended),
    ?assertEqual({ok, Ended}, proctor_cth:post_end_per_suite(a_SUITE, config, ok, Ended)),
    {ok, Timings} = proctor_timings:load(File),
    ?assertEqual([{ct, "a_SUITE"}], maps:keys(Timings)),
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

seeded_test() ->
    Cases = [one, two, three, four, five, six],
    Groups = [
        {loose, [], Cases},
        {strict, [sequence], Cases},
        {own, [{shuffle, {1, 2, 3}}], Cases},
        {outer, [parallel], [{inner, [], Cases}, {held, [shuffle], Cases}, {group, loose}]},
        odd
    ],
    ?assertEqual(Groups, proctor_cth:post_groups(a_SUITE, Groups)),
    ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, Groups)),
    {ok, State} = proctor_cth:init(id, #{file => file("cth_seeded"), seed => 7}),
    [Loose, Strict, Own, {outer, [parallel], Outer}, odd] = proctor_cth:post_groups(
        a_SUITE, Groups
    ),
    Inner = {inner, [], proctor_order:shuffle(Cases, 7, {a_SUITE, inner})},
    ?assertEqual({loose, [], proctor_order:shuffle(Cases, 7, {a_SUITE, loose})}, Loose),
    ?assertNotEqual({loose, [], Cases}, Loose),
    ?assertEqual({strict, [sequence], Cases}, Strict),
    ?assertEqual({own, [{shuffle, {1, 2, 3}}], Cases}, Own),
    ?assertEqual(
        proctor_order:shuffle(
            [Inner, {held, [shuffle], Cases}, {group, loose}], 7, {a_SUITE, outer}
        ),
        Outer
    ),
    All = Cases ++ [{group, loose}, {testcase, one, [{repeat, 2}]}],
    ?assertEqual(proctor_order:shuffle(All, 7, a_SUITE), proctor_cth:post_all(a_SUITE, All, [])),
    ?assertNotEqual(All, proctor_cth:post_all(a_SUITE, All, [])),
    ?assertNotEqual(
        proctor_cth:post_all(a_SUITE, All, []), proctor_cth:post_all(b_SUITE, All, [])
    ),
    ?assertEqual({skip, off}, proctor_cth:post_all(a_SUITE, {skip, off}, [])),
    ok = proctor_cth:terminate(State),
    ?assertEqual(Groups, proctor_cth:post_groups(a_SUITE, Groups)),
    ?assertEqual(All, proctor_cth:post_all(a_SUITE, All, [])).

%% all/0 of this module makes a sequence of one group and hands another one
%% a shuffle of its own, as a suite can.
overridden_test() ->
    Cases = [one, two, three, four, five, six],
    Groups = [
        {made, [], Cases},
        {own, [], Cases},
        {loose, [], Cases},
        {outer, [], [{deep, [], Cases}, {deeper, [parallel], Cases}]}
    ],
    {ok, State} = proctor_cth:init(id, #{file => file("cth_overridden"), seed => 7}),
    [Made, Own, Loose, {outer, [], [_, _] = Outer}] = proctor_cth:post_groups(?MODULE, Groups),
    ?assertEqual({made, [], Cases}, Made),
    ?assertEqual({own, [], Cases}, Own),
    ?assertEqual({loose, [], proctor_order:shuffle(Cases, 7, {?MODULE, loose})}, Loose),
    ?assertEqual(
        lists:sort([{deep, [], Cases}, {deeper, [parallel], Cases}]), lists:sort(Outer)
    ),
    ok = proctor_cth:terminate(State).

all() ->
    [
        {group, made, [sequence]},
        {group, own, [{shuffle, {1, 2, 3}}]},
        {group, loose, default},
        {group, outer, [], [{deep, [sequence]}, {deeper, [parallel], [{deepest, [shuffle]}]}]},
        {group, deeper, [sequence]}
    ].

%% Two of these hooks in one run: the one without a seed leaves the seed of
%% the other alone, at its start and at its end.
shared_test() ->
    Cases = [one, two, three, four, five, six],
    {ok, Seeded} = proctor_cth:init(id, #{file => file("cth_shared"), seed => 7}),
    {ok, Plain} = proctor_cth:init(id, file("cth_shared_plain")),
    ?assertNotEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])),
    ok = proctor_cth:terminate(Plain),
    ?assertNotEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])),
    ok = proctor_cth:terminate(Seeded),
    ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])).

%% A run that never ended leaves its seed behind. The next run of Common Test
%% has another ct_util_server and does not take it.
left_test() ->
    Cases = [one, two, three, four, five, six],
    {ok, State} = proctor_cth:init(id, #{file => file("cth_left"), seed => 7}),
    ?assertNotEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])),
    Next = spawn_link(fun() ->
        receive
            stop -> ok
        end
    end),
    true = register(ct_util_server, Next),
    try
        ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])),
        ?assertEqual([{loose, [], Cases}], proctor_cth:post_groups(a_SUITE, [{loose, [], Cases}]))
    after
        true = unregister(ct_util_server),
        Next ! stop
    end,
    ok = proctor_cth:terminate(State).

refused_test() ->
    File = file("cth_refused"),
    ?assertError(function_clause, proctor_cth:init(id, #{file => File, seed => -1})),
    %% Common Test hands over whatever a suite or a config file says.
    ?assertError(function_clause, apply(proctor_cth, init, [id, #{seed => 7}])),
    ?assertError(function_clause, apply(proctor_cth, init, [id, #{file => File, seed => "7"}])),
    ?assertEqual(groups, proctor_cth:post_groups(a_SUITE, groups)).

file(Name) ->
    File = filename:absname(filename:join(["_build", "test", "proctor_tests", Name])),
    ok = filelib:ensure_dir(File),
    ok = proctor_timings:clear(File),
    File.
