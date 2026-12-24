-module(proctor_doctest).
-moduledoc """
Runs the examples in documentation as tests, through OTP's `ct_doctest`.

`ct_doctest` (OTP 29) runs the shell sessions in `-moduledoc` and `-doc`
text and in Markdown files:

````markdown
```erlang
1> lists:reverse([1, 2, 3]).
[3,2,1]
```
````

This module runs it over whole applications and lists of files, each module
or file in its own process with its output kept aside, and reports what
failed. `rebar3 proctor doctest` calls it for the project; a Common Test
suite or an EUnit test can call `app/1` itself:

```erlang
all() -> [doctests].

doctests(_Config) -> proctor_doctest:app(my_app).
```

On OTP 28, which has no `ct_doctest`, `app/1,2` and `files/1,2` return
`{skip, Reason}`, which Common Test reports as a skipped test case.
""".

-export([app/1, app/2, files/1, files/2, run/2, summary/1, available/0, markdown/1]).

-export_type([unit/0, outcome/0, options/0]).

-doc "A module, or a Markdown file.".
-type unit() :: {module, module()} | {file, file:filename_all()}.
-doc """
What running a unit gave: `{passed, Examples}`, `none` when it has no
examples, or `{failed, Output}` with what `ct_doctest` printed.
""".
-type outcome() :: {passed, non_neg_integer()} | none | {failed, unicode:chardata()}.
-doc """
`skip` leaves modules or files out; `timeout` limits each one, 60 seconds by
default.
""".
-type options() :: #{skip => [module() | file:filename_all()], timeout => timeout()}.

-define(TIMEOUT, 60000).

