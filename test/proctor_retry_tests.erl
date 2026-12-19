-module(proctor_retry_tests).

-include_lib("eunit/include/eunit.hrl").

count_test() ->
    ?assertEqual({ok, 0}, proctor_retry:count([])),
    ?assertEqual({ok, 3}, proctor_retry:count([{retries, 3}])),
    ?assertEqual({ok, 10}, proctor_retry:count([{retries, 10}])),
    [
        ?assertEqual(
            {error, {proctor_retry, {retries, Value}}}, proctor_retry:count([{retries, Value}])
        )
     || Value <- [11, -1, "2", undefined]
    ].

names_test() ->
    Terms = [
        {cases, "/p/test", a_SUITE, [one, two]},
        {cases, "/p/test", b_SUITE, three},
        {groups, "/p/test", a_SUITE, {outer, []}, {cases, [four]}},
        {groups, "/p/test", a_SUITE, {outer, [], [{inner, []}]}, {cases, [five, one]}},
        {logdir, "/p/logs"}
    ],
    ?assertEqual(
        [
            "a_SUITE:one",
            "a_SUITE:outer/inner:five",
            "a_SUITE:outer/inner:one",
            "a_SUITE:outer:four",
            "a_SUITE:two",
            "b_SUITE:three"
        ],
        proctor_retry:names(Terms)
    ).

failed_test() ->
    File = scratch("retry.spec"),
    ?assertEqual(none, proctor_retry:failed(File)),
    ok = file:write_file(File, ~"{cases, \"/p/test\", a_SUITE, [one]}.\n"),
    ?assertEqual({ok, ["a_SUITE:one"]}, proctor_retry:failed(File)),
    ok = file:write_file(File, ~"{logdir, \"/p\"}.\n"),
    ?assertEqual(none, proctor_retry:failed(File)),
    ok = file:write_file(File, ~"not a term"),
    ?assertEqual(none, proctor_retry:failed(File)),
    ok = file:delete(File).

failures_test() ->
    File = scratch("eunit.failed"),
    ?assertEqual([], proctor_retry:failures(File)),
    ok = proctor_retry:failure(File, "cart_tests", "total_test/0"),
    ok = proctor_retry:failure(File, "", "a test with spaces"),
    ok = proctor_retry:failure(File, "cart_tests", "total_test/0"),
    ?assertEqual(
        [{"", "a test with spaces"}, {"cart_tests", "total_test/0"}],
        proctor_retry:failures(File)
    ),
    ok = file:delete(File).

rerun_test() ->
    ?assertEqual(none, proctor_retry:rerun([])),
    ?assertEqual(
        {ok, ["cart", "cart_tests"]},
        proctor_retry:rerun([{"cart_tests", "a/0"}, {"cart", "setup"}, {"cart_tests", "b/0"}])
    ),
    ?assertEqual(none, proctor_retry:rerun([{"cart_tests", "a/0"}, {"", "setup"}])).

flaky_test() ->
    ?assertEqual(["a", "c"], proctor_retry:flaky(["c", "b", "a"], ["b"])),
    ?assertEqual([], proctor_retry:flaky(["a"], ["a"])),
    ?assertEqual(["a"], proctor_retry:flaky(["a"], [])).

written_test() ->
    Dir = filename:dirname(scratch("ct.flaky")),
    File = filename:join(Dir, "ct.flaky"),
    ok = proctor_retry:written(ct, [], Dir),
    ok = proctor_retry:written(ct, ["a_SUITE:one", "a_SUITE:two"], Dir),
    ?assertEqual({ok, ~"a_SUITE:one\na_SUITE:two\n"}, file:read_file(File)),
    ok = proctor_retry:written(ct, [], Dir),
    ?assertNot(filelib:is_file(File)).

scratch(Name) ->
    File = filename:absname(filename:join(["_build", "test", "proctor_retry_tests", Name])),
    ok = filelib:ensure_dir(File),
    _ = file:delete(File),
    File.
