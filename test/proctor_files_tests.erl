-module(proctor_files_tests).

-include_lib("eunit/include/eunit.hrl").

-define(PATTERN, "^(?!\\._).*\\.erl$").

suites_test() ->
    Root = tree("suites", [
        "test/b_SUITE.erl",
        "test/a_SUITE.erl",
        "test/helper.erl",
        "test/._hidden_SUITE.erl",
        "test/a_SUITE_data/c_SUITE.erl",
        "test/sub/d_SUITE.erl",
        "test/sub/deeper/f_SUITE.erl",
        "apps/shop/test/e_SUITE.erl",
        "apps/shop/test/e_SUITE.hrl",
        "g_SUITE.erl"
    ]),
    Flat = [
        {"test", false}, {"apps/shop/test", false}, {"missing", true}, {"test/helper.erl", true}
    ],
    ?assertEqual(
        {ok, ["apps/shop/test/e_SUITE", "test/a_SUITE", "test/b_SUITE"]},
        proctor_files:suites(Root, Flat)
    ),
    ?assertEqual(
        {ok, [
            "test/a_SUITE",
            "test/a_SUITE_data/c_SUITE",
            "test/b_SUITE",
            "test/sub/d_SUITE",
            "test/sub/deeper/f_SUITE"
        ]},
        proctor_files:suites(Root, [{"test", true}])
    ),
    ?assertEqual({ok, ["test/sub/d_SUITE"]}, proctor_files:suites(Root, [{"test/sub", false}])),
    ?assertEqual({ok, ["g_SUITE"]}, proctor_files:suites(Root, [{".", false}])),
    ?assertEqual({ok, []}, proctor_files:suites(Root, [])).

single_test() ->
    ?assertEqual(
        ["api_tests", "api_tests_tests", "cart", "stock_tests"],
        proctor_files:single(["api_tests", "api_tests_tests", "cart", "cart_tests", "stock_tests"])
    ),
    ?assertEqual(["cart_tests"], proctor_files:paired("cart")),
    ?assertEqual([], proctor_files:paired("cart_tests")).

inside_test_() ->
    [
        ?_assertEqual({ok, "test"}, proctor_files:inside("apps/a/test", "apps/a")),
        ?_assertEqual({ok, "test/sub"}, proctor_files:inside("./test/sub", ".")),
        ?_assertEqual({ok, "."}, proctor_files:inside("apps/a", "apps/a")),
        ?_assertEqual(error, proctor_files:inside("apps/ab/test", "apps/a")),
        ?_assertEqual(error, proctor_files:inside("test", "apps/a"))
    ].

modules_test() ->
    Root = project("modules"),
    ?assertEqual(
        {ok, [
            "cart", "gram", "lex", "stock", "helper", "nested_tests", "price_tests", "shop_SUITE"
        ]},
        proctor_files:modules(Root, [{"src", true}], ["test", "missing"], ?PATTERN)
    ).

modules_twice_test() ->
    Root = tree("twice", [
        "src/cart.erl",
        "src/stock.erl",
        "src/stock_tests.erl",
        "test/cart_tests.erl",
        "test/helper.erl",
        "test/helper_tests.erl"
    ]),
    ?assertEqual(
        {ok, ["cart", "stock", "stock_tests", "helper", "helper_tests"]},
        proctor_files:modules(Root, [{"src", true}], ["test"], ?PATTERN)
    ).

modules_flat_test() ->
    Root = project("modules_flat"),
    ?assertEqual(
        {ok, ["cart", "gram", "lex"]},
        proctor_files:modules(Root, [{"src", false}], [], ?PATTERN)
    ).

modules_pattern_test() ->
    Root = project("modules_pattern"),
    ?assertEqual(
        {ok, ["cart", "gram", "lex", "stock"]},
        proctor_files:modules(Root, [{"src", true}], ["test"], "^cart.*\\.erl$")
    ).

modules_linked_test() ->
    Root = tree("linked", ["src/cart.erl", "shared/linked.erl", "shared/vendor/vendored.erl"]),
    ok = file:make_symlink("../shared/linked.erl", filename:join(Root, "src/linked.erl")),
    ok = file:make_symlink("../shared/vendor", filename:join(Root, "src/vendor")),
    ok = file:make_symlink("missing.erl", filename:join(Root, "src/dangling.erl")),
    ok = file:make_symlink(Root, filename:join(Root, "src/back")),
    ok = file:make_symlink(filename:join(Root, "src"), filename:join(Root, "src/again")),
    ?assertEqual(
        {ok, ["cart", "linked", "vendored"]},
        proctor_files:modules(Root, [{"src", true}], [], ?PATTERN)
    ).

