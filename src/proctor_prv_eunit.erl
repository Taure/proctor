-module(proctor_prv_eunit).
-moduledoc false.

-export([init/1, do/1, format_error/1]).

-define(SELECTORS, [app, application, dir, file, suite, test, generator]).
-define(PATTERN, "^(?!\\._).*\\.erl$").

-spec init(rebar_state:t()) -> {ok, rebar_state:t()}.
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

-spec do(rebar_state:t()) -> {ok, rebar_state:t()} | {error, term()}.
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
    end.

-spec format_error(term()) -> iolist().
format_error({selector, Key}) ->
    io_lib:format("proctor splits modules only and does not take --~ts. Use rebar3 eunit.", [Key]);
format_error(record) ->
    "proctor does not take --record with --only or --exclude: "
    "the timings would not be those of every module.";
format_error(eunit_tests) ->
    "proctor cannot split the eunit_tests set in rebar.config. Use rebar3 eunit.".

run(skip, _Run, State) ->
    {ok, State};
run(run, #{chosen := Chosen, record := Record, times := Times} = Run, State) ->
    {Args, Rest} = rebar_state:command_parsed_args(State),
    Modules = {module, lists:append(lists:join(",", Chosen))},
    Measured = proctor_run:measured(eunit, State),
    Options = reported(Record orelse Times, Measured, Args, rebar_state:get(State, eunit_opts, [])),
    Narrowed = rebar_state:command_parsed_args(
        rebar_state:set(State, eunit_opts, Options),
        {lists:keystore(module, 1, Args, Modules), Rest}
    ),
    Result = rebar_prv_eunit:do(Narrowed),
    ok = proctor_run:times(Run, Measured),
    ok = proctor_run:replay(Run, Result),
    maybe
        {ok, _} = Passed ?= Result,
        ok ?= complete(Run, State),
        ok ?= proctor_run:record(Run, Measured, State),
        Passed
    end.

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
            proctor_files:relative(filename:join(dir(App), unicode:characters_to_list(Dir)), Root),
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
tagged(#{chosen := Chosen, only := Only, exclude := Exclude, count := Count} = Run, State) ->
    {Sources, Tests} = places(State),
    case proctor_files:sources(rebar_dir:root_dir(State), Sources, Tests) of
        {ok, Located} ->
            Kept = [
                Unit
             || Unit <- Chosen, proctor_tags:runs(tags(Unit, Located), Only, Exclude)
            ],
            rebar_api:info("proctor: ~b of ~b modules left out by tag", [
                length(Chosen) - length(Kept), length(Chosen)
            ]),
            case {Kept, Only} of
                {[], [_ | _]} when Count =:= 1 -> {error, {proctor_run, {unmatched, Only}}};
                _ -> {ok, Run#{chosen := Kept}}
            end;
        {error, Reason} ->
            {error, {proctor_run, Reason}}
    end.

tags(Unit, Located) ->
    Found = [
        proctor_tags:read(File)
     || Module <- [Unit | proctor_files:paired(Unit)], File <- maps:get(Module, Located, [])
    ],
    case lists:member(malformed, Found) of
        true -> malformed;
        false -> lists:usort(lists:append(Found))
    end.

pattern(State) ->
    rebar_state:get(State, eunit_test_regex, ?PATTERN).

dir(App) ->
    unicode:characters_to_list(rebar_app_info:dir(App)).

reported(false, _Measured, _Args, Options) ->
    Options;
reported(true, Measured, Args, Options) ->
    Report = {report, {proctor_listener, Measured}},
    Plain =
        lists:keymember(report, 1, Options) orelse lists:member(verbose, Options) orelse
            proplists:get_value(verbose, Args, false),
    Profile = lists:member(profile, Options) orelse proplists:get_value(profile, Args, false),
    case {Plain, Profile} of
        {true, _} -> [Report | Options];
        {false, true} -> [no_tty, {report, {eunit_progress, [colored, profile]}}, Report | Options];
        {false, _} -> [no_tty, {report, {eunit_progress, [colored]}}, Report | Options]
    end.
