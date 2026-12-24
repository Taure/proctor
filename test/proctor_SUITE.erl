-module(proctor_SUITE).

-include_lib("stdlib/include/assert.hrl").

-define(BATCH, 12).

-export([all/0, groups/0, suite/0, init_per_testcase/2, end_per_testcase/2]).
-export([
    ct_cover/1,
    ct_balance/1,
    ct_record/1,
    ct_skipped/1,
    ct_narrowed/1,
    ct_selectors/1,
    ct_expect/1,
    ct_failed/1,
    ct_refused/1,
    ct_spare/1,
    ct_umbrella/1,
    ct_flat/1,
    ct_dir/1,
    ct_dep/1,
    ct_nested/1,
    ct_unplanned/1,
    ct_capped/1,
    ct_merge/1,
    ct_seed/1,
    ct_seed_shards/1,
    ct_tags/1,
    ct_retries/1,
    ct_retries_failed/1,
    eunit_seed/1,
    eunit_tags/1,
    eunit_retries/1,
    eunit_retries_failed/1,
    eunit_retries_helper/1,
    eunit_retries_late/1,
    eunit_retries_unseen/1,
    ct_retries_skipped/1,
    ct_retries_logdir/1,
    ct_retries_unrun/1,
    eunit_retries_cover/1,
    ct_retries_unnamed/1,
    ct_quarantine/1,
    eunit_quarantine/1,
    eunit_cover/1,
    eunit_parity/1,
    eunit_paired/1,
    eunit_twice/1,
    eunit_times/1,
    eunit_record/1,
    eunit_failed/1,
    eunit_unplanned/1,
    eunit_refused/1,
    doctest_passed/1,
    doctest_failed/1,
    doctest_global/1,
    doctest_extras/1
]).

% Each test case drives a rebar3 of its own. Run in batches, so that a few
% of them run at a time and not all, which runs out of memory on a small
% machine.
all() ->
    [{group, Name} || {Name, _, _} <- groups()].

groups() ->
    batches(1, [
        ct_cover,
        ct_balance,
        ct_record,
        ct_skipped,
        ct_narrowed,
        ct_selectors,
        ct_expect,
        ct_failed,
        ct_refused,
        ct_spare,
        ct_umbrella,
        ct_flat,
        ct_dir,
        ct_dep,
        ct_nested,
        ct_unplanned,
        ct_capped,
        ct_merge,
        ct_seed,
        ct_seed_shards,
        ct_tags,
        ct_retries,
        ct_retries_failed,
        eunit_seed,
        eunit_tags,
        eunit_retries,
        eunit_retries_failed,
        eunit_retries_helper,
        eunit_retries_late,
        eunit_retries_unseen,
        ct_retries_skipped,
        ct_retries_logdir,
        ct_retries_unrun,
        eunit_retries_cover,
        ct_retries_unnamed,
        ct_quarantine,
        eunit_quarantine,
        eunit_cover,
        eunit_parity,
        eunit_paired,
        eunit_twice,
        eunit_times,
        eunit_record,
        eunit_failed,
        eunit_unplanned,
        eunit_refused,
        doctest_passed,
        doctest_failed,
        doctest_global,
        doctest_extras
    ]).

batches(_Index, []) ->
    [];
batches(Index, Cases) ->
    {Batch, Rest} = lists:split(min(?BATCH, length(Cases)), Cases),
    [
        {list_to_atom("batch_" ++ integer_to_list(Index)), [parallel], Batch}
        | batches(Index + 1, Rest)
    ].

suite() ->
    [{timetrap, {minutes, 10}}].

init_per_testcase(Case, Config) ->
    Dir = filename:join(private(Config), atom_to_list(Case)),
    ok = write(Dir, project(Case)),
    ok = plugin(Dir),
    [{dir, Dir} | Config].

end_per_testcase(_Case, _Config) ->
    ok.

ct_cover(Config) ->
    Dir = dir(Config),
    {0, First} = proctor(Dir, ["ct", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["ct", "--shard", "2/2"]),
    {0, Plain} = rebar3(Dir, ["ct"]),
    ?assertEqual([~"test/a_SUITE", ~"test/c_SUITE"], chosen(First)),
    ?assertEqual([~"test/b_SUITE", ~"test/d_SUITE"], chosen(Second)),
    ?assertEqual(digest(First), digest(Second)),
    ?assertNotEqual(nomatch, string:find(First, "no timings yet")),
    ?assertEqual(4, passed(Plain)),
    ?assertEqual(passed(Plain), passed(First) + passed(Second)),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))).

ct_balance(Config) ->
    Dir = dir(Config),
    Timings = ~"ct test/a_SUITE 9000\nct test/b_SUITE 3000\nct test/gone_SUITE 99000\n",
    ok = file:write_file(filename:join(Dir, "proctor.timings"), Timings),
    {0, First} = proctor(Dir, ["ct", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["ct", "--shard", "2/2"]),
    {0, Whole} = proctor(Dir, ["ct"]),
    ?assertEqual([~"test/a_SUITE"], chosen(First)),
    ?assertEqual([~"test/b_SUITE", ~"test/c_SUITE", ~"test/d_SUITE"], chosen(Second)),
    ?assertEqual(digest(First), digest(Second)),
    ?assertNotEqual(nomatch, string:find(First, "about 9s of 18s (2 without a timing)")),
    ?assertNotEqual(nomatch, string:find(Whole, "shard 1/1, 4 of 4 suites")),
    ?assertEqual(4, passed(Whole)),
    ?assertEqual({ok, Timings}, file:read_file(filename:join(Dir, "proctor.timings"))).

ct_record(Config) ->
    Dir = dir(Config),
    File = filename:join(Dir, "proctor.timings"),
    ok = file:write_file(File, [
        ~"ct test/a_SUITE 10\nct test/b_SUITE 10\nct test/c_SUITE 10\n",
        ~"ct test/d_SUITE 77777\nct test/gone_SUITE 5\neunit kept 6\n"
    ]),
    {0, Output} = proctor(Dir, ["ct", "--record", "--shard", "2/2"]),
    ?assertEqual([~"test/a_SUITE", ~"test/b_SUITE", ~"test/c_SUITE"], chosen(Output)),
    ?assertNotEqual(nomatch, string:find(Output, "recorded 3 of 3 suites in proctor.timings")),
    {ok, Timings} = proctor_timings:load(File),
    ?assertMatch(
        #{
            {ct, "test/a_SUITE"} := _,
            {ct, "test/b_SUITE"} := _,
            {ct, "test/c_SUITE"} := _,
            {ct, "test/d_SUITE"} := 77777,
            {eunit, "kept"} := 6
        },
        Timings
    ),
    ?assertEqual(5, map_size(Timings)),
    ?assert(maps:get({ct, "test/a_SUITE"}, Timings) >= 300).

%% A suite that skips itself in init_per_suite still takes its time on every
%% run, and the time it had before it was switched off must not stay.
ct_skipped(Config) ->
    Dir = dir(Config),
    File = filename:join(Dir, "proctor.timings"),
    ok = file:write_file(File, ~"ct test/a_SUITE 10\nct test/off_SUITE 77777\n"),
    {0, Output} = proctor(Dir, ["ct", "--record"]),
    ?assertNotEqual(nomatch, string:find(Output, "recorded 2 of 2 suites in proctor.timings")),
    {ok, Timings} = proctor_timings:load(File),
    ?assertEqual(2, map_size(Timings)),
    ?assert(maps:get({ct, "test/off_SUITE"}, Timings) < 5000).

ct_narrowed(Config) ->
    Dir = dir(Config),
    File = filename:join(Dir, "proctor.timings"),
    Before = ~"ct test/a_SUITE 10\nct test/b_SUITE 20\nct test/c_SUITE 30\nct test/gone_SUITE 40\n",
    ok = file:write_file(File, Before),
    {0, Bare} = proctor(Dir, ["ct", "--record", "--suite", "a_SUITE"]),
    {0, Dotted} = proctor(Dir, ["ct", "--record", "--suite", "./test/b_SUITE.erl"]),
    {0, Joined} = proctor(Dir, [
        "ct", "--record", "--dir", filename:join(Dir, "test"), "--suite", "c_SUITE"
    ]),
    {ok, Timings} = proctor_timings:load(File),
    ok = file:write_file(File, ~"ct test/a_SUITE 9000\nct test/b_SUITE 20\nct test/c_SUITE 30\n"),
    {0, Listed} = proctor(Dir, ["ct", "--dir", filename:join(Dir, "test"), "--shard", "1/4"]),
    ?assertEqual([~"test/a_SUITE"], chosen(Bare)),
    ?assertEqual([~"test/b_SUITE"], chosen(Dotted)),
    ?assertEqual([~"test/c_SUITE"], chosen(Joined)),
    ?assertEqual([~"test/a_SUITE"], chosen(Listed)),
    ?assertNotEqual(nomatch, string:find(Bare, "about 0s of 0s")),
    ?assertEqual(
        [
            {ct, "test/a_SUITE"},
            {ct, "test/b_SUITE"},
            {ct, "test/c_SUITE"},
            {ct, "test/gone_SUITE"}
        ],
        lists:sort(maps:keys(Timings))
    ),
    ?assertEqual(40, maps:get({ct, "test/gone_SUITE"}, Timings)),
    ?assert(maps:get({ct, "test/a_SUITE"}, Timings) >= 300).

ct_selectors(Config) ->
    Dir = dir(Config),
    Suites = [~"test/a_SUITE", ~"test/b_SUITE", ~"test/c_SUITE", ~"test/d_SUITE"],
    ok = file:write_file(
        filename:join(Dir, "rebar.config"),
        [config(), ~"{ct_opts, [{suite, [\"a_SUITE\"]}, {ct_hooks, [cth_surefire]}]}.\n"]
    ),
    {0, Configured} = proctor(Dir, ["ct", "--record"]),
    {0, Overridden} = proctor(Dir, ["ct", "--dir", "test"]),
    {0, Plain} = rebar3(Dir, ["ct", "--dir", "test"]),
    ?assertEqual([~"test/a_SUITE"], chosen(Configured)),
    ?assertNotEqual(nomatch, string:find(Configured, "recorded 1 of 1 suites")),
    ?assertEqual(Suites, chosen(Overridden)),
    ?assertEqual(4, passed(Plain)),
    ?assertEqual(passed(Plain), passed(Overridden)),
    ?assertMatch(
        [_ | _], filelib:wildcard(filename:join(Dir, "_build/test/logs/*/junit_report.xml"))
    ),
    ok = file:write_file(
        filename:join(Dir, "rebar.config"),
        [config(), ~"{ct_opts, [{group, fast}]}.\n"]
    ),
    {1, Grouped} = proctor(Dir, ["ct"]),
    ?assertNotEqual(nomatch, string:find(Grouped, "cannot split with group in ct_opts")),
    ok = file:write_file(filename:join(Dir, "rebar.config"), [config(), ~"{proctor, #{}}.\n"]),
    {1, Mapped} = proctor(Dir, ["ct"]),
    ?assertNotEqual(nomatch, string:find(Mapped, "proctor entry in rebar.config must be a list")).