unreadable_test() ->
    Root = tree("unreadable", ["test/a_SUITE.erl", "src/cart.erl"]),
    Closed = [filename:join(Root, "test"), filename:join(Root, "src")],
    [ok, ok] = [file:change_mode(Dir, 8#000) || Dir <- Closed],
    Suites = proctor_files:suites(Root, [{"test", false}]),
    Modules = proctor_files:modules(Root, [{"src", true}], ["test"], ?PATTERN),
    Built = proctor_files:built([filename:join(Root, "test")]),
    Tested = proctor_files:tested([filename:join(Root, "src")], []),
    [ok, ok] = [file:change_mode(Dir, 8#755) || Dir <- Closed],
    ?assertMatch({error, {unreadable, _, eacces}}, Suites),
    ?assertMatch({error, {unreadable, _, eacces}}, Modules),
    ?assertMatch({error, {unreadable, _, eacces}}, Built),
    ?assertMatch({error, {unreadable, _, eacces}}, Tested).

built_test() ->
    Root = tree("built", ["test/a_SUITE.beam", "test/helper.beam", "test/c_SUITE.erl"]),
    Extras = tree("built_extras", ["b_SUITE.beam"]),
    ?assertEqual(
        {ok, ["a_SUITE", "b_SUITE"]},
        proctor_files:built([filename:join(Root, "test"), Extras, filename:join(Root, "missing")])
    ).

tested_test() ->
    Dir = tree("tested", ["notes.txt", "broken.beam"]),
    ok = beam(Dir, plain, [{total, 1}]),
    ok = beam(Dir, included, [{test, 0}]),
    ok = beam(Dir, simple, [{total_test, 0}]),
    ok = beam(Dir, generated, [{total_test_, 0}]),
    ok = beam(Dir, suite_like, [{total_test, 1}]),
    ok = beam(Dir, cart_tests, [{total_test, 0}]),
    ?assertEqual(
        {ok, ["broken", "cart_tests", "generated", "simple"]},
        proctor_files:tested([Dir, filename:join(Dir, "missing")], [])
    ),
    ?assertEqual({ok, ["cart_tests"]}, proctor_files:tested([], [{Dir, "^cart.*\\.erl$"}])),
    ?assertEqual({ok, []}, proctor_files:tested([], [])).

relative_test_() ->
    [
        ?_assertEqual("test", proctor_files:relative("/work/shop/test", "/work/shop")),
        ?_assertEqual("test", proctor_files:relative("/work/shop/./test", "/work/shop/.")),
        ?_assertEqual(
            "apps/a/test", proctor_files:relative("/work/shop/apps/a/test", "/work/shop")
        ),
        ?_assertEqual("itest", proctor_files:relative("itest", "/work/shop")),
        ?_assertEqual("itest/sub", proctor_files:relative("./itest/sub", "/work/shop")),
        ?_assertEqual("/other/test", proctor_files:relative("/other/test", "/work/shop")),
        ?_assertEqual(".", proctor_files:relative("/work/shop", "/work/shop"))
    ].

project(Name) ->
    tree(Name, [
        "src/cart.erl",
        "src/cart.hrl",
        "src/deep/stock.erl",
        "src/gram.yrl",
        "src/lex.xrl",
        "src/._junk.erl",
        "src/shop.app.src",
        "test/cart_tests.erl",
        "test/price_tests.erl",
        "test/helper.erl",
        "test/shop_SUITE.erl",
        "test/._hidden.erl",
        "test/sub/nested_tests.erl"
    ]).

sources_test() ->
    Root = tree("sources", [
        "src/cart.erl",
        "src/sub/deep.erl",
        "src/cart.app.src",
        "test/cart_tests.erl",
        "test/sub/price_tests.erl",
        "test/cart_tests.hrl"
    ]),
    ?assertEqual(
        {ok, #{
            "cart" => [filename:join(Root, "src/cart.erl")],
            "cart_tests" => [filename:join(Root, "test/cart_tests.erl")],
            "price_tests" => [filename:join(Root, "test/sub/price_tests.erl")]
        }},
        proctor_files:sources(Root, [{"src", false}], ["test"])
    ).

tree(Name, Paths) ->
    Root = filename:absname(filename:join(["_build", "test", "proctor_tests", Name])),
    _ = file:del_dir_r(Root),
    ok = filelib:ensure_path(Root),
    [] = [Path || Path <- Paths, touch(filename:join(Root, Path)) =/= ok],
    Root.

touch(File) ->
    ok = filelib:ensure_dir(File),
    file:write_file(File, ~"").

beam(Dir, Module, Exports) ->
    Forms =
        [{attribute, 1, module, Module}, {attribute, 1, export, Exports}] ++
            [
                {function, 1, Name, Arity, [
                    {clause, 1, lists:duplicate(Arity, {var, 1, '_'}), [], [{atom, 1, ok}]}
                ]}
             || {Name, Arity} <- Exports
            ],
    {ok, Module, Binary} = compile:forms(Forms),
    file:write_file(filename:join(Dir, atom_to_list(Module) ++ ".beam"), Binary).
