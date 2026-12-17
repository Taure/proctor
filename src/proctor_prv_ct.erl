-module(proctor_prv_ct).
-moduledoc false.

-export([init/1, do/1, format_error/1]).

-define(SELECTORS, [spec, dir, suite, group, testcase]).

-spec init(rebar_state:t()) -> {ok, rebar_state:t()}.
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
        {opts, proctor_run:options("suite") ++ providers:opts(Ct)}
    ]),
    {ok, rebar_state:add_provider(State, Provider)}.

-spec do(rebar_state:t()) -> {ok, rebar_state:t()} | {error, term()}.
do(State) ->
    {Args, _} = rebar_state:command_parsed_args(State),
    Root = rebar_dir:root_dir(State),
    maybe
        {ok, Options} ?= effective(Args, rebar_state:get(State, ct_opts, [])),
        ok ?= refuse([spec, retry], Args),
        ok ?= refuse([spec, group, testcase], Options),
        {ok, Defaults} ?= found(proctor_files:suites(Root, defaults(State, Root))),
        {ok, Units} ?=
            units(listed(suite, Args, Options), listed(dir, Args, Options), Defaults, Root),
        {ok, Run} ?= proctor_run:plan(ct, Units, scope(Args, Options), State),
        run(proctor_run:announce(Run), Run, Options, State)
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
format_error(dirs) ->
    "Only a single directory may be given together with suites.".

run(skip, _Run, _Options, State) ->
    {ok, State};
run(run, #{chosen := Chosen, record := Record} = Run, Options, State) ->
    {Args, Rest} = rebar_state:command_parsed_args(State),
    Suites = {suite, lists:append(lists:join(",", Chosen))},
    Measured = proctor_run:measured(ct, State),
    Narrowed = rebar_state:command_parsed_args(
        rebar_state:set(State, ct_opts, hooked(Record, Measured, without([suite, dir], Options))),
        {[Suites | without([suite, dir], Args)], Rest}
    ),
    maybe
        {ok, _} = Passed ?= rebar_prv_common_test:do(Narrowed),
        ok ?= complete(Run, State),
        ok ?= proctor_run:record(Run, Measured, State),
        Passed
    end.

complete(#{scope := named}, _State) ->
    ok;
complete(#{scope := all} = Run, State) ->
    Dirs = [
        filename:join(rebar_app_info:out_dir(App), "test")
     || App <- rebar_state:project_apps(State)
    ],
    Extras = filename:join([rebar_dir:base_dir(State), "extras", "test"]),
    proctor_run:complete(Run, proctor_files:built([Extras | Dirs])).

effective(Args, Options) when is_list(Options) ->
    case selected(Args) of
        true -> {ok, without(?SELECTORS, Options)};
        false -> {ok, Options}
    end;
effective(_Args, _Options) ->
    {error, {?MODULE, ct_opts}}.

scope(Args, Options) ->
    case selected(Args) orelse selected(Options) of
        true -> named;
        false -> all
    end.

selected(Options) ->
    [] =/= [Key || Key <- ?SELECTORS, proplists:is_defined(Key, Options)].

refuse([], _Options) ->
    ok;
refuse([Key | Keys], Options) ->
    case proplists:get_value(Key, Options, false) of
        false -> refuse(Keys, Options);
        _ -> {error, {?MODULE, Key}}
    end.

found({ok, Units}) -> {ok, Units};
found({error, Reason}) -> {error, {proctor_run, Reason}}.

units(undefined, undefined, Defaults, _Root) ->
    {ok, Defaults};
units(undefined, Dirs, _Defaults, Root) ->
    found(proctor_files:suites(Root, [proctor_files:relative(Dir, Root) || Dir <- Dirs]));
units(Suites, undefined, Defaults, Root) ->
    {ok, lists:usort([resolved(proctor_files:relative(Suite, Root), Defaults) || Suite <- Suites])};
units(Suites, [Dir], _Defaults, Root) ->
    {ok, lists:usort([proctor_files:relative(filename:join(Dir, Suite), Root) || Suite <- Suites])};
units(_Suites, _Dirs, _Defaults, _Root) ->
    {error, {?MODULE, dirs}}.

resolved(Suite, Defaults) ->
    case [Unit || Unit <- Defaults, filename:basename(Unit) =:= Suite] of
        [Unit | _] -> Unit;
        [] -> Suite
    end.

defaults(State, Root) ->
    Tests = [
        proctor_files:relative(
            filename:join(unicode:characters_to_list(rebar_app_info:dir(App)), "test"), Root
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
    [filename:rootname(unicode:characters_to_list(name(Name)), ".erl") || Name <- Names].

name(Name) when is_atom(Name) -> atom_to_list(Name);
name(Name) -> Name.

hooked(false, _Measured, Options) ->
    Options;
hooked(true, Measured, Options) ->
    Hooks = proplists:get_value(ct_hooks, Options, []),
    lists:keystore(ct_hooks, 1, Options, {ct_hooks, Hooks ++ [{proctor_cth, Measured}]}).

without(Keys, Options) ->
    [Option || Option <- Options, not lists:member(key(Option), Keys)].

key({Key, _}) -> Key;
key(Other) -> Other.