ct_expect(Config) ->
    Dir = dir(Config),
    {0, Listing} = proctor(Dir, ["ct", "--plan", "--shard", "1/2"]),
    Digest = digest(Listing),
    ?assertEqual(none, chosen(Listing)),
    ?assertEqual(0, passed(Listing)),
    ?assertNotEqual(nomatch, string:find(Listing, "4 suites in 2 shards")),
    ?assertNotEqual(nomatch, string:find(Listing, "shard 1/2, 2 units")),
    ?assertNotEqual(nomatch, string:find(Listing, "test/a_SUITE, test/c_SUITE")),
    ?assertNotEqual(nomatch, string:find(Listing, "test/b_SUITE, test/d_SUITE")),
    {0, Same} = proctor(Dir, ["ct", "--shard", "2/2", "--expect", binary_to_list(Digest)]),
    {1, Other} = proctor(Dir, ["ct", "--shard", "2/3", "--expect", binary_to_list(Digest)]),
    ?assertEqual(Digest, digest(Same)),
    ?assertEqual(2, passed(Same)),
    ?assertNotEqual(nomatch, string:find(Other, "but --expect says")),
    ?assertEqual(none, chosen(Other)).

ct_failed(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["ct", "--record"]),
    ?assertNotEqual(nomatch, string:find(Output, "Failed 1 tests. Passed 1 tests.")),
    ?assertEqual(nomatch, string:find(Output, "proctor: recorded")),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))).

ct_refused(Config) ->
    Dir = dir(Config),
    Refused = [
        {["--shard", "3/2"], "--shard takes Index/Count"},
        {["--shard", "two"], "--shard takes Index/Count"},
        {["--shard", "1/1025"], "--shard takes Index/Count"},
        {["--spec", "test/all.spec"], "proctor cannot split a test spec"},
        {["--retry"], "proctor does not take --retry"},
        {["--suite", "a_SUITE", "--dir", "test,itest"], "Only a single directory"},
        {["--suite", "test/a\nb_SUITE"], "cannot hold a comma or a control character"},
        {["--suite", "test/a\x{7F}b_SUITE"], "cannot hold a comma or a control character"},
        {["--dir", "."], "the root of an app or of the project"},
        {
            ["--record", "--group", "fast"],
            "does not take --record with --group, --case, --only or --exclude"
        },
        {
            ["--record", "--case", "run"],
            "does not take --record with --group, --case, --only or --exclude"
        }
    ],
    [] = [
        Args
     || {Args, Message} <- Refused, not refused(proctor(Dir, ["ct" | Args]), Message)
    ],
    ok = file:write_file(filename:join(Dir, "proctor.timings"), ~"ct test/a_SUITE soon\n"),
    {1, Broken} = proctor(Dir, ["ct"]),
    ?assertNotEqual(nomatch, string:find(Broken, "Cannot use the timings file proctor.timings")).

ct_spare(Config) ->
    Dir = dir(Config),
    {0, Spare} = proctor(Dir, ["ct", "--shard", "5/5"]),
    {0, Named} = proctor(Dir, ["ct", "--shard", "2/2", "--suite", "test/b_SUITE,test/c_SUITE.erl"]),
    {0, Joined} = proctor(Dir, ["ct", "--dir", "test", "--suite", "d_SUITE"]),
    ?assertNotEqual(nomatch, string:find(Spare, "proctor: shard 5/5 has no suites")),
    ?assertEqual(none, chosen(Spare)),
    ?assertEqual([~"test/c_SUITE"], chosen(Named)),
    ?assertEqual([~"test/d_SUITE"], chosen(Joined)),
    ?assertEqual(1, passed(Joined)).

ct_umbrella(Config) ->
    Dir = dir(Config),
    {0, Output} = proctor(Dir, ["ct", "--record"]),
    {0, First} = proctor(Dir, ["ct", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["ct", "--shard", "2/2"]),
    {0, Plain} = rebar3(Dir, ["ct"]),
    Suites = [
        ~"apps/cart/test/cart_SUITE",
        ~"apps/stock/test/stock_SUITE",
        ~"test/shop_SUITE",
        ~"test/sub/deep_SUITE"
    ],
    ?assertEqual(Suites, chosen(Output)),
    ?assertEqual(4, passed(Plain)),
    ?assertEqual(passed(Plain), passed(Output)),
    ?assertEqual(passed(Plain), passed(First) + passed(Second)),
    ?assertEqual(Suites, lists:sort(chosen(First) ++ chosen(Second))),
    {ok, Timings} = proctor_timings:load(filename:join(Dir, "proctor.timings")),
    ?assertEqual(
        [{ct, unicode:characters_to_list(Suite)} || Suite <- Suites],
        lists:sort(maps:keys(Timings))
    ).

ct_flat(Config) ->
    Dir = dir(Config),
    {0, Output} = proctor(Dir, ["ct"]),
    {0, Plain} = rebar3(Dir, ["ct"]),
    ?assertEqual(
        [~"apps/cart/test/cart_SUITE", ~"apps/stock/test/stock_SUITE", ~"test/shop_SUITE"],
        chosen(Output)
    ),
    ?assertEqual(3, passed(Plain)),
    ?assertEqual(passed(Plain), passed(Output)).

ct_dir(Config) ->
    Dir = dir(Config),
    File = filename:join(Dir, "timings/ct.txt"),
    ok = filelib:ensure_dir(File),
    ok = file:write_file(File, ~"ct test/fast_SUITE 7\n"),
    {0, Output} = proctor(Dir, ["ct", "--record"]),
    ?assertEqual([~"itest/slow_SUITE"], chosen(Output)),
    ?assertEqual(1, passed(Output)),
    ?assertMatch(
        {ok, #{{ct, "itest/slow_SUITE"} := _, {ct, "test/fast_SUITE"} := 7}},
        proctor_timings:load(File)
    ),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))).

ct_dep(Config) ->
    Dir = dir(Config),
    {0, Suites} = proctor(Dir, ["ct", "--shard", "1/1"]),
    {0, Modules} = proctor(Dir, ["eunit", "--shard", "1/1"]),
    ?assertEqual(1, passed(Suites)),
    ?assertEqual(1, passed(Modules)),
    ?assertNot(filelib:is_file(filename:join(Dir, "rebar.lock"))).

ct_nested(Config) ->
    Dir = dir(Config),
    Nested = [~"test/a_SUITE", ~"test/sub/deeper/m_SUITE", ~"test/sub/n_SUITE"],
    Recursive = ~"{extra_src_dirs, [{\"test\", [{recursive, true}]}]}.\n",
    {0, Flat} = proctor(Dir, ["ct"]),
    {0, FlatPlain} = rebar3(Dir, ["ct"]),
    ?assertEqual([~"test/a_SUITE"], chosen(Flat)),
    ?assertEqual(1, passed(FlatPlain)),
    ?assertEqual(passed(FlatPlain), passed(Flat)),
    ok = file:write_file(filename:join(Dir, "rebar.config"), [config(), Recursive]),
    {0, First} = proctor(Dir, ["ct", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["ct", "--shard", "2/2"]),
    {0, Whole} = proctor(Dir, ["ct", "--record"]),
    {0, Plain} = rebar3(Dir, ["ct"]),
    ?assertEqual(Nested, lists:sort(chosen(First) ++ chosen(Second))),
    ?assertEqual(Nested, chosen(Whole)),
    ?assertEqual(3, passed(Plain)),
    ?assertEqual(passed(Plain), passed(First) + passed(Second)),
    ?assertEqual(passed(Plain), passed(Whole)),
    ?assertNotEqual(nomatch, string:find(Whole, "recorded 3 of 3 suites")),
    ok = file:write_file(
        filename:join(Dir, "rebar.config"),
        [config(), Recursive, ~"{ct_opts, [{dir, \"test\"}]}.\n"]
    ),
    {0, Pinned} = proctor(Dir, ["ct"]),
    {0, PinnedPlain} = rebar3(Dir, ["ct"]),
    ?assertEqual(Nested, chosen(Pinned)),
    ?assertEqual(3, passed(PinnedPlain)),
    ?assertEqual(passed(PinnedPlain), passed(Pinned)),
    ok = file:delete(filename:join(Dir, "test/a_SUITE.erl")),
    ok = file:write_file(
        filename:join(Dir, "test/sub/bad_SUITE.erl"), suite("bad_SUITE", "ok = failed")
    ),
    {1, Bad} = proctor(Dir, ["ct"]),
    {1, _} = rebar3(Dir, ["ct"]),
    ?assertEqual(
        [~"test/sub/bad_SUITE", ~"test/sub/deeper/m_SUITE", ~"test/sub/n_SUITE"], chosen(Bad)
    ),
    ok = file:write_file(filename:join(Dir, "rebar.config"), [config(), Recursive]),
    {1, Only} = proctor(Dir, ["ct"]),
    ?assertNotEqual(nomatch, string:find(Only, "Failed 1 tests. Passed 2 tests.")).

ct_unplanned(Config) ->
    Dir = dir(Config),
    ok = blind(
        Dir,
        "lists:suffix(\"_SUITE.erl\", leaf(File))",
        "lists:suffix(\"a_SUITE.erl\", leaf(File))"
    ),
    ok = file:write_file(
        filename:join(Dir, "rebar.config"), [config(), ~"{ct_opts, [{dir, \"test\"}]}.\n"]
    ),
    {1, Pinned} = proctor(Dir, ["ct"]),
    {1, Given} = proctor(Dir, ["ct", "--dir", "test"]),
    ?assertNotEqual(nomatch, string:find(Pinned, "b_SUITE, c_SUITE, d_SUITE")),
    ?assertNotEqual(nomatch, string:find(Given, "b_SUITE, c_SUITE, d_SUITE")),
    ok = file:write_file(filename:join(Dir, "rebar.config"), config()),
    {1, Output} = proctor(Dir, ["ct", "--record"]),
    {0, Named} = proctor(Dir, ["ct", "--suite", "test/a_SUITE"]),
    ?assertEqual([~"test/a_SUITE"], chosen(Output)),
    ?assertEqual(1, passed(Output)),
    ?assertNotEqual(
        nomatch,
        string:find(
            Output, "These suites were built but are in no shard, so their tests did not run"
        )
    ),
    ?assertNotEqual(nomatch, string:find(Output, "b_SUITE, c_SUITE, d_SUITE")),
    ?assertEqual(nomatch, string:find(Output, "proctor: recorded")),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))),
    ?assertEqual(1, passed(Named)).

