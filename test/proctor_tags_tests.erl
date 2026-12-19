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
    ?assertEqual([], proctor_tags:read(file("missing"))).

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
