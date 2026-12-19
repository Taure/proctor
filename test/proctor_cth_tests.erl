-module(proctor_cth_tests).

-include_lib("eunit/include/eunit.hrl").

-export([all/0]).

measured_test() ->
    File = file("cth_measured"),
    {ok, State} = proctor_cth:init(id, File),
    {config, Started} = proctor_cth:pre_init_per_suite(a_SUITE, config, State),
    ok = timer:sleep(20),
    {[_ | _] = Config, Started} = proctor_cth:pre_init_per_testcase(
        a_SUITE, run, [{kept, 1}], Started
    ),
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
        {short, Cases},
        odd
    ],
    ?assertEqual(Groups, proctor_cth:post_groups(a_SUITE, Groups)),
    ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, Groups)),
    {ok, State} = proctor_cth:init(id, #{file => file("cth_seeded"), seed => 7}),
    [Loose, Strict, Own, {outer, [parallel], Outer}, Short, odd] =
        proctor_cth:post_groups(a_SUITE, Groups),
    ?assertEqual({loose, [], proctor_order:shuffle(Cases, 7, {a_SUITE, loose})}, Loose),
    ?assertNotEqual({loose, [], Cases}, Loose),
    ?assertEqual({strict, [sequence], Cases}, Strict),
    ?assertEqual({own, [{shuffle, {1, 2, 3}}], Cases}, Own),
    ?assertEqual({short, [], proctor_order:shuffle(Cases, 7, {a_SUITE, short})}, Short),
    Members = #{
        {group, inner} => {inner, [], proctor_order:shuffle(Cases, 7, {a_SUITE, inner})},
        {group, held} => {held, [shuffle], Cases},
        {group, loose} => {group, loose}
    },
    ?assertEqual(
        [
            maps:get(Key, Members)
         || Key <- proctor_order:shuffle(maps:keys(Members), 7, {a_SUITE, outer})
        ],
        Outer
    ),
    Repeated = {testcase, seven, [{repeat, 2}]},
    All = Cases ++ [{group, loose}, Repeated],
    ?assertEqual(
        [
            case Test of
                seven -> Repeated;
                _ -> Test
            end
         || Test <- proctor_order:shuffle(Cases ++ [{group, loose}, seven], 7, a_SUITE)
        ],
        proctor_cth:post_all(a_SUITE, All, [])
    ),
    ?assertNotEqual(All, proctor_cth:post_all(a_SUITE, All, [])),
    ?assertNotEqual(
        proctor_cth:post_all(a_SUITE, All, []), proctor_cth:post_all(b_SUITE, All, [])
    ),
    ?assertEqual({skip, off}, proctor_cth:post_all(a_SUITE, {skip, off}, [])),
    ok = proctor_cth:terminate(State),
    ?assertEqual(Groups, proctor_cth:post_groups(a_SUITE, Groups)),
    ?assertEqual(All, proctor_cth:post_all(a_SUITE, All, [])).

%% A group stays where it is among the others when its members or its
%% properties change: a seed written down still gives the order it gave.
named_test() ->
    {ok, State} = proctor_cth:init(id, #{file => file("cth_named"), seed => 7}),
    Places = [
        members(Group)
     || Group <- [
            {inner, [sequence], [seven]},
            {inner, [sequence], [seven, eight]},
            {inner, [], [seven, eight]},
            {inner, [seven, eight]},
            {group, inner}
        ]
    ],
    ?assertMatch([_], lists:usort(Places)),
    [Listed | _] =
        Orders = [
            listed(Group)
         || Group <- [
                {group, inner},
                {group, inner, []},
                {group, inner, [sequence]},
                {group, inner, default, [{deep, [parallel]}]}
            ]
        ],
    ?assertMatch([_], lists:usort(Orders)),
    ?assertNotEqual(inner, lists:last(Listed)),
    ok = proctor_cth:terminate(State).

members(Group) ->
    Cases = [one, two, three, four, five, six],
    [{outer, [], [_ | _] = Members}] =
        proctor_cth:post_groups(a_SUITE, [{outer, [], Cases ++ [Group]}]),
    [name(Member) || Member <- Members].

listed(Group) ->
    [_ | _] = Tests = proctor_cth:post_all(a_SUITE, [one, two, three, four, five, six, Group], []),
    [name(Test) || Test <- Tests].

name({group, Name}) -> Name;
name({group, Name, _}) -> Name;
name({group, Name, _, _}) -> Name;
name({Name, _, _}) -> Name;
name(Case) -> Case.

zero_test() ->
    Cases = [one, two, three, four, five, six],
    {ok, State} = proctor_cth:init(id, #{file => file("cth_zero"), seed => 0}),
    ?assertEqual(
        proctor_order:shuffle(Cases, 0, a_SUITE), proctor_cth:post_all(a_SUITE, Cases, [])
    ),
    ?assertNotEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])),
    ok = proctor_cth:terminate(State),
    ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])).