ct_capped(Config) ->
    Dir = dir(Config),
    File = filename:join(Dir, "proctor.timings"),
    {0, Untimed} = proctor(Dir, ["ct", "--plan", "--shard", "1/4"]),
    ok = file:write_file(
        File, ~"ct test/a_SUITE 90000\nct test/b_SUITE 1000\nct test/c_SUITE 1000\n"
    ),
    {0, Capped} = proctor(Dir, ["ct", "--plan", "--shard", "1/2"]),
    {0, Whole} = proctor(Dir, ["ct", "--plan"]),
    ok = file:write_file(
        File, ~"ct test/a_SUITE 1000\nct test/b_SUITE 1000\nct test/c_SUITE 1000\n"
    ),
    {0, Even} = proctor(Dir, ["ct", "--plan", "--shard", "1/2"]),
    Note = "test/a_SUITE takes 1m 30s and is the longest shard on its own",
    ?assertNotEqual(nomatch, string:find(Capped, Note)),
    ?assertEqual([nomatch, nomatch, nomatch], [
        string:find(Output, "on its own")
     || Output <- [Untimed, Whole, Even]
    ]).

ct_merge(Config) ->
    Dir = dir(Config),
    File = filename:join(Dir, "proctor.timings"),
    Base =
        ~"ct test/a_SUITE 10\nct test/b_SUITE 10\nct test/c_SUITE 10\nct test/d_SUITE 10\nct test/gone_SUITE 5\neunit kept 6\n",
    ok = file:write_file(File, Base),
    {1, None} = proctor(Dir, ["merge"]),
    {1, Missing} = proctor(Dir, ["merge", "missing.timings"]),
    ?assertEqual({ok, Base}, file:read_file(File)),
    {0, _} = proctor(Dir, ["ct", "--shard", "1/2", "--record"]),
    {ok, _} = file:copy(File, filename:join(Dir, "one.timings")),
    ok = file:write_file(File, Base),
    {0, _} = proctor(Dir, ["ct", "--shard", "2/2", "--record"]),
    {ok, _} = file:copy(File, filename:join(Dir, "two.timings")),
    ok = file:write_file(File, Base),
    {0, Merged} = proctor(Dir, ["merge", "one.timings", "two.timings"]),
    {ok, Timings} = proctor_timings:load(File),
    ?assertEqual(
        ["test/a_SUITE", "test/b_SUITE", "test/c_SUITE", "test/d_SUITE"],
        lists:sort(maps:keys(proctor_timings:known(ct, Timings)))
    ),
    ?assert(maps:get({ct, "test/a_SUITE"}, Timings) >= 300),
    ?assertEqual(#{"kept" => 6}, proctor_timings:known(eunit, Timings)),
    ?assertNotEqual(nomatch, string:find(None, "proctor merge takes the timings files")),
    ?assertNotEqual(nomatch, string:find(Missing, "missing or holds no timings")),
    ?assertNotEqual(nomatch, string:find(Merged, "merged 2 files into proctor.timings")).

%% One seed gives one order of suites and of the test cases in each of them,
%% whatever else runs, and the plan does not move with it.
ct_seed(Config) ->
    Dir = dir(Config),
    Suites = [~"test/a_SUITE", ~"test/b_SUITE", ~"test/c_SUITE"],
    {0, Plain} = proctor(Dir, ["ct"]),
    Sorted = trace(Dir),
    {0, Seeded} = proctor(Dir, ["ct", "--seed", "7"]),
    Shuffled = trace(Dir),
    {0, Narrowed} = proctor(Dir, ["ct", "--seed", "7", "--suite", "b_SUITE"]),
    Alone = trace(Dir),
    {0, Picked} = proctor(Dir, ["ct", "--seed", "random", "--suite", "b_SUITE"]),
    ?assertEqual(Suites, chosen(Plain)),
    ?assertEqual(
        lists:append([expected(Suite, in_file) || Suite <- [a_SUITE, b_SUITE, c_SUITE]]), Sorted
    ),
    ?assertEqual([~"test/c_SUITE", ~"test/a_SUITE", ~"test/b_SUITE"], chosen(Seeded)),
    ?assertEqual(
        lists:append([expected(Suite, 7) || Suite <- [c_SUITE, a_SUITE, b_SUITE]]), Shuffled
    ),
    ?assertNotEqual(expected(a_SUITE, in_file), expected(a_SUITE, 7)),
    ?assertEqual(digest(Plain), digest(Seeded)),
    ?assertEqual(passed(Plain), passed(Seeded)),
    ?assertNotEqual(nomatch, string:find(Seeded, "repeat it with --seed 7")),
    ?assertEqual(nomatch, string:find(Plain, "--seed")),
    ?assertEqual(expected(b_SUITE, 7), Alone),
    ?assertEqual(digest(Narrowed), digest(Picked)),
    {match, [<<Seed/binary>>]} = re:run(Picked, "repeat it with --seed (\\d+)", [
        {capture, all_but_first, binary}
    ]),
    ?assertEqual(expected(b_SUITE, binary_to_integer(Seed)), trace(Dir)),
    ok = file:write_file(filename:join(Dir, "test/z_SUITE.erl"), suite("z_SUITE", "ok = failed")),
    {1, Failed} = proctor(Dir, ["ct", "--seed", "7", "--suite", "z_SUITE"]),
    ?assertNotEqual(nomatch, string:find(Failed, "this run failed in the order of --seed 7")),
    ?assert(refused(proctor(Dir, ["ct", "--seed", "soon"]), "--seed takes a whole number")).

%% The seed moves no suite to another shard.
ct_seed_shards(Config) ->
    Dir = dir(Config),
    Shards = [
        {
            proctor(Dir, ["ct", "--shard", Shard]),
            proctor(Dir, ["ct", "--shard", Shard, "--seed", "7"])
        }
     || Shard <- ["1/2", "2/2"]
    ],
    [
        begin
            ?assertEqual(lists:sort(chosen(Plain)), lists:sort(chosen(Seeded))),
            ?assertEqual(digest(Plain), digest(Seeded)),
            ?assertEqual(passed(Plain), passed(Seeded))
        end
     || {{0, Plain}, {0, Seeded}} <- Shards
    ],
    ?assertEqual(2, length([ok || {{0, _}, {0, _}} <- Shards])),
    ?assertEqual(
        [~"test/a_SUITE", ~"test/b_SUITE", ~"test/c_SUITE"],
        lists:sort(lists:append([chosen(Seeded) || {_, {0, Seeded}} <- Shards]))
    ).

%% Tags leave test cases out inside the suites of the shard, and groups with
%% nothing left; the exclude list in rebar.config gives way to --only.
ct_tags(Config) ->
    Dir = dir(Config),
    {0, Default} = proctor(Dir, ["ct"]),
    Plain = lists:sort(trace(Dir)),
    {0, Slow} = proctor(Dir, ["ct", "--only", "slow"]),
    OnlySlow = lists:sort(trace(Dir)),
    {0, Fast} = proctor(Dir, ["ct", "--exclude", "slow"]),
    NotSlow = lists:sort(trace(Dir)),
    {0, Bench} = proctor(Dir, ["ct", "--only", "bench"]),
    OnlyBench = lists:sort(trace(Dir)),
    {0, _} = proctor(Dir, ["ct", "--only", "none, db", "--exclude", "slow"]),
    Db = lists:sort(trace(Dir)),
    {0, Seeded} = proctor(Dir, ["ct", "--exclude", "slow", "--seed", "7"]),
    SeededFast = trace(Dir),
    {0, Spare} = proctor(Dir, ["ct", "--shard", "1/2", "--only", "bench"]),
    {0, Named} = proctor(Dir, ["ct", "--suite", "test/b_SUITE", "--case", "run"]),
    ?assertEqual(
        [
            ~"a_SUITE both",
            ~"a_SUITE db",
            ~"a_SUITE inner_slow",
            ~"a_SUITE lone_db",
            ~"a_SUITE plain",
            ~"a_SUITE slow",
            ~"a_SUITE slow"
        ],
        Plain
    ),
    ?assertEqual(7, passed(Default)),
    ?assertNotEqual(nomatch, string:find(Default, "leaving out test cases tagged bench")),
    ?assertNotEqual(nomatch, string:find(Default, "1 of 7 test cases left out by tag")),
    ?assertEqual(
        [~"a_SUITE both", ~"a_SUITE inner_slow", ~"a_SUITE slow", ~"a_SUITE slow"], OnlySlow
    ),
    ?assertEqual(4, passed(Slow)),
    ?assertNotEqual(nomatch, string:find(Slow, "only test cases tagged slow")),
    ?assertEqual([~"a_SUITE db", ~"a_SUITE lone_db", ~"a_SUITE plain"], NotSlow),
    ?assertEqual(3, passed(Fast)),
    ?assertNotEqual(nomatch, string:find(Fast, "leaving out test cases tagged bench, slow")),
    ?assertEqual([~"b_SUITE run"], OnlyBench),
    ?assertEqual(1, passed(Bench)),
    ?assertEqual(nomatch, string:find(Bench, "leaving out")),
    ?assertEqual([~"a_SUITE db", ~"a_SUITE lone_db"], Db),
    ?assertEqual(NotSlow, lists:sort(SeededFast)),
    ?assertEqual(digest(Default), digest(Seeded)),
    ?assertEqual(digest(Default), digest(Slow)),
    ?assertEqual([~"test/a_SUITE"], chosen(Spare)),
    ?assertNotEqual(nomatch, string:find(Spare, "no test case in this shard has the tags")),
    ?assertEqual(1, passed(Named)),
    ?assertEqual(nomatch, string:find(Named, "left out by tag")),
    ?assert(
        refused(proctor(Dir, ["ct", "--record", "--only", "slow"]), "does not take --record")
    ),
    {0, Recorded} = proctor(Dir, ["ct", "--record"]),
    ?assertNotEqual(nomatch, string:find(Recorded, "recorded 2 of 2 suites")),
    ok = write(Dir, #{"proctor.timings" => ~"ct test/a_SUITE 10\nct test/b_SUITE 348\n"}),
    {0, Kept} = proctor(Dir, ["ct", "--record"]),
    ?assertNotEqual(nomatch, string:find(Kept, "recorded 1 of 2 suites")),
    ?assertNotEqual(
        nomatch, string:find(content(filename:join(Dir, "proctor.timings")), "ct test/b_SUITE 348")
    ),
    {1, Misspelt} = proctor(Dir, ["ct", "--only", "slwo"]),
    ?assertNotEqual(
        nomatch, string:find(Misspelt, "No test case or module has the tags in --only (slwo)")
    ),
    ?assert(refused(proctor(Dir, ["ct", "--only", "slow", "--exclude", "slow"]), "both name slow")),
    ?assert(
        refused(
            proctor(Dir, ["ct", "--case", "plain", "--exclude", "slow"]),
            "does not take --group or --case"
        )
    ),
    ?assert(
        refused(
            proctor(Dir, ["ct", "--suite", "test/a_SUITE", "--group", "g", "--only", "slow"]),
            "does not take --group or --case"
        )
    ),
    ok = write(Dir, #{
        "rebar.config" => [
            config(), ~"{ct_opts, [{ct_hooks, [{proctor_cth, #{file => \"own\"}}]}]}.\n"
        ]
    }),
    ?assert(refused(proctor(Dir, ["ct", "--seed", "7"]), "adds proctor_cth itself")),
    {0, _} = proctor(Dir, ["ct"]),
    ok = write(Dir, #{"rebar.config" => [config(), ~"{proctor, [{exclude, [bench, bench]}]}.\n"]}),
    {0, Twice} = proctor(Dir, ["ct", "--only", "bench"]),
    ?assertEqual(1, passed(Twice)),
    ok = write(Dir, #{"rebar.config" => [config(), ~"{proctor, [{exclude, [\"bench\"]}]}.\n"]}),
    ?assert(refused(proctor(Dir, ["ct"]), "with atoms for tags")).

eunit_tags(Config) ->
    Dir = dir(Config),
    {0, Default} = proctor(Dir, ["eunit"]),
    {0, Bench} = proctor(Dir, ["eunit", "--only", "bench"]),
    {0, Fast} = proctor(Dir, ["eunit", "--exclude", "slow"]),
    {0, Untagged} = proctor(Dir, ["eunit", "--module", "cart,price_tests", "--exclude", "slow"]),
    {1, Unmatched} = proctor(Dir, ["eunit", "--module", "cart,price_tests", "--only", "nothing"]),
    {1, Malformed} = proctor(Dir, ["eunit", "--only", "nothing"]),
    {0, Sharded} = proctor(Dir, ["eunit", "--only", "nothing", "--shard", "1/2"]),
    {1, Recorded} = proctor(Dir, ["eunit", "--record", "--exclude", "slow"]),
    {0, Paired} = proctor(Dir, ["eunit", "--only", "fast"]),
    {0, Source} = proctor(Dir, ["eunit", "--exclude", "db"]),
    {0, Listed} = proctor(Dir, ["eunit", "--plan", "--only", "nothing"]),
    ?assertEqual([~"cart", ~"loose"], chosen(Paired)),
    ?assertEqual([~"loose"], chosen(Source)),
    ?assertEqual(nomatch, string:find(Listed, "left out by tag")),
    ?assertNotEqual(nomatch, string:find(Default, "1 of 4 modules left out by tag: bench_tests")),
    ?assertEqual([~"cart", ~"loose", ~"price_tests"], chosen(Default)),
    ?assertNotEqual(nomatch, string:find(Default, "1 of 4 modules left out by tag")),
    ?assertEqual(4, passed(Default)),
    ?assertEqual([~"bench_tests", ~"loose"], chosen(Bench)),
    ?assertEqual(2, passed(Bench)),
    ?assertEqual([~"cart", ~"loose"], chosen(Fast)),
    ?assertEqual(3, passed(Fast)),
    ?assertEqual([~"cart"], chosen(Untagged)),
    ?assertNotEqual(nomatch, string:find(Malformed, "has the tags in --only (nothing)")),
    ?assertNotEqual(
        nomatch, string:find(Sharded, "no module in this shard has the tags in --only")
    ),
    ?assertNotEqual(
        nomatch, string:find(Unmatched, "No test case or module has the tags in --only (nothing)")
    ),
    ?assertNotEqual(
        nomatch, string:find(Recorded, "does not take --record with --only or --exclude")
    ).

ct_retries(Config) ->
    Dir = dir(Config),
    {0, Output} = proctor(Dir, ["ct", "--retries", "2", "--record"]),
    ?assertNotEqual(nomatch, string:find(Output, "running 2 failed test cases again")),
    ?assertNotEqual(nomatch, string:find(Output, "They are flaky")),
    ?assertNotEqual(nomatch, string:find(Output, "no timings recorded")),
    ?assertEqual(
        ~"flaky_SUITE:outer/inner:deep\nflaky_SUITE:run\n",
        content(filename:join(Dir, "_build/test/proctor/ct.flaky"))
    ),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))),
    {0, Again} = proctor(Dir, ["ct", "--retries", "2"]),
    ?assertEqual(nomatch, string:find(Again, "again")),
    ?assertNot(filelib:is_file(filename:join(Dir, "_build/test/proctor/ct.flaky"))),
    {1, Plain} = proctor(Dir, ["ct", "--retries", "11"]),
    ?assertNotEqual(nomatch, string:find(Plain, "--retries takes a whole number from 0 to 10")).