-doc #{equiv => app(App, #{})}.
-spec app(atom()) -> ok | {skip, string()}.
app(App) ->
    app(App, #{}).

-doc """
Run the examples in the documentation of every module of `App`.

Returns `ok`, or `{skip, Reason}` without `ct_doctest`. Raises
`{doctest_failed, Failed}`, with the output of each failed module printed
first. `skip` leaves modules or files out; `timeout` limits each one, 60
seconds by default.
""".
-spec app(atom(), options()) -> ok | {skip, string()}.
app(App, Options) ->
    _ = application:load(App),
    {ok, Modules} = application:get_key(App, modules),
    checked([{module, Module} || Module <- Modules], Options).

-doc #{equiv => files(Files, #{})}.
-spec files([file:filename_all()]) -> ok | {skip, string()}.
files(Files) ->
    files(Files, #{}).

-doc "Run the examples in Markdown files, as `app/2` does for modules.".
-spec files([file:filename_all()], options()) -> ok | {skip, string()}.
files(Files, Options) ->
    checked([{file, File} || File <- Files], Options).

checked(Units, Options) ->
    case available() of
        false ->
            {skip, "ct_doctest needs OTP 29 or later"};
        true ->
            Results = run(Units, Options),
            case [Unit || {Unit, {failed, _}} <- Results] of
                [] ->
                    ok;
                Failed ->
                    _ = [io:put_chars(Output) || {_, {failed, Output}} <- Results],
                    erlang:error({doctest_failed, Failed})
            end
    end.

-doc "Whether this OTP has `ct_doctest`.".
-spec available() -> boolean().
available() ->
    code:ensure_loaded(ct_doctest) =:= {module, ct_doctest}.

-doc """
Run each unit not in `skip` and return its outcome: `{passed, Examples}`,
`none` when it has no examples to run, or `{failed, Output}` with what
`ct_doctest` printed.
""".
-spec run([unit()], options()) -> [{unit(), outcome()}].
run(Units, Options) ->
    Skip = [skipped(Name) || Name <- maps:get(skip, Options, [])],
    Timeout = maps:get(timeout, Options, ?TIMEOUT),
    [{Unit, outcome(Unit, Timeout)} || Unit <- Units, not lists:member(key(Unit), Skip)].

-doc """
The units that passed, the examples they ran, the units with no examples and
the units that failed.
""".
-spec summary([{unit(), outcome()}]) ->
    {non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()}.
summary(Results) ->
    {
        length([ok || {_, {passed, _}} <- Results]),
        lists:sum([Examples || {_, {passed, Examples}} <- Results]),
        length([ok || {_, none} <- Results]),
        length([ok || {_, {failed, _}} <- Results])
    }.

skipped(Module) when is_atom(Module) -> {module, Module};
skipped(File) -> {file, unicode:characters_to_list(File)}.

key({module, Module}) -> {module, Module};
key({file, File}) -> {file, unicode:characters_to_list(File)}.

outcome(Unit, Timeout) ->
    Collector = proctor_doctest_io:start(),
    Ref = make_ref(),
    Self = self(),
    {Pid, Monitor} = spawn_monitor(fun() ->
        true = group_leader(Collector, self()),
        Self ! {Ref, examples(Unit)}
    end),
    Result =
        receive
            {Ref, Answer} ->
                receive
                    {'DOWN', Monitor, process, Pid, _} -> Answer
                end;
            {'DOWN', Monitor, process, Pid, Reason} ->
                {raised, exit, Reason}
        after Timeout ->
            true = exit(Pid, kill),
            true = demonitor(Monitor, [flush]),
            receive
                {Ref, _} -> ok
            after 0 -> ok
            end,
            {raised, timeout, Timeout}
        end,
    Output = proctor_doctest_io:stop(Collector),
    judged(Unit, Result, Output).

examples({module, Module}) ->
    attempt(fun() -> ct_doctest:module(Module, [{verbose, true}]) end);
examples({file, File}) ->
    attempt(fun() ->
        ct_doctest:file(File, [{verbose, true}, {parser, fun ?MODULE:markdown/1}])
    end).

-doc """
The Erlang code blocks in Markdown text, the parser `files/1,2` gives
`ct_doctest`.

`ct_doctest`'s own parser stops at inline HTML such as `<p align="center">`;
this one reads past it, so a README with HTML still has its examples run.
""".
-spec markdown(unicode:unicode_binary()) -> [unicode:unicode_binary()].
markdown(Text) ->
    code_blocks(shell_docs_markdown:parse_md(Text, #{allow_html => true})).

code_blocks(Ast) when is_list(Ast) ->
    lists:append([code_blocks(Item) || Item <- Ast]);
code_blocks({pre, [], [{code, Attrs, [Code]}]}) when is_binary(Code) ->
    case lists:member(~"language-erlang", classes(Attrs)) of
        true -> [Code];
        false -> []
    end;
code_blocks({_Tag, _Attrs, Content}) ->
    code_blocks(Content);
code_blocks(_Other) ->
    [].

classes(Attrs) ->
    case proplists:get_value(class, Attrs, ~"language-erlang") of
        Class when is_binary(Class) -> string:split(Class, ~" ", all);
        _ -> []
    end.

attempt(Run) ->
    try Run() of
        Result -> {returned, Result}
    catch
        Class:Reason:Stack -> {raised, Class, {Reason, Stack}}
    end.

judged(_Unit, {returned, {error, _}}, _Output) ->
    none;
judged(_Unit, {returned, _}, Output) ->
    case passed(Output) of
        0 -> none;
        Examples -> {passed, Examples}
    end;
judged(Unit, {raised, Class, Reason}, Output) ->
    {failed, [
        io_lib:format("~n== doc examples failed: ~ts~n", [label(Unit)]),
        Output,
        reason(Class, Reason)
    ]}.

reason(error, {{N, errors}, _Stack}) when is_integer(N) ->
    io_lib:format("~b failed~n", [N]);
reason(timeout, Timeout) ->
    io_lib:format("did not finish in ~b ms~n", [Timeout]);
reason(Class, Reason) ->
    io_lib:format("~p: ~tp~n", [Class, Reason]).

passed(Output) ->
    length([
        Line
     || Line <- lines(Output), string:find(Line, "ct_doctest(verbose): passed block") =/= nomatch
    ]).

lines(Output) ->
    string:split(Output, "\n", all).

label({module, Module}) -> atom_to_list(Module);
label({file, File}) -> File.
