-module(proctor_prv_ct).
-moduledoc false.

-export([init/1, do/1, format_error/1]).

-define(SELECTORS, [spec, dir, suite, group, testcase]).

-spec init(proctor_run:state()) -> {ok, proctor_run:state()}.
init(State) ->
    Ct = providers:get_provider(ct, rebar_state:providers(State)),
    Provider = providers:create([
        {name, ct},
        {namespace, proctor},
        {module, ?MODULE},
        {bare, true},
        {deps, [{default, lock}]},
        {profiles, [test]},
        {example, "rebar3 proctor ct --shard 2/4"},
        {short_desc, "Run one shard of the Common Test suites"},
        {desc,
            "Splits the Common Test suites into shards of about equal run time "
            "and runs one of them. Takes the options of rebar3 ct as well."},
        {opts, proctor_run:options("suite") ++ proctor_run:tag_options() ++ providers:opts(Ct)}
    ]),
    {ok, rebar_state:add_provider(State, Provider)}.

-spec do(proctor_run:state()) -> {ok, proctor_run:state()} | {error, term()}.
do(State) ->
    {Args, _} = rebar_state:command_parsed_args(State),
    Root = rebar_dir:root_dir(State),
    maybe
        {ok, Options} ?= effective(Args, rebar_state:get(State, ct_opts, [])),
        ok ?= refuse([spec, retry], Args),
        ok ?= refuse([spec, group, testcase], Options),
        ok ?= recordable(Args),
        ok ?= named_cases(Args),
        {ok, Scope, Units, Built} ?=
            units(listed(suite, Args, Options), listed(dir, Args, Options), State, Root),
        {ok, Run} ?= proctor_run:plan(ct, Units, Scope, State),
        ok ?= unhooked(Run, Options),
        run(proctor_run:announce(Run), Run, Built, Options, State)
    else
        {error, _} = Error -> Error
    end.

-spec format_error(term()) -> iolist().
format_error(spec) ->
    "proctor cannot split a test spec. Use rebar3 ct for specs.";
format_error(retry) ->
    "proctor does not take --retry. Use rebar3 ct --retry.";
format_error(Key) when Key =:= group; Key =:= testcase ->
    io_lib:format("proctor cannot split with ~ts in ct_opts. Give it on the command line.", [Key]);
format_error(ct_opts) ->
    "ct_opts in rebar.config must be a list.";
format_error(record) ->
    "proctor does not take --record with --group, --case, --only or --exclude: "
    "the time would not be that of the whole suite.";
format_error({home, Dir}) ->
    io_lib:format(
        "proctor cannot split the suites in ~ts, the root of an app or of the project. "
        "Use rebar3 ct.",
        [Dir]
    );
format_error(case_tags) ->
    "proctor does not take --group or --case with --only or --exclude: "
    "Common Test runs a named group or test case without asking for the tags "
    "of all of it.";
format_error(hooked) ->
    "proctor ct adds proctor_cth itself. Remove it from ct_hooks in ct_opts, "
    "or run rebar3 ct.";
format_error(dirs) ->
    "Only a single directory may be given together with suites.".

run(skip, Run, _Built, _Options, State) ->
    ok = proctor_run:flaky(Run, [], State),
    {ok, State};