ct_retries_failed(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["ct", "--retries", "2"]),
    ?assertEqual(1, count(Output, "running 2 failed test cases again")),
    ?assertEqual(1, count(Output, "running 1 failed test case again: flaky_SUITE:run")),
    ?assertNotEqual(
        nomatch, string:find(Output, "They are flaky:\n  flaky_SUITE:outer/inner:deep")
    ),
    ?assertEqual(
        ~"flaky_SUITE:outer/inner:deep\n",
        content(filename:join(Dir, "_build/test/proctor/ct.flaky"))
    ),
    {1, Once} = proctor(Dir, ["ct"]),
    ?assertEqual(nomatch, string:find(Once, "again")).

eunit_retries(Config) ->
    Dir = dir(Config),
    {0, Output} = proctor(Dir, ["eunit", "--retries", "1", "--record"]),
    ?assertNotEqual(nomatch, string:find(Output, "running 2 failed tests again")),
    ?assertNotEqual(nomatch, string:find(Output, "no timings recorded")),
    ?assertEqual(
        ~"cart:cart_tests:flaky_test/0\nstock:setup (cancelled)\n",
        content(filename:join(Dir, "_build/test/proctor/eunit.flaky"))
    ),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))).

eunit_retries_failed(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["eunit", "--retries", "3"]),
    ?assertEqual(1, count(Output, "running 3 failed tests again")),
    ?assertEqual(2, count(Output, "running 1 failed test again: cart:cart_tests:broken_test/0")),
    ?assertNotEqual(
        nomatch, string:find(Output, "They are flaky:\n  cart:cart_tests:flaky_test/0")
    ).

%% A failed test the quarantine holds is named and does not fail the run,
%% after a retry or without one. Any other failure still does.
ct_quarantine(Config) ->
    Dir = dir(Config),
    Report = filename:join(Dir, "_build/test/proctor/ct.quarantined"),
    ok = quarantine(Dir, ["flaky_SUITE:run"]),
    {0, Output} = proctor(Dir, ["ct", "--retries", "1", "--record"]),
    ?assertNotEqual(
        nomatch,
        string:find(
            Output, "1 test failed and is quarantined, so the run passes:\n  flaky_SUITE:run"
        )
    ),
    ?assertNotEqual(
        nomatch, string:find(Output, "They are flaky:\n  flaky_SUITE:outer/inner:deep")
    ),
    ?assertNotEqual(nomatch, string:find(Output, "no timings recorded")),
    ?assertEqual(~"flaky_SUITE:run\n", content(Report)),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))),
    ok = quarantine(Dir, ["flaky_SUITE:outer"]),
    {1, Outer} = proctor(Dir, ["ct"]),
    ?assertEqual(nomatch, string:find(Outer, "so the run passes")),
    ?assertNot(filelib:is_file(Report)),
    ok = quarantine(Dir, ["flaky_SUITE"]),
    {0, Whole} = proctor(Dir, ["ct"]),
    ?assertNotEqual(nomatch, string:find(Whole, "quarantined, run but not failing the run")),
    ?assertEqual(~"flaky_SUITE:run\n", content(Report)),
    ok = quarantine(Dir, [run]),
    ?assert(refused(proctor(Dir, ["ct"]), "strings for quarantined tests")).

eunit_quarantine(Config) ->
    Dir = dir(Config),
    Report = filename:join(Dir, "_build/test/proctor/eunit.quarantined"),
    ok = quarantine(Dir, ["cart_tests:broken_test/0"]),
    {0, Output} = proctor(Dir, ["eunit", "--retries", "1"]),
    ?assertNotEqual(
        nomatch,
        string:find(
            Output,
            "1 test failed and is quarantined, so the run passes:\n  cart:cart_tests:broken_test/0"
        )
    ),
    ?assertNotEqual(nomatch, string:find(Output, "They are flaky")),
    ?assertEqual(~"cart:cart_tests:broken_test/0\n", content(Report)),
    {0, Plain} = proctor(Dir, ["eunit"]),
    ?assertNotEqual(nomatch, string:find(Plain, "so the run passes")),
    ok = quarantine(Dir, ["cart:cart_tests:total_test/0"]),
    {1, Other} = proctor(Dir, ["eunit"]),
    ?assertEqual(nomatch, string:find(Other, "so the run passes")),
    ?assertNot(filelib:is_file(Report)),
    ok = quarantine(Dir, ["cart"]),
    {0, _} = proctor(Dir, ["eunit"]).

