-module(proctor_prv_eunit).
-moduledoc false.

-export([init/1, do/1, format_error/1]).

-define(SELECTORS, [app, application, dir, file, suite, test, generator]).
-define(PATTERN, "^(?!\\._).*\\.erl$").

-spec init(proctor_run:state()) -> {ok, proctor_run:state()}.
init(State) ->
    EUnit = providers:get_provider(eunit, rebar_state:providers(State)),
    Provider = providers:create([
        {name, eunit},
        {namespace, proctor},
        {module, ?MODULE},
        {bare, true},
        {deps, [{default, lock}]},
        {profiles, [test]},
        {example, "rebar3 proctor eunit --shard 2/4"},
        {short_desc, "Run one shard of the EUnit modules"},
        {desc,
            "Splits the EUnit modules into shards of about equal run time "
            "and runs one of them. Takes the options of rebar3 eunit as well."},
        {opts, proctor_run:options("module") ++ proctor_run:tag_options() ++ providers:opts(EUnit)}
    ]),
    {ok, rebar_state:add_provider(State, Provider)}.

-spec do(proctor_run:state()) -> {ok, proctor_run:state()} | {error, term()}.
do(State) ->
    {Args, _} = rebar_state:command_parsed_args(State),
    maybe
        ok ?= refuse(?SELECTORS, Args),
        ok ?= configured(rebar_state:get(State, eunit_tests, [])),
        ok ?= recordable(Args),
        {ok, Scope, Units} ?= units(proplists:get_value(module, Args), State),
        {ok, Planned} ?= proctor_run:plan(eunit, Units, Scope, State),
        {ok, Run} ?= tagged(Planned, State),
        run(proctor_run:announce(Run), Run, State)
    else
        {error, _} = Error -> Error
    end.

-spec format_error(term()) -> iolist().
format_error({selector, Key}) ->
    io_lib:format("proctor splits modules only and does not take --~ts. Use rebar3 eunit.", [Key]);
format_error(record) ->
    "proctor does not take --record with --only or --exclude: "
    "the timings would not be those of every module.";
format_error(eunit_tests) ->
    "proctor cannot split the eunit_tests set in rebar.config. Use rebar3 eunit.".

run(skip, Run, State) ->
    ok = proctor_run:flaky(Run, [], State),
    {ok, State};