unseeded_test() ->
    Cases = [one, two, three, four, five, six],
    {ok, State} = proctor_cth:init(id, #{file => file("cth_unseeded")}),
    ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])),
    ?assertEqual([{loose, [], Cases}], proctor_cth:post_groups(a_SUITE, [{loose, [], Cases}])),
    ?assertEqual(ok, proctor_cth:terminate(State)).

%% all/0 of this module makes a sequence of one group and hands another one
%% a shuffle of its own, as a suite can.
overridden_test() ->
    Cases = [one, two, three, four, five, six],
    Groups = [
        {made, [], Cases},
        {own, [], Cases},
        {loose, [], Cases},
        {outer, [], [{deep, [], Cases}, {deeper, [parallel], [{deepest, [], Cases}]}]}
    ],
    {ok, State} = proctor_cth:init(id, #{file => file("cth_overridden"), seed => 7}),
    [Made, Own, Loose, {outer, [], [_, _] = Outer}] = proctor_cth:post_groups(?MODULE, Groups),
    ?assertEqual({made, [], Cases}, Made),
    ?assertEqual({own, [], Cases}, Own),
    ?assertEqual({loose, [], proctor_order:shuffle(Cases, 7, {?MODULE, loose})}, Loose),
    ?assertEqual(
        lists:sort([{deep, [], Cases}, {deeper, [parallel], [{deepest, [], Cases}]}]),
        lists:sort(Outer)
    ),
    ok = proctor_cth:terminate(State).

all() ->
    [
        {group, made, [sequence]},
        {group, own, [{shuffle, {1, 2, 3}}]},
        {group, loose, default},
        {group, outer, [], [{deep, [sequence]}, {deeper, [parallel], [{deepest, [shuffle]}]}]}
    ].

%% Several of these hooks in one run. The first to bring a seed owns it: one
%% without a seed, and one that a suite names with a seed of its own, leave
%% it alone at their start and at their end.
shared_test() ->
    Cases = [one, two, three, four, five, six],
    Shuffled = proctor_order:shuffle(Cases, 7, a_SUITE),
    {ok, Seeded} = proctor_cth:init(id, #{file => file("cth_shared"), seed => 7}),
    {ok, Plain} = proctor_cth:init(id, file("cth_shared_plain")),
    {ok, Late} = proctor_cth:init(id, #{file => file("cth_shared_late"), seed => 9}),
    ?assertEqual(Shuffled, proctor_cth:post_all(a_SUITE, Cases, [])),
    ok = proctor_cth:terminate(Plain),
    ok = proctor_cth:terminate(Late),
    ?assertEqual(Shuffled, proctor_cth:post_all(a_SUITE, Cases, [])),
    ok = proctor_cth:terminate(Seeded),
    ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])).

%% A run that never ended leaves its seed behind. The next run of Common Test
%% has another ct_util_server: it does not take that seed and may bring one.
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
        ?assertEqual([{loose, [], Cases}], proctor_cth:post_groups(a_SUITE, [{loose, [], Cases}])),
        {ok, Later} = proctor_cth:init(id, #{file => file("cth_left_later"), seed => 9}),
        ?assertEqual(
            proctor_order:shuffle(Cases, 9, a_SUITE), proctor_cth:post_all(a_SUITE, Cases, [])
        ),
        ok = proctor_cth:terminate(State),
        ?assertNotEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])),
        ok = proctor_cth:terminate(Later),
        ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, []))
    after
        true = unregister(ct_util_server),
        Next ! stop
    end,
    ?assertEqual(Cases, proctor_cth:post_all(a_SUITE, Cases, [])).

%% A test case runs with a tag of --only, or with no --only, and with none of
%% --exclude. A group that empties leaves the groups that name it.
tagged_test() ->
    Suite = proctor_tagged,
    Groups = Suite:groups(),
    hooked(#{file => file("cth_fast"), exclude => [slow]}, fun() ->
        ?assertEqual(
            [
                {outer, [parallel], [{group, inner}, {deep, [], [db]}]},
                {inner, [], [db]},
                {held, []},
                {spare, [], [lone]},
                not_a_group
            ],
            proctor_cth:post_groups(Suite, Groups)
        ),
        ?assertEqual([plain, {group, outer}], proctor_cth:post_all(Suite, Suite:all(), []))
    end),
    hooked(#{file => file("cth_db"), only => ["none", "db"]}, fun() ->
        ?assertEqual(
            [
                {outer, [parallel], [{group, inner}, {deep, [], [db]}]},
                {inner, [], [db]},
                {held, []},
                {spare, [], [lone]},
                not_a_group
            ],
            proctor_cth:post_groups(Suite, Groups)
        ),
        ?assertEqual([both, {group, outer}], proctor_cth:post_all(Suite, Suite:all(), []))
    end),
    hooked(#{file => file("cth_also"), only => [also], exclude => [db]}, fun() ->
        ?assertEqual(
            [slow, {group, outer}, {testcase, slow, [{repeat, 2}]}, {group, held, [sequence]}],
            proctor_cth:post_all(Suite, Suite:all(), [])
        ),
        ?assertEqual(
            [
                {outer, [parallel], [slow, {group, inner}]},
                {inner, [], [{group, held}]},
                {held, [slow]},
                {spare, [], [lone]},
                not_a_group
            ],
            proctor_cth:post_groups(Suite, Groups)
        )
    end),
    ?assertEqual(Groups, proctor_cth:post_groups(Suite, Groups)),
    ?assertEqual(Suite:all(), proctor_cth:post_all(Suite, Suite:all(), [])).