quarantine(Dir, Entries) ->
    write(Dir, #{
        "rebar.config" => [config(), io_lib:format("{proctor, [{quarantine, ~0p}]}.~n", [Entries])]
    }).

%% A test that passed the first time and fails on a retry fails the run.
eunit_retries_late(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["eunit", "--retries", "2"]),
    ?assertNotEqual(
        nomatch, string:find(Output, "running 1 failed test again: cart:cart_tests:early_test/0")
    ),
    ?assertNotEqual(
        nomatch,
        string:find(
            Output,
            "passed the first time and failed when run again, so the run fails: cart:cart_tests:late_test/0"
        )
    ),
    ?assertEqual(
        ~"cart:cart_tests:early_test/0\n",
        content(filename:join(Dir, "_build/test/proctor/eunit.flaky"))
    ).

%% A failed test the rerun no longer makes was not seen to run again.
eunit_retries_unseen(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["eunit", "--retries", "1"]),
    ?assertNotEqual(nomatch, string:find(Output, "were not seen to run again")),
    ?assertEqual(nomatch, string:find(Output, "They are flaky")).

%% A failed test case that skips itself on the retry did not pass.
ct_retries_skipped(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["ct", "--retries", "1"]),
    ?assertNotEqual(nomatch, string:find(Output, "so the run fails: flaky_SUITE:run")),
    ?assertNot(filelib:is_file(filename:join(Dir, "_build/test/proctor/ct.flaky"))).

%% A rerun that skips the failed case in init_per_testcase passes without
%% running it.
ct_retries_unrun(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["ct", "--retries", "1"]),
    ?assertNotEqual(nomatch, string:find(Output, "so the run fails: flaky_SUITE:run")),
    ?assertNot(filelib:is_file(filename:join(Dir, "_build/test/proctor/ct.flaky"))).

ct_retries_logdir(Config) ->
    Dir = dir(Config),
    {0, Output} = proctor(Dir, ["ct", "--retries", "1", "--logdir", "elsewhere"]),
    ?assertNotEqual(nomatch, string:find(Output, "running 1 failed test case again: a_SUITE:run")),
    ?assert(filelib:is_dir(filename:join(Dir, "elsewhere"))).

%% The retry runs one module; the coverage of the others stays.
eunit_retries_cover(Config) ->
    Dir = dir(Config),
    {0, Output} = proctor(Dir, ["eunit", "--retries", "1", "--cover"]),
    ?assertNotEqual(nomatch, string:find(Output, "running 1 failed test again")),
    {0, Report} = rebar3(Dir, ["cover", "--verbose"]),
    [
        ?assertMatch({match, _}, re:run(Report, [Module, "\\s*\\|\\s*100%"]), Module)
     || Module <- ["cart", "stock"]
    ].

%% A test the fun of another module makes runs under the module that lists
%% it, so that is the module that runs again.
eunit_retries_helper(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["eunit", "--retries", "1"]),
    ?assertNotEqual(
        nomatch, string:find(Output, "running 1 failed test again: real_tests:checks:broken/0")
    ),
    ?assertEqual(nomatch, string:find(Output, "flaky")).

%% Common Test skips a suite whose requirement is missing before rebar3's
%% retry hook sees it, so the spec names fewer test cases than failed.
ct_retries_unnamed(Config) ->
    Dir = dir(Config),
    {1, Output} = proctor(Dir, ["ct", "--retries", "1"]),
    ?assertNotEqual(
        nomatch, string:find(Output, "counted 2 failed or skipped test cases and named 1")
    ),
    ?assertEqual(nomatch, string:find(Output, "running 1 failed")),
    ?assertNot(filelib:is_file(filename:join(Dir, "_build/test/proctor/ct.flaky"))).

eunit_seed(Config) ->
    Dir = dir(Config),
    Units = [~"a", ~"b", ~"c", ~"cart", ~"d"],
    {0, Plain} = proctor(Dir, ["eunit"]),
    Sorted = trace(Dir),
    {0, Seeded} = proctor(Dir, ["eunit", "--seed", "7"]),
    Shuffled = trace(Dir),
    Order = [
        list_to_binary(Unit)
     || Unit <- proctor_order:shuffle([binary_to_list(Unit) || Unit <- Units], 7, eunit)
    ],
    ?assertEqual(Units, chosen(Plain)),
    ?assertEqual([~"a_tests", ~"b_tests", ~"c_tests", ~"d_tests"], Sorted),
    ?assertEqual(Order, chosen(Seeded)),
    ?assertEqual([<<Unit/binary, "_tests">> || Unit <- Order, Unit =/= ~"cart"], Shuffled),
    ?assertNotEqual(Sorted, Shuffled),
    ?assertEqual(digest(Plain), digest(Seeded)),
    ?assertEqual(passed(Plain), passed(Seeded)),
    ?assertNotEqual(nomatch, string:find(Seeded, "repeat it with --seed 7")),
    ?assert(refused(proctor(Dir, ["eunit", "--seed", "-1"]), "--seed takes a whole number")).

eunit_cover(Config) ->
    Dir = dir(Config),
    {0, First} = proctor(Dir, ["eunit", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["eunit", "--shard", "2/2"]),
    {0, Plain} = rebar3(Dir, ["eunit"]),
    ?assertEqual([~"cart", ~"stock", ~"price_tests"], chosen(First)),
    ?assertEqual([~"helper", ~"shop_SUITE"], chosen(Second)),
    ?assertEqual(digest(First), digest(Second)),
    ?assertEqual(5, passed(Plain)),
    ?assertEqual(passed(Plain), passed(First) + passed(Second)),
    Timings = ~"eunit cart 9000\neunit stock 3000\n",
    ok = file:write_file(filename:join(Dir, "proctor.timings"), Timings),
    {0, Heavy} = proctor(Dir, ["eunit", "--shard", "2/2"]),
    {0, Named} = proctor(Dir, ["eunit", "--shard", "1/2", "--module", "price_tests,cart"]),
    {0, Paired} = proctor(Dir, ["eunit", "--shard", "1/2", "--module", "cart_tests,cart"]),
    ?assertEqual([~"helper", ~"price_tests", ~"shop_SUITE"], chosen(Heavy)),
    ?assertEqual([~"cart"], chosen(Named)),
    ?assertEqual(2, passed(Named)),
    ?assertEqual([~"cart"], chosen(Paired)),
    ?assertEqual(2, passed(Paired)).

eunit_parity(Config) ->
    Dir = dir(Config),
    ok = file:make_symlink("../shared/linked.erl", filename:join(Dir, "src/linked.erl")),
    ok = file:make_symlink("../shared/vendor", filename:join(Dir, "src/vendor")),
    {0, First} = proctor(Dir, ["eunit", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["eunit", "--shard", "2/2"]),
    {0, Plain} = rebar3(Dir, ["eunit"]),
    ?assertEqual(
        [~"cart", ~"deep_tests", ~"gram", ~"linked", ~"mixed_SUITE", ~"vendored"],
        lists:sort(chosen(First) ++ chosen(Second))
    ),
    ?assertEqual(digest(First), digest(Second)),
    ?assertEqual(7, passed(Plain)),
    ?assertEqual(passed(Plain), passed(First) + passed(Second)).

eunit_paired(Config) ->
    Dir = dir(Config),
    {0, First} = proctor(Dir, ["eunit", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["eunit", "--shard", "2/2"]),
    {0, Plain} = rebar3(Dir, ["eunit"]),
    {0, Named} = proctor(Dir, ["eunit", "--module", "api_tests,api_tests_tests,cart_tests,cart"]),
    ?assertEqual(
        [~"api_tests", ~"api_tests_tests", ~"cart"], lists:sort(chosen(First) ++ chosen(Second))
    ),
    ?assertEqual(4, passed(Plain)),
    ?assertEqual(passed(Plain), passed(First) + passed(Second)),
    ?assertEqual([~"api_tests", ~"api_tests_tests", ~"cart"], chosen(Named)),
    ?assertEqual(passed(Plain), passed(Named)),
    ok = file:write_file(
        filename:join(Dir, "test/api_tests_tests.erl"),
        tests("api_tests_tests", ["bad_test() -> ?assertEqual(1, 2)."])
    ),
    {1, _} = rebar3(Dir, ["eunit"]),
    {1, Failed} = proctor(Dir, ["eunit"]),
    ?assertNotEqual(nomatch, string:find(Failed, "1 failures")).

eunit_twice(Config) ->
    Dir = dir(Config),
    {0, Plain} = rebar3(Dir, ["eunit"]),
    {0, Whole} = proctor(Dir, ["eunit"]),
    {0, First} = proctor(Dir, ["eunit", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["eunit", "--shard", "2/2"]),
    {1, _} = rebar3(Dir, ["eunit", "--module", "apex_tests,store"]),
    ?assertEqual(
        [~"cart", ~"store", ~"store_tests", ~"apex_tests", ~"helper", ~"helper_tests"],
        chosen(Whole)
    ),
    ?assertEqual(9, passed(Plain)),
    ?assertEqual(passed(Plain), passed(Whole)),
    ?assertEqual(passed(Plain), passed(First) + passed(Second)).

eunit_times(Config) ->
    Dir = dir(Config),
    {0, Modules} = proctor(Dir, ["eunit", "--times"]),
    {0, Suites} = proctor(Dir, ["ct", "--times"]),
    {0, Listing} = proctor(Dir, ["eunit", "--times", "--plan"]),
    ok = file:write_file(
        filename:join(Dir, "test/price_tests.erl"),
        tests("price_tests", ["bad_test() -> ?assertEqual(1, 2)."])
    ),
    {1, Failed} = proctor(Dir, ["eunit", "--times"]),
    Header = "5 modules ran for \\d+\\.\\ds, \\d+\\.\\ds of it outside the tests",
    Row = "\\ds +\\d+\\.\\ds +\\d+\\.\\ds +2  ",
    ?assertMatch({match, _}, re:run(Modules, Header)),
    ?assertMatch({match, _}, re:run(Modules, Row ++ "cart\\n")),
    ?assertMatch({match, _}, re:run(Modules, Row ++ "stock\\n")),
    ?assertMatch({match, _}, re:run(Suites, "1 suites ran for")),
    ?assertMatch({match, _}, re:run(Suites, " +1  shop_SUITE\\n")),
    ?assertEqual(nomatch, re:run(Listing, "ran for")),
    ?assertMatch({match, _}, re:run(Failed, Header)),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))).

eunit_record(Config) ->
    Dir = dir(Config),
    File = filename:join(Dir, "proctor.timings"),
    ok = file:write_file(File, ~"ct test/kept_SUITE 5\neunit gone 6\n"),
    {0, Output} = proctor(Dir, ["eunit", "--record", "--profile"]),
    ?assertNotEqual(nomatch, string:find(Output, "recorded 5 of 5 modules in proctor.timings")),
    ?assertNotEqual(nomatch, string:find(Output, "slowest tests")),
    ?assertEqual(5, passed(Output)),
    {ok, Timings} = proctor_timings:load(File),
    ?assertEqual(
        [
            {ct, "test/kept_SUITE"},
            {eunit, "cart"},
            {eunit, "helper"},
            {eunit, "price_tests"},
            {eunit, "shop_SUITE"},
            {eunit, "stock"}
        ],
        lists:sort(maps:keys(Timings))
    ),
    ?assert(maps:get({eunit, "cart"}, Timings) >= 500),
    ?assert(maps:get({eunit, "stock"}, Timings) >= 200),
    ?assert(maps:get({eunit, "price_tests"}, Timings) >= 100),
    {0, Named} = proctor(Dir, ["eunit", "--record", "--module", "price_tests"]),
    ?assertNotEqual(nomatch, string:find(Named, "recorded 1 of 1 modules")),
    {ok, Kept} = proctor_timings:load(File),
    ?assertEqual(lists:sort(maps:keys(Timings)), lists:sort(maps:keys(Kept))).

doctest_passed(Config) ->
    case proctor_doctest:available() of
        false ->
            {skip, "ct_doctest needs OTP 29"};
        true ->
            {0, Output} = proctor(dir(Config), ["doctest"]),
            ?assertNotEqual(
                nomatch,
                string:find(
                    Output,
                    "doc examples: 2 passed (2 blocks), 1 without examples, 0 failed"
                )
            )
    end.

%% ex_doc extras are often binaries, which filename:extension/1 answers
%% with a binary.
doctest_extras(Config) ->
    case proctor_doctest:available() of
        false ->
            {skip, "ct_doctest needs OTP 29"};
        true ->
            Dir = dir(Config),
            ok = write(Dir, #{
                "rebar.config" => [config(), ~"{ex_doc, [{extras, [<<\"README.md\">>]}]}.\n"],
                "README.md" => readme("5")
            }),
            {1, Output} = proctor(Dir, ["doctest"]),
            ?assertNotEqual(nomatch, string:find(Output, "doc examples failed: README.md"))
    end.