run(run, #{chosen := Chosen, record := Record, times := Times} = Run, State) ->
    #{retries := Retries, quarantine := Quarantine} = Run,
    {Args, Rest} = rebar_state:command_parsed_args(State),
    Modules = {module, lists:append(lists:join(",", Chosen))},
    Measured = proctor_run:measured(eunit, State),
    Notes = Retries > 0 orelse Quarantine =/= [],
    Options = reported(
        Record orelse Times orelse Notes,
        [{file, Measured}, {notes, Notes}],
        Args,
        rebar_state:get(State, eunit_opts, [])
    ),
    Narrowed = rebar_state:command_parsed_args(
        rebar_state:set(State, eunit_opts, Options),
        {lists:keystore(module, 1, Args, Modules), Rest}
    ),
    First = rebar_prv_eunit:do(Narrowed),
    ok = proctor_run:times(Run, Measured),
    ok = proctor_run:replay(Run, First),
    {Retried, Flaky, Failing} = retried(First, Run, Measured, State),
    {Result, Held} = held(Retried, Failing, Run, State),
    ok = proctor_run:flaky(Run, Flaky, State),
    Kept = proctor_run:quarantined(Run, Held, State),
    Recorded = proctor_run:retried(Kept, {First, Result}),
    maybe
        {ok, _} = Passed ?= Result,
        ok ?= complete(Run, State),
        ok ?= proctor_run:record(Recorded, Measured, State),
        Passed
    end.

retried({error, _} = Failed, #{retries := Retries}, Measured, State) when Retries > 0 ->
    Failures = proctor_retry:notes(failed(Measured)),
    case proctor_retry:rerun(Failures) of
        {ok, Modules} ->
            again(Failures, Failures, Modules, Retries, [], State);
        none ->
            rebar_api:warn("proctor: EUnit named no failed test to run again", []),
            {Failed, [], Failures}
    end;
retried({error, _} = Failed, _Run, Measured, _State) ->
    {Failed, [], proctor_retry:notes(failed(Measured))};
retried(Result, _Run, _Measured, _State) ->
    {Result, [], []}.

%% The quarantine holds a failed run only when the listener named a module
%% for every failed test and the list holds each of them.
held({error, {rebar_prv_eunit, _}} = Result, Failing, #{quarantine := [_ | _] = Quarantine}, State) ->
    case proctor_retry:rerun(Failing) of
        {ok, _} ->
            case proctor_quarantine:held(eunit, Quarantine, names(Failing)) of
                {ok, Held} -> {{ok, State}, Held};
                none -> {Result, []}
            end;
        none ->
            {Result, []}
    end;
held(Result, _Failing, _Run, _State) ->
    {Result, []}.

%% A failed test passes only when the listener saw it pass on a retry: a
%% rerun that passes without running it proves nothing. A test that passed
%% before and fails on a retry fails the run.
again(First, Failing, Modules, Left, Seen, State) ->
    {Args, Rest} = rebar_state:command_parsed_args(State),
    Measured = proctor_run:measured(eunit, ".retried", State),
    Options = reported(
        true, [{file, Measured}, {notes, true}], Args, rebar_state:get(State, eunit_opts, [])
    ),
    rebar_api:info("proctor: running ~ts again: ~ts", [
        proctor_run:plural(length(Failing), "failed test"), lists:join(", ", names(Failing))
    ]),
    Again = rebar_state:command_parsed_args(
        rebar_state:set(State, eunit_opts, Options),
        {lists:keystore(module, 1, Args, {module, lists:append(lists:join(",", Modules))}), Rest}
    ),
    Aside = proctor_run:covered(eunit, State),
    Result = rebar_prv_eunit:do(Again),
    ok = proctor_run:merged(Aside, eunit, State),
    Passed = proctor_retry:notes(passed(Measured)),
    Failures = proctor_retry:notes(failed(Measured)),
    Unseen = proctor_retry:unseen(Failing, Passed, Failures),
    Now = ((Failing -- Unseen) -- Failures) ++ Seen,
    Flaky = names(proctor_retry:flaky(First, Now)),
    case {Unseen, Failures -- Failing, Result, proctor_retry:rerun(Failures)} of
        {[_ | _], _, _, _} ->
            {{error, {proctor_retry, {not_rerun, names(Unseen)}}}, Flaky, []};
        {[], [_ | _] = New, _, _} ->
            {{error, {proctor_retry, {failed_on_retry, names(New)}}}, Flaky, []};
        {[], [], {ok, _}, _} ->
            {Result, Flaky, []};
        {[], [], {error, _}, {ok, Next}} when Left > 1 ->
            again(First, Failures, Next, Left - 1, Now, State);
        {[], [], {error, _}, _} ->
            {Result, Flaky, Failures}
    end.

passed(Measured) ->
    Measured ++ ".passed".

failed(Measured) ->
    Measured ++ ".failed".

names(Failures) ->
    [Module ++ ":" ++ Test || {Module, Test} <- Failures].

complete(#{scope := named}, _State) ->
    ok;
complete(#{scope := all} = Run, State) ->
    Apps = rebar_state:project_apps(State),
    Pattern = pattern(State),
    Extras = filename:join([rebar_dir:base_dir(State), "extras", "test"]),
    Matched = [{filename:join(rebar_app_info:out_dir(App), "test"), Pattern} || App <- Apps],
    Compiled = [rebar_app_info:ebin_dir(App) || App <- Apps],
    proctor_run:complete(Run, proctor_files:tested(Compiled, [{Extras, Pattern} | Matched])).

refuse([], _Args) ->
    ok;
refuse([Key | Keys], Args) ->
    case proplists:is_defined(Key, Args) of
        true -> {error, {?MODULE, {selector, Key}}};
        false -> refuse(Keys, Args)
    end.

configured([]) -> ok;
configured(_) -> {error, {?MODULE, eunit_tests}}.

units(undefined, State) ->
    Root = rebar_dir:root_dir(State),
    {Sources, Tests} = places(State),
    case proctor_files:modules(Root, Sources, Tests, pattern(State)) of
        {ok, Units} -> {ok, all, Units};
        {error, Reason} -> {error, {proctor_run, Reason}}
    end;
units(Modules, _State) ->
    Named = lists:usort(string:lexemes(Modules, ",")),
    {ok, named, proctor_files:single(Named)}.

places(State) ->
    Root = rebar_dir:root_dir(State),
    Apps = rebar_state:project_apps(State),
    Sources = [
        {
            proctor_files:relative(filename:join(dir(App), proctor_files:text(Dir)), Root),
            rebar_dir:recursive(rebar_app_info:opts(App), Dir)
        }
     || App <- Apps, Dir <- rebar_dir:src_dirs(rebar_app_info:opts(App), ["src"])
    ],
    Tests = [proctor_files:relative(filename:join(dir(App), "test"), Root) || App <- Apps],
    {lists:usort(Sources), lists:usort(["test" | Tests])}.

recordable(Args) ->
    Tagged = proplists:is_defined(only, Args) orelse proplists:is_defined(exclude, Args),
    case proplists:get_value(record, Args, false) =:= true andalso Tagged of
        true -> {error, {?MODULE, record}};
        false -> ok
    end.

%% Tags act inside the shard: a module they leave out is still planned, and
%% keeps its place and its timing.
tagged(#{only := [], exclude := []} = Run, _State) ->
    {ok, Run};
tagged(#{listing := true} = Run, _State) ->
    {ok, Run};
tagged(#{chosen := Chosen, only := Only, exclude := Exclude, count := Count} = Run, State) ->
    {Sources, Tests} = places(State),
    case proctor_files:sources(rebar_dir:root_dir(State), Sources, Tests) of
        {ok, Located} ->
            Read = [{Unit, tags(Unit, Located)} || Unit <- Chosen],
            Kept = [Unit || {Unit, Tags} <- Read, proctor_tags:runs(Tags, Only, Exclude)],
            Matched = [
                Unit
             || {Unit, Tags} <- Read, Tags =/= malformed, proctor_tags:runs(Tags, Only, Exclude)
            ],
            rebar_api:info("proctor: ~b of ~b modules left out by tag~ts", [
                length(Chosen) - length(Kept), length(Chosen), named(Chosen -- Kept)
            ]),
            case {Matched, Only} of
                {[], [_ | _]} when Count =:= 1 ->
                    {error, {proctor_run, {unmatched, Only}}};
                {[], [_ | _]} ->
                    rebar_api:warn("proctor: no module in this shard has the tags in --only", []),
                    {ok, Run#{chosen := Kept}};
                _ ->
                    {ok, Run#{chosen := Kept}}
            end;
        {error, Reason} ->
            {error, {proctor_run, Reason}}
    end.

named([]) -> "";
named(Units) -> [": ", lists:join(", ", Units)].

tags(Unit, Located) ->
    proctor_tags:joined([
        proctor_tags:read(File)
     || Module <- [Unit | proctor_files:paired(Unit)], File <- maps:get(Module, Located, [])
    ]).

pattern(State) ->
    rebar_state:get(State, eunit_test_regex, ?PATTERN).

dir(App) ->
    proctor_files:text(rebar_app_info:dir(App)).

reported(false, _Listener, _Args, Options) ->
    Options;
reported(true, Listener, Args, Options) ->
    Report = {report, {proctor_listener, Listener}},
    Plain =
        lists:keymember(report, 1, Options) orelse lists:member(verbose, Options) orelse
            proplists:get_value(verbose, Args, false),
    Profile = lists:member(profile, Options) orelse proplists:get_value(profile, Args, false),
    case {Plain, Profile} of
        {true, _} -> [Report | Options];
        {false, true} -> [no_tty, {report, {eunit_progress, [colored, profile]}}, Report | Options];
        {false, _} -> [no_tty, {report, {eunit_progress, [colored]}}, Report | Options]
    end.
