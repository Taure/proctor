-module(proctor_doctest_tests).

-include_lib("eunit/include/eunit.hrl").

doctest_test_() ->
    case proctor_doctest:available() of
        false ->
            [];
        true ->
            [
                {"a module whose examples hold passes", fun good/0},
                {"a wrong example fails with its output", fun bad/0},
                {"a module without docs has no examples", fun undocumented/0},
                {"a slow example times out", fun slow/0},
                {"skip leaves a unit out", fun skip/0},
                {"a Markdown file runs", fun file/0},
                {"inline HTML does not stop a Markdown file", fun html/0},
                {"markdown/1 keeps only Erlang blocks", fun blocks/0},
                {"summary counts the outcomes", fun summary/0},
                {"app/1 raises with the failed units", fun app/0},
                {"proctor's own doc examples hold", fun own/0}
            ]
    end.

unavailable_test() ->
    case proctor_doctest:available() of
        true -> ok;
        false -> ?assertMatch({skip, _}, proctor_doctest:files([]))
    end.

good() ->
    ?assertEqual(
        [{{module, proctor_doctest_good}, {passed, 2}}],
        proctor_doctest:run([{module, proctor_doctest_good}], #{})
    ).

bad() ->
    [{_, {failed, Output}}] = proctor_doctest:run([{module, proctor_doctest_bad}], #{}),
    ?assertNotEqual(nomatch, string:find(Output, "doc examples failed: proctor_doctest_bad")),
    ?assertNotEqual(nomatch, string:find(Output, "triple(2)")),
    ?assertNotEqual(nomatch, string:find(Output, "1 failed")).

undocumented() ->
    ?assertEqual(
        [{{module, proctor_doctest_tests}, none}],
        proctor_doctest:run([{module, proctor_doctest_tests}], #{})
    ).

slow() ->
    [{_, {failed, Output}}] =
        proctor_doctest:run([{module, proctor_doctest_slow}], #{timeout => 100}),
    ?assertNotEqual(nomatch, string:find(Output, "did not finish")).

skip() ->
    ?assertEqual(
        [],
        proctor_doctest:run(
            [{module, proctor_doctest_bad}, {file, ~"README.md"}],
            #{skip => [proctor_doctest_bad, "README.md"]}
        )
    ).

file() ->
    File = filename:join(dir(), "example.md"),
    ok = file:write_file(File, ~"# Example\n\n```erlang\n1> 1 + 2.\n3\n```\n"),
    ?assertEqual(ok, proctor_doctest:files([File])),
    ok = file:write_file(File, ~"```erlang\n1> 1 + 2.\n4\n```\n"),
    ?assertError({doctest_failed, [{file, File}]}, proctor_doctest:files([File])).

html() ->
    File = filename:join(dir(), "html.md"),
    Head =
        ~"<p align=\"center\">\n  <img src=\"logo.png\">\n</p>\n\n<details>\n<summary>More</summary>\n\ntext\n\n</details>\n\n",
    ok = file:write_file(File, [Head, ~"```erlang\n1> 1 + 2.\n3\n```\n"]),
    ?assertEqual([{{file, File}, {passed, 1}}], proctor_doctest:run([{file, File}], #{})),
    ok = file:write_file(File, [Head, ~"```erlang\n1> 1 + 2.\n4\n```\n"]),
    ?assertError({doctest_failed, [{file, File}]}, proctor_doctest:files([File])).

blocks() ->
    Text =
        ~"<p>x</p>\n\n```erlang\n1> ok.\nok\n```\n\n```shell\nrebar3 ct\n```\n\n```\n1> a.\na\n```\n",
    ?assertEqual([~"1> ok.\nok\n", ~"1> a.\na\n"], proctor_doctest:markdown(Text)).

summary() ->
    Results = proctor_doctest:run(
        [{module, M} || M <- [proctor_doctest_good, proctor_doctest_bad, proctor_doctest_tests]],
        #{}
    ),
    ?assertEqual({1, 2, 1, 1}, proctor_doctest:summary(Results)).

app() ->
    Modules = [proctor_doctest_good, proctor_doctest_bad, proctor_doctest_slow],
    ok = application:load({application, proctor_doctest_fixture, [{modules, Modules}]}),
    ?assertError(
        {doctest_failed, [{module, proctor_doctest_bad}]},
        proctor_doctest:app(proctor_doctest_fixture, #{skip => [proctor_doctest_slow]})
    ),
    ok = application:unload(proctor_doctest_fixture).

own() ->
    ?assertEqual(
        ok,
        proctor_doctest:app(proctor, #{
            skip => [proctor_doctest_bad, proctor_doctest_slow]
        })
    ).

dir() ->
    Dir = filename:join(filename:basedir(user_cache, "proctor"), "doctest_tests"),
    ok = filelib:ensure_path(Dir),
    Dir.