doctest_failed(Config) ->
    case proctor_doctest:available() of
        false ->
            {skip, "ct_doctest needs OTP 29"};
        true ->
            Dir = dir(Config),
            ok = write(Dir, #{"README.md" => readme("5")}),
            {1, Output} = proctor(Dir, ["doctest"]),
            ?assertNotEqual(nomatch, string:find(Output, "doc examples failed: README.md")),
            ?assertNotEqual(nomatch, string:find(Output, "1 failed"))
    end.

%% A global plugin is set up before rebar3 adds its own ct and eunit
%% providers, so proctor cannot take their options from the state then.
doctest_global(Config) ->
    case proctor_doctest:available() of
        false ->
            {skip, "ct_doctest needs OTP 29"};
        true ->
            Dir = dir(Config),
            Repo = filename:join(private(Config), "doctest_global_proctor"),
            ok = file:rename(filename:join(Dir, "_checkouts/proctor"), Repo),
            [{0, _} = git(Repo, Args) || Args <- [["init", "-q", "-b", "main"], ["add", "."]]],
            {0, _} = git(Repo, [
                "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "p"
            ]),
            Global = filename:join(Dir, "global"),
            ok = write(Global, #{
                ".config/rebar3/rebar.config" => io_lib:format(
                    "{plugins, [{proctor, {git, \"file://~ts\", {branch, \"main\"}}}]}.~n", [Repo]
                )
            }),
            ok = write(Dir, #{"rebar.config" => ~"{erl_opts, [debug_info]}.\n{deps, []}.\n"}),
            Env = [
                {"REBAR_GLOBAL_CONFIG_DIR", Global},
                {"REBAR_CACHE_DIR", filename:join(Dir, "cache")}
            ],
            {0, Output} = rebar3(Dir, ["proctor", "doctest"], Env),
            ?assertNotEqual(nomatch, string:find(Output, "2 passed (2 blocks)"))
    end.

eunit_failed(Config) ->
    Dir = dir(Config),
    ok = file:write_file(
        filename:join(Dir, "test/bad_tests.erl"),
        tests("bad_tests", ["bad_test() -> ?assertEqual(1, 2)."])
    ),
    {1, Output} = proctor(Dir, ["eunit", "--record"]),
    ?assertNotEqual(nomatch, string:find(Output, "1 failures")),
    ?assertEqual(nomatch, string:find(Output, "proctor: recorded")),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))).

eunit_unplanned(Config) ->
    Dir = dir(Config),
    ok = blind(Dir, "[\".erl\", \".yrl\", \".xrl\"]", "[\".yrl\", \".xrl\"]"),
    {1, Output} = proctor(Dir, ["eunit", "--record"]),
    {0, Named} = proctor(Dir, ["eunit", "--module", "price_tests"]),
    ?assertEqual([~"cart_tests", ~"helper", ~"price_tests", ~"shop_SUITE"], chosen(Output)),
    ?assertNotEqual(
        nomatch,
        string:find(
            Output, "These modules were built but are in no shard, so their tests did not run"
        )
    ),
    ?assertNotEqual(nomatch, string:find(Output, "cart, stock")),
    ?assertEqual(nomatch, string:find(Output, "proctor: recorded")),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))),
    ?assertEqual(1, passed(Named)).

eunit_refused(Config) ->
    Dir = dir(Config),
    {1, App} = proctor(Dir, ["eunit", "--app", "shop"]),
    {1, Shard} = proctor(Dir, ["eunit", "--shard", "0/2"]),
    ?assertNotEqual(nomatch, string:find(App, "does not take --app")),
    ?assertNotEqual(nomatch, string:find(Shard, "--shard takes Index/Count")),
    ok = file:write_file(
        filename:join(Dir, "rebar.config"),
        [config(), ~"{eunit_tests, [{module, cart}]}.\n"]
    ),
    {1, Configured} = proctor(Dir, ["eunit"]),
    ?assertNotEqual(nomatch, string:find(Configured, "cannot split the eunit_tests")).

refused({1, Output}, Message) ->
    string:find(Output, Message) =/= nomatch andalso chosen(Output) =:= none;
refused(_, _Message) ->
    false.

-spec private([{atom(), dynamic()}]) -> file:filename().
private([{priv_dir, Dir} | _]) -> Dir;
private([_ | Config]) -> private(Config).

-spec dir([{atom(), dynamic()}]) -> file:filename().
dir([{dir, Dir} | _]) -> Dir;
dir([_ | Config]) -> dir(Config).

project(Case) when Case =:= ct_seed; Case =:= ct_seed_shards ->
    (base())#{
        "test/a_SUITE.erl" => tracing("a_SUITE"),
        "test/b_SUITE.erl" => tracing("b_SUITE"),
        "test/c_SUITE.erl" => tracing("c_SUITE")
    };
project(ct_tags) ->
    (base())#{
        "rebar.config" => [config(), ~"{proctor, [{exclude, [bench]}]}.\n"],
        "test/a_SUITE.erl" => tagged(
            "a_SUITE",
            "",
            "[plain, slow, db, both, {group, g, [], [{h, []}]}, {group, k}]",
            "[{g, [], [inner_slow, {group, h}]}, {h, [], [lone_db]}, {k, [sequence], [slow]}]",
            [
                {plain, ""},
                {slow, "slow"},
                {db, "db"},
                {both, "slow, db"},
                {inner_slow, "slow"},
                {lone_db, "db"}
            ]
        ),
        "test/b_SUITE.erl" => tagged("b_SUITE", "bench", "[run]", "[]", [{run, ""}])
    };
project(eunit_tags) ->
    (base())#{
        "rebar.config" => [config(), ~"{proctor, [{exclude, [bench]}]}.\n"],
        "src/cart.erl" =>
            ~"-module(cart).\n-tags([db]).\n-export([total/1]).\ntotal(X) -> X * 2.\n",
        "test/cart_tests.erl" => [
            ~"-module(cart_tests).\n-tags([fast]).\n-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"total_test() -> ?assertEqual(4, cart:total(2)).\nnone_test() -> ok.\n"
        ],
        "test/bench_tests.erl" => [
            ~"-module(bench_tests).\n-tags(bench).\n-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"run_test() -> ok.\n"
        ],
        "test/price_tests.erl" => [
            ~"-module(price_tests).\n-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"-tags([slow, db]).\nonly_test() -> ok.\n"
        ],
        "test/loose.erl" => [
            ~"-module(loose).\n-tags([1]).\n-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"odd_test() -> ok.\n"
        ]
    };
project(eunit_seed) ->
    Names = ["a", "b", "c", "d"],
    Noted = "noted_test() -> " ++ note("atom_to_binary(?MODULE)"),
    Sources = #{"src/" ++ Name ++ ".erl" => module(Name, "total(X) -> X.") || Name <- Names},
    Tests =
        #{
            "test/" ++ Name ++ "_tests.erl" => tests(Name ++ "_tests", [Noted])
         || Name <- Names
        },
    maps:merge(base(), maps:merge(Sources, Tests));
project(Case) when Case =:= ct_retries; Case =:= ct_retries_failed; Case =:= ct_quarantine ->
    Run =
        case Case of
            ct_retries -> once("run");
            _ -> "ok = broken"
        end,
    (base())#{
        "test/a_SUITE.erl" => suite("a_SUITE", "ok"),
        "test/flaky_SUITE.erl" => [
            ~"-module(flaky_SUITE).\n-compile([export_all, nowarn_export_all]).\n",
            ~"all() -> [run, {group, outer}].\n",
            ~"groups() -> [{outer, [], [{group, inner}]}, {inner, [], [deep, fine]}].\n",
            io_lib:format("run(_Config) -> ~ts.\ndeep(_Config) -> ~ts.\nfine(_Config) -> ok.\n", [
                Run, once("deep")
            ])
        ]
    };