%% Tags that are not atoms leave nothing out: that test runs, as it would
%% without the hook, and a listing that cannot be read stays as it is.
malformed_test() ->
    Suite = proctor_tagged,
    hooked(#{file => file("cth_malformed"), only => [slow]}, fun() ->
        ?assertEqual([odd, broken], proctor_cth:post_all(Suite, [plain, odd, broken], [])),
        %% [plain | odd] and [{held, [plain | slow]}], in the external term
        %% format: eqWAlizer refuses an improper list written out.
        Improper = binary_to_term(<<131, 108, 1:32, 119, 5, "plain", 119, 3, "odd">>),
        ?assertEqual(Improper, apply(proctor_cth, post_all, [Suite, Improper, []])),
        Held = binary_to_term(
            <<131, 108, 1:32, 104, 2, 119, 4, "held", 108, 1:32, 119, 5, "plain", 119, 4, "slow",
                106>>
        ),
        ?assertEqual(Held, proctor_cth:post_groups(Suite, Held))
    end),
    hooked(#{file => file("cth_malformed_fast"), exclude => [slow]}, fun() ->
        ?assertEqual([plain, broken], proctor_cth:post_all(Suite, [plain, odd, broken], [])),
        ?assertEqual(
            [{group, outer, [], [{inner, [parallel], []}]}],
            proctor_cth:post_all(
                Suite,
                [{group, outer, [], [{inner, [parallel], [{held, []}]}, {held, [sequence]}]}],
                []
            )
        )
    end).

hooked(Setting, Test) ->
    {ok, State} = proctor_cth:init(id, Setting),
    try
        Test()
    after
        proctor_cth:terminate(State)
    end.

%% A suite with no test case left never reaches init_per_suite: it is
%% measured here, at no time.
emptied_test() ->
    File = file("cth_emptied"),
    {ok, State} = proctor_cth:init(id, #{file => File, only => [none]}),
    ?assertEqual([], proctor_cth:post_all(proctor_tagged, proctor_tagged:all(), [])),
    ?assertEqual([], proctor_cth:post_all(a_SUITE, [], [])),
    ok = proctor_cth:terminate(State),
    ?assertEqual({ok, #{{ct, "proctor_tagged"} => {0, 0, 0}}}, proctor_timings:detail(File)),
    %% lone is only in a group all/0 never names, so it is not counted.
    ?assertEqual(
        #{{ct, "proctor_tagged"} => {0, 4}, {ct, "a_SUITE"} => {0, 0}}, proctor_timings:counts(File)
    ).

refused_test() ->
    File = file("cth_refused"),
    ?assertError(function_clause, proctor_cth:init(id, #{file => File, seed => -1})),
    %% Common Test hands over whatever a suite or a config file says.
    ?assertError(function_clause, apply(proctor_cth, init, [id, #{seed => 7}])),
    ?assertError(function_clause, apply(proctor_cth, init, [id, #{file => File, seed => "7"}])),
    ?assertError(function_clause, apply(proctor_cth, init, [id, [{file, File}, {seed, 7}]])),
    ?assertError(function_clause, apply(proctor_cth, init, [id, #{file => File, only => [1]}])),
    ?assertError(function_clause, apply(proctor_cth, init, [id, #{file => File, exclude => slow}])),
    ?assertError(
        {badtext, _}, apply(proctor_cth, init, [id, #{file => File, only => [[100, foo]]}])
    ),
    ?assertEqual(groups, proctor_cth:post_groups(a_SUITE, groups)),
    ?assertEqual([], proctor_cth:post_groups(a_SUITE, [])).

file(Name) ->
    File = filename:absname(filename:join(["_build", "test", "proctor_tests", Name])),
    ok = filelib:ensure_dir(File),
    ok = proctor_timings:clear(File),
    File.
