-module(proctor_retry).
-moduledoc """
Runs failed tests again and names the flaky ones.

A test that fails and then passes when it is run again is flaky. The run
passes, and the test is named: in the output, in a file under
`_build/test/proctor` and, on GitHub Actions, as a warning on the run.

Common Test names its failed test cases in the `retry.spec` that rebar3 writes
to its log directory. For EUnit, `m:proctor_listener` writes each failed test
to a file beside its measurements, one per line: the module, a space and the
test.
""".

-include_lib("kernel/include/file.hrl").
-include("proctor_retry.hrl").

-export([count/1, names/1, failed/1, note/3, notes/1, rerun/1]).
-export([flaky/2, unseen/3, written/3, escaped/1, format_error/1]).

-define(LIMIT, 10).

-doc "Reads `--retries`: how many times failed tests run again, from 0 to 10.".
-spec count(proplists:proplist()) -> {ok, 0..?LIMIT} | {error, {module(), term()}}.
count(Args) ->
    case proplists:get_value(retries, Args, 0) of
        Count when is_integer(Count), Count >= 0, Count =< ?LIMIT -> {ok, Count};
        Count -> {error, {?MODULE, {retries, Count}}}
    end.

-doc """
Names the test cases of the terms of a Common Test retry spec, as
`Suite:Case`, with the groups between them as `Suite:Outer/Inner:Case`.
""".
-spec names([term()]) -> [string()].
names(Terms) ->
    lists:usort(lists:append([named(Term) || Term <- Terms])).

-doc "Reads the test cases that a Common Test retry spec names, or `none` when there is none.".
-spec failed(file:filename_all()) -> {ok, [string()]} | none.
failed(Spec) ->
    case file:consult(Spec) of
        {ok, Terms} ->
            case names(Terms) of
                [] -> none;
                Names -> {ok, Names}
            end;
        {error, _} ->
            none
    end.

-doc "Adds an EUnit test to a file of failed or passed tests.".
-spec note(file:filename_all(), string(), string()) -> ok | {error, term()}.
note(File, Module, Test) ->
    case unicode:characters_to_binary([Module, $\s, Test, $\n]) of
        Line when is_binary(Line) -> file:write_file(File, Line, [append]);
        _ -> {error, {undecodable, Module, Test}}
    end.

-doc "Reads a file of failed or passed tests, as `{Module, Test}`.".
-spec notes(file:filename_all()) -> [{string(), string()}].
notes(File) ->
    case file:read_file(File) of
        {ok, Content} ->
            lists:usort([
                split(Text)
             || Line <- binary:split(Content, ~"\n", [global, trim_all]),
                Text <- [unicode:characters_to_list(Line)],
                is_list(Text)
            ]);
        {error, _} ->
            []
    end.

-doc """
The modules to run again for EUnit failures, or `none` when a failure is not
known to belong to a module.
""".
-spec rerun([{string(), string()}]) -> {ok, [string()]} | none.
rerun([]) ->
    none;
rerun(Failures) ->
    case lists:member("", [Module || {Module, _} <- Failures]) of
        true -> none;
        false -> {ok, lists:usort([Module || {Module, _} <- Failures])}
    end.

-doc """
The EUnit failures a rerun did not run, given what it saw pass and fail. A
test is seen by its name; a cancelled one when its module ran again.
""".
-spec unseen([{string(), string()}], [{string(), string()}], [{string(), string()}]) ->
    [{string(), string()}].
unseen(Failing, Passed, Failed) ->
    Ran = Passed ++ Failed,
    [Test || {Module, Name} = Test <- Failing, not seen(Test, Module, Name, Ran)].

-doc "The tests that failed first and were seen to pass on a retry.".
-spec flaky([Test], [Test]) -> [Test].
flaky(First, Passed) ->
    [Test || Test <- First, lists:member(Test, Passed)].

-doc "Writes the flaky tests to `Kind.flaky` in `Dir`, or removes that file when there are none.".
-spec written(ct | eunit, [string()], file:filename_all()) -> ok | {error, term()}.
written(Kind, [], Dir) ->
    case file:delete(file(Kind, Dir)) of
        {error, enoent} -> ok;
        Deleted -> Deleted
    end;
written(Kind, Flaky, Dir) ->
    File = file(Kind, Dir),
    maybe
        ok ?= filelib:ensure_dir(File),
        ok ?= plain(file:read_link_info(File)),
        file:write_file(File, [[Name, $\n] || Name <- Flaky])
    end.

-doc """
A test name as the text of a GitHub Actions workflow command: `%`, a carriage
return and a line feed are escaped, so a name cannot start a command of its
own.
""".
-spec escaped(string()) -> string().
escaped(Name) ->
    lists:append([escape(Char) || Char <- Name]).

-spec format_error(term()) -> iolist().
format_error({failed_on_retry, Names}) when is_list(Names) ->
    io_lib:format(
        "These tests passed the first time and failed when run again, so the run fails: ~ts",
        [lists:join(", ", Names)]
    );
format_error({not_rerun, Names}) when is_list(Names) ->
    io_lib:format(
        "These failed tests were not seen to run again, so the run fails: ~ts",
        [lists:join(", ", Names)]
    );
format_error({retries, Count}) ->
    io_lib:format("--retries takes a whole number from 0 to ~b. Got ~0tp", [?LIMIT, Count]).

named({cases, _Dir, Suite, Cases}) ->
    [joined([Suite], Case) || Case <- listed(Cases)];
named({groups, _Dir, Suite, Groups, {cases, Cases}}) ->
    [
        joined([Suite, lists:join("/", [name(Group) || Group <- path(Groups)])], Case)
     || Case <- listed(Cases)
    ];
named(_Term) ->
    [].

path({Group, _Properties}) -> [Group];
path({Group, _Properties, [Inner]}) -> [Group | path(Inner)];
path(_Groups) -> [].

joined(Parts, Case) ->
    unicode:characters_to_list(lists:join(":", [name(Part) || Part <- Parts ++ [Case]])).

listed(Cases) when is_list(Cases) -> Cases;
listed(Case) -> [Case].

name(Name) when is_atom(Name) -> atom_to_list(Name);
name(Name) -> Name.

split(Line) ->
    case string:split(Line, " ") of
        [Module, Test] -> {Module, Test};
        [Module] -> {Module, ""}
    end.

plain({ok, #file_info{type = regular}}) -> ok;
plain({ok, #file_info{}}) -> {error, not_a_file};
plain({error, enoent}) -> ok;
plain({error, _} = Error) -> Error.

seen(Test, Module, Name, Ran) ->
    lists:member(Test, Ran) orelse
        (lists:suffix(?CANCELLED, Name) andalso lists:keymember(Module, 1, Ran)).

escape($%) -> "%25";
escape($\r) -> "%0D";
escape($\n) -> "%0A";
escape(Char) -> [Char].

file(Kind, Dir) ->
    filename:join(Dir, atom_to_list(Kind) ++ ".flaky").