project(eunit_retries_late) ->
    Count =
        "begin F = filename:join(hd(string:split(code:which(?MODULE), \"/_build/\", trailing)), "
        "\"late.count\"), N = case file:read_file(F) of {ok, B} -> binary_to_integer(B); _ -> 0 end, "
        "ok = file:write_file(F, integer_to_binary(N + 1)), N + 1 end",
    (base())#{
        "test/cart_tests.erl" => tests("cart_tests", [
            io_lib:format("early_test() -> ~ts.", [once("early")]),
            io_lib:format("late_test() -> true = 2 =/= ~ts.", [Count])
        ])
    };
project(eunit_retries_unseen) ->
    (base())#{
        "test/cart_tests.erl" => tests("cart_tests", [
            "fine_test() -> ok.",
            "gone_test_() -> "
            "Mark = filename:join(hd(string:split(code:which(?MODULE), \"/_build/\", trailing)), "
            "\"gone.mark\"), case filelib:is_file(Mark) of true -> []; "
            "false -> [?_test(begin ok = file:write_file(Mark, <<>>), error(first_run) end)] end."
        ])
    };
project(ct_retries_skipped) ->
    (base())#{
        "test/flaky_SUITE.erl" => [
            ~"-module(flaky_SUITE).\n-export([all/0, run/1]).\nall() -> [run].\n",
            io_lib:format(
                "run(_Config) -> try ~ts, {skip, later} catch error:first_run -> error(first) end.\n",
                [once("run")]
            )
        ]
    };
project(ct_retries_unrun) ->
    Mark =
        "filename:join(hd(string:split(code:which(?MODULE), \"/_build/\", trailing)), \"run.mark\")",
    (base())#{
        "test/flaky_SUITE.erl" => [
            ~"-module(flaky_SUITE).\n-export([all/0, run/1, init_per_testcase/2, end_per_testcase/2]).\n",
            ~"all() -> [run].\nend_per_testcase(_, _) -> ok.\n",
            io_lib:format(
                "init_per_testcase(run, C) -> case filelib:is_file(~ts) of true -> {skip, later}; false -> C end.\n",
                [Mark]
            ),
            io_lib:format("run(_Config) -> ~ts.\n", [once("run")])
        ]
    };
project(ct_retries_logdir) ->
    (base())#{"test/a_SUITE.erl" => suite("a_SUITE", once("run"))};
project(eunit_retries_cover) ->
    (base())#{
        "src/stock.erl" => module("stock", "total(X) -> X + 1."),
        "test/cart_tests.erl" => tests("cart_tests", [
            "total_test() -> ?assertEqual(4, cart:total(2))."
        ]),
        "test/stock_tests.erl" => tests("stock_tests", [
            io_lib:format("total_test() -> ~ts, ?assertEqual(2, stock:total(1)).", [once("stock")])
        ])
    };
project(eunit_retries_helper) ->
    (base())#{
        "test/checks.erl" => ~"-module(checks).\n-export([broken/0]).\nbroken() -> 1 = 2.\n",
        "test/real_tests.erl" =>
            ~"-module(real_tests).\n-export([all_test_/0]).\nall_test_() -> [fun checks:broken/0].\n"
    };
project(ct_retries_unnamed) ->
    (base())#{
        "test/a_SUITE.erl" => suite("a_SUITE", once("run")),
        "test/b_SUITE.erl" => [
            ~"-module(b_SUITE).\n-export([suite/0, all/0, run/1]).\n",
            ~"suite() -> [{require, missing_key}].\nall() -> [run].\nrun(_Config) -> ok.\n"
        ]
    };
project(Case) when
    Case =:= eunit_retries; Case =:= eunit_retries_failed; Case =:= eunit_quarantine
->
    Broken =
        case Case of
            eunit_retries -> [];
            _ -> ["broken_test() -> ?assertEqual(1, 2)."]
        end,
    (base())#{
        "src/stock.erl" => [
            module("stock", "total(X) -> X + 1."),
            ~"-include_lib(\"eunit/include/eunit.hrl\").\n",
            io_lib:format("setup_test_() -> {setup, fun() -> ~ts end, fun(_) -> ok end, ", [
                once("setup")
            ]),
            ~"[?_assertEqual(2, total(1))]}.\n"
        ],
        "test/cart_tests.erl" =>
            tests("cart_tests", [
                "total_test() -> ?assertEqual(4, cart:total(2)).",
                io_lib:format("flaky_test() -> ~ts.", [once("flaky")])
                | Broken
            ])
    };
project(Case) when
    Case =:= doctest_passed;
    Case =:= doctest_failed;
    Case =:= doctest_global;
    Case =:= doctest_extras
->
    (base())#{
        "src/cart.erl" => [
            ~"-module(cart).\n-export([total/1]).\n",
            ~""""
            -doc """
            Doubles.

            ```
            1> cart:total(2).
            4
            ```
            """.
            """",
            ~"\ntotal(X) -> X * 2.\n"
        ],
        "src/plain.erl" => ~"-module(plain).\n-export([one/0]).\none() -> 1.\n",
        "README.md" => readme("2")
    };
project(ct_skipped) ->
    (base())#{
        "test/a_SUITE.erl" => suite("a_SUITE", "ok"),
        "test/off_SUITE.erl" => [
            ~"-module(off_SUITE).\n-export([all/0, init_per_suite/1, end_per_suite/1, run/1]).\n",
            ~"all() -> [run].\ninit_per_suite(_Config) -> {skip, off}.\n",
            ~"end_per_suite(_Config) -> ok.\nrun(_Config) -> ok.\n"
        ]
    };
project(ct_failed) ->
    (base())#{
        "test/a_SUITE.erl" => suite("a_SUITE", "ok"),
        "test/b_SUITE.erl" => suite("b_SUITE", "ok = failed")
    };
project(ct_flat) ->
    (project(ct_umbrella))#{
        "rebar.config" => [config(), ~"{erlc_compiler, [{recursive, false}]}.\n"]
    };
project(ct_umbrella) ->
    #{
        "rebar.config" => config(),
        "apps/cart/src/cart.app.src" => app("cart"),
        "apps/cart/src/cart.erl" => module("cart", "total(X) -> X * 2."),
        "apps/cart/test/cart_SUITE.erl" => suite("cart_SUITE", "4 = cart:total(2)"),
        "apps/stock/src/stock.app.src" => app("stock"),
        "apps/stock/src/stock.erl" => module("stock", "total(X) -> X + 1."),
        "apps/stock/test/stock_SUITE.erl" => suite("stock_SUITE", "3 = stock:total(2)"),
        "apps/cart/test/sub/inner_SUITE.erl" => suite("inner_SUITE", "ok"),
        "test/shop_SUITE.erl" => suite("shop_SUITE", "7 = cart:total(2) + stock:total(2)"),
        "test/sub/deep_SUITE.erl" => suite("deep_SUITE", "ok")
    };
project(ct_dir) ->
    (base())#{
        "rebar.config" => [
            config(),
            ~"{ct_opts, [{dir, \"itest\"}]}.\n",
            ~"{proctor, [{timings, \"timings/ct.txt\"}]}.\n"
        ],
        "itest/slow_SUITE.erl" => suite("slow_SUITE", "4 = cart:total(2)"),
        "test/fast_SUITE.erl" => suite("fast_SUITE", "ok = skipped")
    };
project(ct_nested) ->
    (base())#{
        "test/a_SUITE.erl" => suite("a_SUITE", "ok"),
        "test/sub/n_SUITE.erl" => suite("n_SUITE", "4 = cart:total(2)"),
        "test/sub/deeper/m_SUITE.erl" => suite("m_SUITE", "ok")
    };
project(eunit_paired) ->
    (base())#{
        "src/cart.erl" => [module("cart", "total(X) -> X * 2."), inline("cart")],
        "test/cart_tests.erl" =>
            tests("cart_tests", ["total_test() -> ?assertEqual(4, cart:total(2))."]),
        "test/api_tests.erl" => tests("api_tests", ["api_test() -> ?assert(true)."]),
        "test/api_tests_tests.erl" =>
            tests("api_tests_tests", ["more_test() -> ?assert(true)."])
    };
project(eunit_twice) ->
    (base())#{
        "src/store.erl" => [
            module("store", "total(X) -> X."),
            ~"-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"inline_test() -> true = register(store_claim, self()), ",
            ~"?assert(unregister(store_claim)).\n"
        ],
        "src/store_tests.erl" => tests("store_tests", ["total_test() -> ?assert(true)."]),
        "test/apex_tests.erl" =>
            tests("apex_tests", ["claim_test() -> ?assert(register(apex_claim, self()))."]),
        "test/helper.erl" => tests("helper", ["four_test() -> ?assert(true)."]),
        "test/helper_tests.erl" =>
            tests("helper_tests", ["one_test() -> ?assert(true).", "two_test() -> ?assert(true)."])
    };
project(ct_dep) ->
    (base())#{
        "rebar.config" => [config(), ~"{profiles, [{test, [{deps, [proctor_fixture_dep]}]}]}.\n"],
        "_checkouts/proctor_fixture_dep/src/proctor_fixture_dep.app.src" => app(
            "proctor_fixture_dep"
        ),
        "_checkouts/proctor_fixture_dep/src/proctor_fixture_dep.erl" =>
            module("proctor_fixture_dep", "total(X) -> X + X."),
        "test/cart_SUITE.erl" =>
            suite("cart_SUITE", "true = cart:total(2) =:= proctor_fixture_dep:total(2)"),
        "test/cart_tests.erl" =>
            tests("cart_tests", [
                "total_test() -> ?assertEqual(proctor_fixture_dep:total(2), cart:total(2))."
            ])
    };
project(eunit_parity) ->
    (base())#{
        "rebar.config" => [config(), ~"{extra_src_dirs, [{\"test\", [{recursive, true}]}]}.\n"],
        "src/cart.erl" => [module("cart", "total(X) -> X * 2."), inline("cart")],
        "shared/linked.erl" => [module("linked", "total(X) -> X + 2."), inline("linked")],
        "shared/vendor/vendored.erl" => [
            module("vendored", "total(X) -> X + 3."), inline("vendored")
        ],
        "src/gram.yrl" => [
            ~"Nonterminals items.\nTerminals atom.\nRootsymbol items.\n",
            ~"items -> atom : ['$1'].\nitems -> atom items : ['$1' | '$2'].\n",
            ~"Erlang code.\n-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"gram_test() -> ?assertEqual({ok, [{atom, 1, a}]}, ",
            ~"parse([{atom, 1, a}, {'$end', 1}])).\n"
        ],
        "test/cart_tests.erl" =>
            tests("cart_tests", ["total_test() -> ?assertEqual(4, cart:total(2))."]),
        "test/sub/deep_tests.erl" =>
            tests("deep_tests", ["deep_test() -> ?assertEqual(4, linked:total(2))."]),
        "test/mixed_SUITE.erl" => [
            suite("mixed_SUITE", "5 = vendored:total(2)"),
            ~"-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"unit_test() -> ?assertEqual(4, cart:total(2)).\n"
        ]
    };
