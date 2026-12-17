-module(proctor_files_tests).

-include_lib("eunit/include/eunit.hrl").

suites_test() ->
    Root = tree("suites", [
        "test/b_SUITE.erl",
        "test/a_SUITE.erl",
        "test/helper.erl",
        "test/a_SUITE_data/c_SUITE.erl",
        "test/sub/d_SUITE.erl",
        "apps/shop/test/e_SUITE.erl",
        "apps/shop/test/e_SUITE.hrl"
    ]),
    ?assertEqual(
        ["apps/shop/test/e_SUITE", "test/a_SUITE", "test/b_SUITE"],
        proctor_files:suites(Root, ["test", "apps/shop/test", "missing"])
    ),
    ?assertEqual([], proctor_files:suites(Root, [])).

modules_test() ->
    Root = tree("modules", [
        "src/cart.erl",
        "src/cart.hrl",
        "src/deep/stock.erl",
        "src/shop.app.src",
        "test/cart_tests.erl",
        "test/price_tests.erl",
        "test/helper.erl",
        "test/shop_SUITE.erl",
        "test/sub/skipped_tests.erl"
    ]),
    ?assertEqual(
        ["cart", "helper", "price_tests", "stock"],
        proctor_files:modules(Root, ["src"], ["test", "missing"])
    ).

modules_loop_test() ->
    Root = tree("loop", ["src/cart.erl"]),
    _ = file:make_symlink(Root, filename:join([Root, "src", "back"])),
    ?assertEqual(["cart"], proctor_files:modules(Root, ["src"], [])).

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

tree(Name, Paths) ->
    Root = filename:absname(filename:join(["_build", "test", "proctor_tests", Name])),
    _ = file:del_dir_r(Root),
    [ok] = lists:usort([touch(filename:join(Root, Path)) || Path <- Paths]),
    Root.

touch(File) ->
    ok = filelib:ensure_dir(File),
    file:write_file(File, ~"").
