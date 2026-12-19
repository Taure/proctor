-module(proctor_tags_tests).

-include_lib("eunit/include/eunit.hrl").

read_test() ->
    ?assertEqual([], read("none", ~"-module(none).\nf() -> ok.\n")),
    ?assertEqual(["bench"], read("one", ~"-module(one).\n-tags(bench).\n")),
    ?assertEqual(
        ["db", "slow"],
        read("two", ~"-module(two).\n-tags([slow, db]).\nf() -> ok.\n-tags([slow]).\n")
    ),
    ?assertEqual(malformed, read("number", ~"-module(number).\n-tags([1]).\n")),
    ?assertEqual(malformed, read("mixed", ~"-module(mixed).\n-tags([a]).\n-tags(\"b\").\n")),
    ?assertEqual(["a"], read("broken", ~"-module(broken).\nf( -> .\n-tags(a).\n")),
    ?assertEqual(["a"], read("macro", ~"-module(macro).\n-define(X, 1).\nf() -> ?X.\n-tags(a).\n")),
    ?assertEqual(malformed, read("improper", ~"-module(improper).\n-tags([a|b]).\n")),
    ?assertEqual([], read("empty", ~"-module(empty).\n-tags([]).\n")),
    ?assertEqual(["slow"], read("bare", ~"-module(bare).\n-tags [slow].\n")),
    ?assertEqual(malformed, read("pair", ~"-module(pair).\n-tags(a, b).\n")),
    ?assertEqual(
        malformed,
        read("ifdef", ~"-module(ifdef).\n-ifdef(NEVER).\n-tags([bench]).\n-endif.\n")
    ),
    ?assertEqual(
        malformed, read("if", ~"-module('if').\n-if(false).\n-else.\n-tags(a).\n-endif.\n")
    ),
    ?assertEqual(
        ["b"],
        read("after", ~"-module('after').\n-ifndef(CI).\n-define(X, 1).\n-endif.\n-tags(b).\n")
    ),
    ?assertEqual(["slow"], read("noeol", ~"-module(noeol).\n-tags([slow]).")),
    ?assertEqual(
        malformed,
        read("nested", ~"-module(nested).\n-ifdef(A).\n-ifdef(B).\n-endif.\n-tags([x]).\n-endif.\n")
    ),
    ?assertEqual(["x"], read("closed", ~"-module(closed).\n-if(true).\n-endif.\n-tags([x]).\n")),
    ?assertEqual(["b"], read("latin1", <<"-module(latin1).\n%% caf", 16#E9, "\n-tags([b]).\n">>)),
    ?assertEqual([], proctor_tags:read(file("missing"))).

joined_test() ->
    ?assertEqual([], proctor_tags:joined([])),
    ?assertEqual(["a", "b"], proctor_tags:joined([["b"], ["a", "b"]])),
    ?assertEqual(malformed, proctor_tags:joined([["a"], malformed])),
    ?assertEqual(malformed, proctor_tags:joined([malformed, ["a"]])).

runs_test() ->
    ?assert(proctor_tags:runs([], [], [])),
    ?assertNot(proctor_tags:runs(["bench"], [], ["bench"])),
    ?assert(proctor_tags:runs(["bench"], ["bench"], [])),
    ?assertNot(proctor_tags:runs([], ["bench"], [])),
    ?assertNot(proctor_tags:runs(["bench", "slow"], ["bench"], ["slow"])),
    ?assert(proctor_tags:runs(malformed, ["bench"], ["slow"])).

read(Name, Content) ->
    File = file(Name),
    ok = file:write_file(File, Content),
    proctor_tags:read(File).

file(Name) ->
    File = filename:absname(
        filename:join(["_build", "test", "proctor_tags_tests", Name ++ ".erl"])
    ),
    ok = filelib:ensure_dir(File),
    _ = file:delete(File),
    File.