project(Case) when
    Case =:= eunit_cover;
    Case =:= eunit_times;
    Case =:= eunit_record;
    Case =:= eunit_refused;
    Case =:= eunit_failed;
    Case =:= eunit_unplanned
->
    (base())#{
        "src/cart.erl" => [
            module("cart", "total(X) -> X * 2."),
            ~"-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"inline_test() -> timer:sleep(400), ?assertEqual(2, total(1)).\n"
        ],
        "src/deep/stock.erl" => [
            module("stock", "total(X) -> X + 1."),
            ~"-include_lib(\"eunit/include/eunit.hrl\").\n",
            ~"inline_test_() -> {setup, fun() -> timer:sleep(200) end, fun(_) -> ok end, ",
            ~"[?_assertEqual(2, total(1)), ?_assertEqual(3, total(2))]}.\n"
        ],
        "test/cart_tests.erl" =>
            tests("cart_tests", [
                "total_test() -> timer:sleep(100), ?assertEqual(4, cart:total(2))."
            ]),
        "test/price_tests.erl" =>
            tests("price_tests", [
                "only_test() -> timer:sleep(100), ?assertEqual(4, helper:four())."
            ]),
        "test/helper.erl" => ~"-module(helper).\n-export([four/0]).\nfour() -> 4.\n",
        "test/shop_SUITE.erl" => suite("shop_SUITE", "4 = cart:total(2)")
    };
project(_Case) ->
    (base())#{
        "test/a_SUITE.erl" => suite("a_SUITE", "timer:sleep(300)"),
        "test/b_SUITE.erl" => suite("b_SUITE", "4 = cart:total(2)"),
        "test/c_SUITE.erl" => suite("c_SUITE", "6 = cart:total(3)"),
        "test/d_SUITE.erl" => suite("d_SUITE", "8 = cart:total(4)"),
        "test/helper.erl" => ~"-module(helper).\n-export([four/0]).\nfour() -> 4.\n"
    }.

readme(Result) ->
    ["# shop\n\n```erlang\n1> 1 + 1.\n", Result, "\n```\n"].

base() ->
    #{
        "rebar.config" => config(),
        "src/shop.app.src" => app("shop"),
        "src/cart.erl" => module("cart", "total(X) -> X * 2.")
    }.

config() ->
    ~"{erl_opts, [debug_info]}.\n{deps, []}.\n{project_plugins, [proctor]}.\n".

app(Name) ->
    io_lib:format(
        "{application, ~ts, [{description, \"proctor fixture\"}, {vsn, \"0.1.0\"}, "
        "{registered, []}, {applications, [kernel, stdlib]}, {env, []}, {modules, []}]}.\n",
        [Name]
    ).

module(Name, Function) ->
    io_lib:format("-module(~ts).\n-export([total/1]).\n~ts\n", [Name, Function]).

suite(Name, Body) ->
    io_lib:format(
        "-module(~ts).\n-export([all/0, run/1]).\nall() -> [run].\nrun(_Config) -> ~ts.\n",
        [Name, Body]
    ).

tracing(Name) ->
    Cases = [
        one,
        two,
        three,
        four,
        five,
        six,
        seven,
        eight,
        nine,
        ten,
        eleven,
        twelve,
        thirteen,
        fourteen,
        fifteen,
        sixteen
    ],
    io_lib:format(
        "-module(~ts).\n-export([all/0, groups/0]).\n-export([~ts]).\n"
        "all() -> [one, two, three, four, {group, loose}, {group, strict}, "
        "{group, made, [sequence]}].\n"
        "groups() -> [{loose, [], [five, six, seven, eight]}, "
        "{strict, [sequence], [nine, ten, eleven, twelve]}, "
        "{made, [], [thirteen, fourteen, fifteen, sixteen]}].\n~ts",
        [
            Name,
            lists:join(", ", [io_lib:format("~ts/1", [Case]) || Case <- Cases]),
            [
                io_lib:format("~ts(_Config) -> ~ts\n", [
                    Case, note(io_lib:format("\"~ts ~ts\"", [Name, Case]))
                ])
             || Case <- Cases
            ]
        ]
    ).

tagged(Name, SuiteTags, All, Groups, Cases) ->
    io_lib:format(
        "-module(~ts).\n-compile([export_all, nowarn_export_all]).\n"
        "suite() -> [{tags, [~ts]}].\nall() -> ~ts.\ngroups() -> ~ts.\n~ts",
        [
            Name,
            SuiteTags,
            All,
            Groups,
            [
                io_lib:format("~ts() -> [{tags, [~ts]}].\n~ts(_Config) -> ~ts\n", [
                    Case, Tags, Case, note(io_lib:format("\"~ts ~ts\"", [Name, Case]))
                ])
             || {Case, Tags} <- Cases
            ]
        ]
    ).

%% Fails the first time it runs in a project, and passes after that.
once(Name) ->
    io_lib:format(
        "begin Mark = filename:join(hd(string:split(code:which(?MODULE), \"/_build/\", trailing)), "
        "\"~ts.mark\"), case filelib:is_file(Mark) of true -> ok; false -> "
        "ok = file:write_file(Mark, <<>>), error(first_run) end end",
        [Name]
    ).

count(Output, Text) ->
    length(string:split(Output, Text, all)) - 1.

note(Line) ->
    io_lib:format(
        "file:write_file(filename:join(hd(string:split(code:which(?MODULE), \"/_build/\", trailing)), "
        "\"trace.log\"), [~ts, $\\n], [append]).",
        [Line]
    ).

expected(Suite, Seed) ->
    Groups = #{
        {group, loose} => order([five, six, seven, eight], Seed, {Suite, loose}),
        {group, strict} => [nine, ten, eleven, twelve],
        {group, made} => [thirteen, fourteen, fifteen, sixteen]
    },
    All = order(
        [one, two, three, four, {group, loose}, {group, strict}, {group, made}], Seed, Suite
    ),
    [
        iolist_to_binary(io_lib:format("~ts ~ts", [Suite, Case]))
     || Entry <- All, Case <- maps:get(Entry, Groups, [Entry])
    ].

order(Items, in_file, _Scope) -> Items;
order(Items, Seed, Scope) -> proctor_order:shuffle(Items, Seed, Scope).

trace(Dir) ->
    File = filename:join(Dir, "trace.log"),
    {ok, Content} = file:read_file(File),
    ok = file:delete(File),
    binary:split(Content, ~"\n", [global, trim_all]).

inline(Name) ->
    io_lib:format(
        "-include_lib(\"eunit/include/eunit.hrl\").\n~ts_test() -> ?assert(is_integer(total(1))).\n",
        [Name]
    ).

tests(Name, Functions) ->
    io_lib:format(
        "-module(~ts).\n-include_lib(\"eunit/include/eunit.hrl\").\n~ts\n",
        [Name, lists:join("\n", Functions)]
    ).

plugin(Dir) ->
    [_ | _] = Lib = code:lib_dir(proctor),
    Source = filename:join(Lib, "src"),
    Checkout = filename:join(Dir, "_checkouts/proctor"),
    Files =
        #{
            filename:join("src", filename:basename(File)) => content(File)
         || File <- filelib:wildcard(filename:join(Source, "*"))
        },
    write(Checkout, Files#{"rebar.config" => ~"{erl_opts, [debug_info]}.\n"}).

blind(Dir, From, To) ->
    File = filename:join(Dir, "_checkouts/proctor/src/proctor_files.erl"),
    Before = content(File),
    After = iolist_to_binary(string:replace(Before, From, To)),
    ?assertNotEqual(Before, After),
    file:write_file(File, After).

content(File) ->
    {ok, Content} = file:read_file(File),
    Content.

write(Dir, Files) ->
    [ok] = lists:usort([write(Dir, Path, Content) || Path := Content <- Files]),
    ok.

write(Dir, Path, Content) ->
    File = filename:join(Dir, Path),
    ok = filelib:ensure_dir(File),
    file:write_file(File, Content).

proctor(Dir, Args) ->
    rebar3(Dir, ["proctor" | Args]).

rebar3(Dir, Args) ->
    rebar3(Dir, Args, []).

rebar3(Dir, Args, Env) ->
    run("rebar3", Dir, Args, Env).

git(Dir, Args) ->
    run("git", Dir, Args, []).

run(Program, Dir, Args, Env) ->
    Port = open_port({spawn_executable, os:find_executable(Program)}, [
        {cd, Dir},
        {args, Args},
        {env, Env},
        exit_status,
        stderr_to_stdout,
        binary
    ]),
    {Status, Output} = collect(Port, []),
    ct:log("~ts ~ts -> ~b~n~ts", [Program, lists:join(" ", Args), Status, Output]),
    {Status, Output}.

collect(Port, Output) ->
    receive
        {Port, {data, Data}} -> collect(Port, [Data | Output]);
        {Port, {exit_status, Status}} -> {Status, iolist_to_binary(lists:reverse(Output))}
    after timer:minutes(3) ->
        true = port_close(Port),
        ct:fail({rebar3_hung, iolist_to_binary(lists:reverse(Output))})
    end.

chosen(Output) ->
    case re:run(Output, "proctor: running ([^\\n\\e]+)", [{capture, all_but_first, binary}]) of
        {match, [Names]} -> binary:split(Names, ~", ", [global]);
        nomatch -> none
    end.

passed(Output) ->
    Counts = "All (\\d+) tests passed|(\\d+) tests, 0 failures",
    case re:run(Output, Counts, [{capture, all_but_first, binary}]) of
        {match, Found} -> lists:sum([binary_to_integer(Count) || Count <- Found, Count =/= <<>>]);
        nomatch -> 0
    end.

digest(Output) ->
    {match, [Digest]} = re:run(Output, "plan ([0-9a-f]{8})", [{capture, all_but_first, binary}]),
    Digest.
