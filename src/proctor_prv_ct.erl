-module(proctor_prv_ct).
-moduledoc false.

-export([init/1, do/1, format_error/1]).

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
        {opts, [
            {shard, undefined, "shard", string,
                "The shard to run, as Index/Count, such as 2/4. Default: 1/1."},
            {record, undefined, "record", boolean,
                "Write the measured suite times to the timings file when the run passes."}
            | providers:opts(Ct)
        ]}
    ]),
    {ok, rebar_state:add_provider(State, Provider)}.

-spec do(rebar_state:t()) -> {ok, rebar_state:t()} | {error, term()}.
do(State) ->
    {Args, _} = rebar_state:command_parsed_args(State),
    Options = rebar_state:get(State, ct_opts, []),
    maybe
        ok ?= refuse(spec, Args ++ Options),
        ok ?= refuse(retry, Args),
        {ok, Units} ?= units(listed(suite, Args, Options), listed(dir, Args, Options), State),
        {ok, Run} ?= proctor_run:plan(ct, Units, State),
        run(proctor_run:announce(Run), Run, State)
    end.

-spec format_error(term()) -> iolist().
format_error(spec) ->
    "proctor cannot split a test spec. Use rebar3 ct for specs.";
format_error(retry) ->
    "proctor does not take --retry. Use rebar3 ct --retry.";
format_error(dirs) ->
    "Only a single directory may be given together with suites.".

run(skip, _Run, State) ->
    {ok, State};
run(run, #{chosen := Chosen, record := Record} = Run, State) ->
    {Args, Rest} = rebar_state:command_parsed_args(State),
    Suites = {suite, lists:append(lists:join(",", Chosen))},
    Measured = proctor_run:measured(ct, State),
    Options = hooked(Record, Measured, without([suite, dir], rebar_state:get(State, ct_opts, []))),
    Narrowed = rebar_state:command_parsed_args(
        rebar_state:set(State, ct_opts, Options),
        {[Suites | without([suite, dir], Args)], Rest}
    ),
    case rebar_prv_common_test:do(Narrowed) of
        {ok, _} = Passed when Record -> recorded(proctor_run:record(Run, Measured, State), Passed);
        Result -> Result
    end.

recorded(ok, Passed) -> Passed;
recorded({error, _} = Error, _Passed) -> Error.

refuse(Key, Options) ->
    case proplists:get_value(Key, Options, false) of
        false -> ok;
        _ -> {error, {?MODULE, Key}}
    end.

units(undefined, undefined, State) ->
    Root = rebar_dir:root_dir(State),
    {ok, proctor_files:suites(Root, defaults(State, Root))};
units(undefined, Dirs, State) ->
    Root = rebar_dir:root_dir(State),
    {ok, proctor_files:suites(Root, [proctor_files:relative(Dir, Root) || Dir <- Dirs])};
units(Suites, undefined, _State) ->
    {ok, lists:usort(Suites)};
units(Suites, [Dir], _State) ->
    {ok, lists:usort([filename:join(Dir, Suite) || Suite <- Suites])};
units(_Suites, _Dirs, _State) ->
    {error, {?MODULE, dirs}}.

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
