-module(proctor_SUITE).

-include_lib("stdlib/include/assert.hrl").

-export([all/0, groups/0, suite/0, init_per_testcase/2, end_per_testcase/2]).
-export([
    ct_cover/1,
    ct_balance/1,
    ct_record/1,
    ct_failed/1,
    ct_refused/1,
    ct_spare/1,
    ct_umbrella/1,
    ct_dir/1,
    ct_dep/1,
    eunit_cover/1,
    eunit_record/1,
    eunit_refused/1
]).

all() ->
    [{group, project}].

groups() ->
    [
        {project, [parallel], [
            ct_cover,
            ct_balance,
            ct_record,
            ct_failed,
            ct_refused,
            ct_spare,
            ct_umbrella,
            ct_dir,
            ct_dep,
            eunit_cover,
            eunit_record,
            eunit_refused
        ]}
    ].

suite() ->
    [{timetrap, {minutes, 8}}].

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
    ?assertEqual([~"test/a_SUITE", ~"test/c_SUITE"], chosen(First)),
    ?assertEqual([~"test/b_SUITE", ~"test/d_SUITE"], chosen(Second)),
    ?assertEqual(digest(First), digest(Second)),
    ?assertNotEqual(nomatch, string:find(First, "no timings yet")),
    ?assertNotEqual(nomatch, string:find(First, "All 2 tests passed")),
    ?assertNotEqual(nomatch, string:find(Second, "All 2 tests passed")),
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
    ?assertNotEqual(nomatch, string:find(Whole, "All 4 tests passed")),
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
    ?assert(maps:get({ct, "test/a_SUITE"}, Timings) >= 300),
    ?assert(maps:get({ct, "test/a_SUITE"}, Timings) > maps:get({ct, "test/b_SUITE"}, Timings)).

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
        {["--spec", "test/all.spec"], "proctor cannot split a test spec"},
        {["--retry"], "proctor does not take --retry"},
        {["--suite", "a_SUITE", "--dir", "test,itest"], "Only a single directory"}
    ],
    [
        begin
            {1, Output} = proctor(Dir, ["ct" | Args]),
            ?assertNotEqual(nomatch, string:find(Output, Message)),
            ?assertEqual(nomatch, string:find(Output, "proctor: running"))
        end
     || {Args, Message} <- Refused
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
    ?assertNotEqual(nomatch, string:find(Joined, "All 1 tests passed")).

ct_umbrella(Config) ->
    Dir = dir(Config),
    {0, Output} = proctor(Dir, ["ct", "--record"]),
    Suites = [~"apps/cart/test/cart_SUITE", ~"apps/stock/test/stock_SUITE", ~"test/shop_SUITE"],
    ?assertEqual(Suites, chosen(Output)),
    ?assertNotEqual(nomatch, string:find(Output, "All 3 tests passed")),
    {ok, Timings} = proctor_timings:load(filename:join(Dir, "proctor.timings")),
    ?assertEqual(
        [{ct, unicode:characters_to_list(Suite)} || Suite <- Suites],
        lists:sort(maps:keys(Timings))
    ).

ct_dir(Config) ->
    Dir = dir(Config),
    {0, Output} = proctor(Dir, ["ct", "--record"]),
    ?assertEqual([~"itest/slow_SUITE"], chosen(Output)),
    ?assertNotEqual(nomatch, string:find(Output, "All 1 tests passed")),
    ?assertMatch(
        {ok, #{{ct, "itest/slow_SUITE"} := _}},
        proctor_timings:load(filename:join(Dir, "timings/ct.txt"))
    ),
    ?assertNot(filelib:is_file(filename:join(Dir, "proctor.timings"))).

ct_dep(Config) ->
    Dir = dir(Config),
    {0, Suites} = proctor(Dir, ["ct", "--shard", "1/1"]),
    {0, Modules} = proctor(Dir, ["eunit", "--shard", "1/1"]),
    ?assertNotEqual(nomatch, string:find(Suites, "All 1 tests passed")),
    ?assertNotEqual(nomatch, string:find(Modules, "1 tests, 0 failures")),
    ?assertNot(filelib:is_file(filename:join(Dir, "rebar.lock"))).

eunit_cover(Config) ->
    Dir = dir(Config),
    {0, First} = proctor(Dir, ["eunit", "--shard", "1/2"]),
    {0, Second} = proctor(Dir, ["eunit", "--shard", "2/2"]),
    {0, Named} = proctor(Dir, ["eunit", "--shard", "1/2", "--module", "price_tests,cart"]),
    ?assertEqual([~"cart", ~"price_tests"], chosen(First)),
    ?assertEqual([~"helper", ~"stock"], chosen(Second)),
    ?assertEqual(digest(First), digest(Second)),
    ?assertNotEqual(nomatch, string:find(First, "3 tests, 0 failures")),
    ?assertNotEqual(nomatch, string:find(Second, "2 tests, 0 failures")),
    ?assertEqual([~"cart"], chosen(Named)),
    ?assertNotEqual(nomatch, string:find(Named, "2 tests, 0 failures")).

eunit_record(Config) ->
    Dir = dir(Config),
    File = filename:join(Dir, "proctor.timings"),
    ok = file:write_file(File, ~"ct test/kept_SUITE 5\neunit gone 6\n"),
    {0, Output} = proctor(Dir, ["eunit", "--record"]),
    ?assertNotEqual(nomatch, string:find(Output, "recorded 4 of 4 modules in proctor.timings")),
    ?assertNotEqual(nomatch, string:find(Output, "5 tests, 0 failures")),
    {ok, Timings} = proctor_timings:load(File),
    ?assertEqual(
        [
            {ct, "test/kept_SUITE"},
            {eunit, "cart"},
            {eunit, "helper"},
            {eunit, "price_tests"},
            {
                eunit, "stock"
            }
        ],
        lists:sort(maps:keys(Timings))
    ),
    ?assert(maps:get({eunit, "cart"}, Timings) >= 500),
    ?assert(maps:get({eunit, "stock"}, Timings) >= 200),
    ?assert(maps:get({eunit, "price_tests"}, Timings) >= 100),
    {0, First} = proctor(Dir, ["eunit", "--shard", "1/2"]),
    ?assertEqual([~"cart"], chosen(First)).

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

-spec private([{atom(), dynamic()}]) -> file:filename().
private([{priv_dir, Dir} | _]) -> Dir;
private([_ | Config]) -> private(Config).

-spec dir([{atom(), dynamic()}]) -> file:filename().
dir([{dir, Dir} | _]) -> Dir;
dir([_ | Config]) -> dir(Config).

project(ct_failed) ->
    (base())#{
        "test/a_SUITE.erl" => suite("a_SUITE", "ok"),
        "test/b_SUITE.erl" => suite("b_SUITE", "ok = failed")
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
        "test/shop_SUITE.erl" => suite("shop_SUITE", "7 = cart:total(2) + stock:total(2)")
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
project(Case) when Case =:= eunit_cover; Case =:= eunit_record; Case =:= eunit_refused ->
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

tests(Name, Functions) ->
    io_lib:format(
        "-module(~ts).\n-include_lib(\"eunit/include/eunit.hrl\").\n~ts\n",
        [Name, lists:join("\n", Functions)]
    ).

plugin(Dir) ->
    Source = filename:join(code:lib_dir(proctor), "src"),
    Checkout = filename:join(Dir, "_checkouts/proctor"),
    Files =
        #{
            filename:join("src", filename:basename(File)) => content(File)
         || File <- filelib:wildcard(filename:join(Source, "*"))
        },
    write(Checkout, Files#{"rebar.config" => ~"{erl_opts, [debug_info]}.\n"}).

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
    Port = open_port({spawn_executable, os:find_executable("rebar3")}, [
        {cd, Dir},
        {args, ["proctor" | Args]},
        exit_status,
        stderr_to_stdout,
        binary
    ]),
    {Status, Output} = collect(Port, []),
    ct:log("rebar3 proctor ~ts -> ~b~n~ts", [lists:join(" ", Args), Status, Output]),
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

digest(Output) ->
    {match, [Digest]} = re:run(Output, "plan ([0-9a-f]{8})", [{capture, all_but_first, binary}]),
    Digest.