run(run, #{chosen := Chosen} = Run, Built, Options, State) ->
    {Args, Rest} = rebar_state:command_parsed_args(State),
    Suites = {suite, lists:append(lists:join(",", Chosen))},
    Measured = proctor_run:measured(ct, State),
    Spec = spec(Args, Options, State),
    ok = cleared(file:delete(Spec)),
    Narrowed = rebar_state:command_parsed_args(
        rebar_state:set(
            State, ct_opts, hooked(Run, Measured, without([suite, dir], Options))
        ),
        {[Suites | without([suite, dir], Args)], Rest}
    ),
    First = rebar_prv_common_test:do(Narrowed),
    ok = proctor_run:times(Run, Measured),
    ok = proctor_run:replay(Run, First),
    {Retried, Flaky} = retried(First, Run, Spec, Options, State),
    {Result, Held} = held(Retried, Run, Spec, State),
    ok = proctor_run:flaky(Run, Flaky, State),
    Kept = proctor_run:quarantined(Run, Held, State),
    Recorded = proctor_run:retried(Kept, {First, Result}),
    maybe
        {ok, _} = Passed ?= Result,
        ok ?= proctor_run:counted(Run, Measured),
        ok ?= proctor_run:complete(Run, proctor_files:built(Built)),
        ok ?= proctor_run:record(Recorded, Measured, State),
        Passed
    end.

%% rebar3 has Common Test name the failed test cases in this spec, for
%% rebar3 ct --retry, in the log directory.
spec(Args, Options, State) ->
    Logs =
        case {proplists:get_value(logdir, Args), proplists:get_value(logdir, Options)} of
            {undefined, undefined} -> filename:join(rebar_dir:base_dir(State), "logs");
            {undefined, Dir} -> Dir;
            {Dir, _} -> Dir
        end,
    filename:absname(filename:join(Logs, "retry.spec"), rebar_dir:root_dir(State)).

cleared(ok) -> ok;
cleared({error, enoent}) -> ok.

%% The spec of rebar3's cth_retry is trusted only when it names as many test
%% cases as Common Test counted failed and skipped: it leaves out the test
%% cases of a suite skipped before init_per_suite, and names one whose
%% end_per_testcase crashed although it passed.
retried(Failed, #{retries := Retries} = Run, Spec, Options, State) when Retries > 0 ->
    case named(Failed, Spec) of
        {ok, Names} ->
            again(Names, Names, Retries, [], Run, Spec, Options, State);
        none ->
            {Failed, []};
        {unnamed, Counts} ->
            rebar_api:warn(
                "proctor: Common Test counted ~b failed or skipped test cases and named ~b, "
                "so none runs again",
                Counts
            ),
            {Failed, []}
    end;
retried(Result, _Run, _Spec, _Options, _State) ->
    {Result, []}.

%% The quarantine holds a failed run only when Common Test named every test
%% case it counted failed or skipped, and the list holds each of them.
held(Result, #{quarantine := []}, _Spec, _State) ->
    {Result, []};
held(Result, #{quarantine := Quarantine}, Spec, State) ->
    case named(Result, Spec) of
        {ok, Names} ->
            case proctor_quarantine:held(ct, Quarantine, Names) of
                {ok, Held} -> {{ok, State}, Held};
                none -> {Result, []}
            end;
        none ->
            {Result, []};
        {unnamed, Counts} ->
            rebar_api:warn(
                "proctor: Common Test counted ~b failed or skipped test cases and named ~b, "
                "so the quarantine holds none",
                Counts
            ),
            {Result, []}
    end.

named({error, {rebar_prv_common_test, {failures_running_tests, {Failed, Skipped}}}}, Spec) ->
    Names =
        case proctor_retry:failed(Spec) of
            {ok, Found} -> Found;
            none -> []
        end,
    case length(Names) =:= Failed + Skipped of
        true -> {ok, Names};
        false -> {unnamed, [Failed + Skipped, length(Names)]}
    end;
named(_Result, _Spec) ->
    none.

%% A failed test case passes only when the rerun passed, ran exactly the
%% test cases it was given, as the hook counted them, and rebar3 named none
%% of them in a new spec: it names one that returned {skip, _} as well.
again(First, Failing, Left, Seen, Run, Spec, Options, State) ->
    {Args, Rest} = rebar_state:command_parsed_args(State),
    Copy = proctor_run:measured(ct, ".spec", State),
    ok = file:rename(Spec, Copy),
    rebar_api:info("proctor: running ~ts again: ~ts", [
        proctor_run:plural(length(Failing), "failed test case"), lists:join(", ", Failing)
    ]),
    Measured = proctor_run:measured(ct, ".retried", State),
    Again = rebar_state:command_parsed_args(
        rebar_state:set(
            State,
            ct_opts,
            hooked(Run#{record := false, times := true}, Measured, without([suite, dir], Options))
        ),
        {[{spec, Copy} | without([suite, dir, group, testcase], Args)], Rest}
    ),
    Aside = proctor_run:covered(ct, State),
    Result = rebar_prv_common_test:do(Again),
    ok = proctor_run:merged(Aside, ct, State),
    Ran = ran(Measured) =:= length(Failing),
    case {Result, Ran, named(Result, Spec)} of
        {{ok, _}, true, _} ->
            case proctor_retry:failed(Spec) of
                none ->
                    {Result, proctor_retry:flaky(First, Failing ++ Seen)};
                {ok, Named} ->
                    {
                        {error, {proctor_retry, {not_rerun, Named}}},
                        proctor_retry:flaky(First, (Failing -- Named) ++ Seen)
                    }
            end;
        {{ok, _}, false, _} ->
            {{error, {proctor_retry, {not_rerun, Failing}}}, proctor_retry:flaky(First, Seen)};
        {{error, _}, true, {ok, Still}} when Left > 1 ->
            again(First, Still, Left - 1, (Failing -- Still) ++ Seen, Run, Spec, Options, State);
        {{error, _}, true, {ok, Still}} ->
            {Result, proctor_retry:flaky(First, (Failing -- Still) ++ Seen)};
        {{error, _}, _, _} ->
            {Result, proctor_retry:flaky(First, Seen)}
    end.

ran(Measured) ->
    case proctor_timings:detail(Measured) of
        {ok, Detail} -> lists:sum([Tests || _ := {_, _, Tests} <- Detail]);
        {error, _} -> -1
    end.

effective(Args, Options) when is_list(Options) ->
    case selected(Args) of
        true -> {ok, without(?SELECTORS, Options)};
        false -> {ok, Options}
    end;
effective(_Args, _Options) ->
    {error, {?MODULE, ct_opts}}.

selected(Options) ->
    [] =/= [Key || Key <- ?SELECTORS, proplists:is_defined(Key, Options)].

refuse([], _Options) ->
    ok;
refuse([Key | Keys], Options) ->
    case proplists:get_value(Key, Options, false) of
        false -> refuse(Keys, Options);
        _ -> {error, {?MODULE, Key}}
    end.

units(undefined, undefined, State, Root) ->
    found(all, defaults(State, Root), State, Root);
units(undefined, Dirs, State, Root) ->
    found(named, [proctor_files:relative(Dir, Root) || Dir <- Dirs], State, Root);
units(Suites, undefined, State, Root) ->
    maybe
        {ok, all, Defaults, _} ?= units(undefined, undefined, State, Root),
        Units = [resolved(proctor_files:relative(Suite, Root), Defaults) || Suite <- Suites],
        {ok, named, lists:usort(Units), []}
    end;
units(Suites, [Dir], _State, Root) ->
    Units = [proctor_files:relative(filename:join(Dir, Suite), Root) || Suite <- Suites],
    {ok, named, lists:usort(Units), []};
units(_Suites, _Dirs, _State, _Root) ->
    {error, {?MODULE, dirs}}.

recordable(Args) ->
    Narrowed =
        [] =/= [Key || Key <- [group, testcase, only, exclude], proplists:is_defined(Key, Args)],
    case proplists:get_value(record, Args, false) =:= true andalso Narrowed of
        true -> {error, {?MODULE, record}};
        false -> ok
    end.

named_cases(Args) ->
    Tagged = proplists:is_defined(only, Args) orelse proplists:is_defined(exclude, Args),
    case Tagged andalso proctor_run:picked(Args) of
        true -> {error, {?MODULE, case_tags}};
        false -> ok
    end.

%% A proctor_cth of the project's own would take the seed and the tags of
%% this run, or measure a suite with test cases left out for --record.
unhooked(Run, Options) ->
    Hooks = proplists:get_value(ct_hooks, Options, []),
    Own = is_list(Hooks) andalso [] =/= [Hook || Hook <- Hooks, hook_module(Hook) =:= proctor_cth],
    case Own andalso hooked(Run, none, []) =/= [] of
        true -> {error, {?MODULE, hooked}};
        false -> ok
    end.

hook_module(Hook) when is_tuple(Hook), tuple_size(Hook) >= 2 -> element(1, Hook);
hook_module(Hook) -> Hook.

found(Scope, Dirs, State, Root) ->
    Homes = homes(State, Root),
    maybe
        [] ?= [Dir || Dir <- Dirs, lists:keymember(Dir, 1, Homes)],
        Places = [placed(Dir, Homes) || Dir <- Dirs],
        {ok, Units} ?=
            proctor_files:suites(Root, [{Dir, Recursive} || {Dir, Recursive, _} <- Places]),
        {ok, Scope, Units, [Built || {_, _, Built} <- Places]}
    else
        [Dir | _] -> {error, {?MODULE, {home, Dir}}};
        {error, Reason} -> {error, {proctor_run, Reason}}
    end.

homes(State, Root) ->
    Apps = [
        {
            proctor_files:relative(dir(App), Root),
            {configured, rebar_app_info:opts(App)},
            rebar_app_info:out_dir(App)
        }
     || App <- rebar_state:project_apps(State)
    ],
    Compiler = rebar_state:get(State, erlc_compiler, []),
    Extras = filename:join(rebar_dir:base_dir(State), "extras"),
    Apps ++ [{".", {always, proplists:get_value(recursive, Compiler, true)}, Extras}].

placed(Dir, [{Home, Recursion, Built} | Homes]) ->
    case proctor_files:inside(Dir, Home) of
        {ok, Path} -> {Dir, recursive(Recursion, Path), filename:join(Built, Path)};
        error -> placed(Dir, Homes)
    end.

recursive({configured, Opts}, Path) -> rebar_dir:recursive(Opts, Path);
recursive({always, Recursive}, _Path) -> Recursive.

resolved(Suite, Defaults) ->
    case [Unit || Unit <- Defaults, filename:basename(Unit) =:= Suite] of
        [Unit | _] -> Unit;
        [] -> Suite
    end.

defaults(State, Root) ->
    Tests = [
        proctor_files:relative(
            filename:join(dir(App), "test"), Root
        )
     || App <- rebar_state:project_apps(State)
    ],
    lists:usort(["test" | Tests]).

listed(Key, Args, Options) ->
    case proplists:get_value(Key, Args) of
        undefined -> names(proplists:get_value(Key, Options));
        Value -> names(string:lexemes(Value, ","))
    end.

names(undefined) ->
    undefined;
names(Name) when is_atom(Name) ->
    names([Name]);
names([Char | _] = Name) when is_integer(Char) ->
    names([Name]);
names(Names) ->
    [filename:rootname(proctor_files:text(name(Name)), ".erl") || Name <- Names].

name(Name) when is_atom(Name) -> atom_to_list(Name);
name(Name) -> Name.

dir(App) ->
    proctor_files:text(rebar_app_info:dir(App)).

hooked(
    #{record := false, times := false, seed := undefined, only := [], exclude := []},
    _Measured,
    Options
) ->
    Options;
hooked(#{seed := Seed, only := Only, exclude := Exclude}, Measured, Options) ->
    Setting = #{file => Measured, only => Only, exclude => Exclude},
    case Seed of
        undefined -> hook(Setting, Options);
        _ -> hook(Setting#{seed => Seed}, Options)
    end.

hook(Setting, Options) ->
    Hooks = proplists:get_value(ct_hooks, Options, []),
    lists:keystore(ct_hooks, 1, Options, {ct_hooks, Hooks ++ [{proctor_cth, Setting}]}).

without(Keys, Options) ->
    [Option || Option <- Options, not lists:member(key(Option), Keys)].

key({Key, _}) -> Key;
key(Other) -> Other.
