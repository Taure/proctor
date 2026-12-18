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
        {opts, proctor_run:options("module") ++ providers:opts(EUnit)}
    ]),
    {ok, rebar_state:add_provider(State, Provider)}.

-spec do(rebar_state:t()) -> {ok, rebar_state:t()} | {error, term()}.
do(State) ->
    {Args, _} = rebar_state:command_parsed_args(State),
    maybe
        ok ?= refuse(?SELECTORS, Args),
        ok ?= configured(rebar_state:get(State, eunit_tests, [])),
        {ok, Scope, Units} ?= units(proplists:get_value(module, Args), State),
        {ok, Run} ?= proctor_run:plan(eunit, Units, Scope, State),
        run(proctor_run:announce(Run), Run, State)
    end.

-spec format_error(term()) -> iolist().
format_error({selector, Key}) ->
    io_lib:format("proctor splits modules only and does not take --~ts. Use rebar3 eunit.", [Key]);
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
    Apps = rebar_state:project_apps(State),
    Sources = [
        {
            proctor_files:relative(filename:join(dir(App), unicode:characters_to_list(Dir)), Root),
            rebar_dir:recursive(rebar_app_info:opts(App), Dir)
        }
     || App <- Apps, Dir <- rebar_dir:src_dirs(rebar_app_info:opts(App), ["src"])
    ],
    Tests = [proctor_files:relative(filename:join(dir(App), "test"), Root) || App <- Apps],
    Found = proctor_files:modules(
        Root, lists:usort(Sources), lists:usort(["test" | Tests]), pattern(State)
    ),
    case Found of
        {ok, Units} -> {ok, all, Units};
        {error, Reason} -> {error, {proctor_run, Reason}}
    end;
units(Modules, _State) ->
    Named = lists:usort(string:lexemes(Modules, ",")),
    {ok, named, proctor_files:single(Named)}.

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
