-module(proctor_prv_doctest).
-moduledoc false.

-export([init/1, do/1, format_error/1]).

-spec init(proctor_run:state()) -> {ok, proctor_run:state()}.
init(State) ->
    Provider = providers:create([
        {name, doctest},
        {namespace, proctor},
        {module, ?MODULE},
        {bare, true},
        {deps, [{default, compile}]},
        {example, "rebar3 proctor doctest"},
        {short_desc, "Run the examples in the documentation"},
        {desc,
            "Runs the shell sessions in -moduledoc and -doc text of every module of the "
            "project, and in its Markdown docs, with OTP's ct_doctest."},
        {opts, [
            {verbose, $v, "verbose", boolean, "Print the output of every module and file."}
        ]}
    ]),
    {ok, rebar_state:add_provider(State, Provider)}.

-spec do(proctor_run:state()) -> {ok, proctor_run:state()} | {error, term()}.
do(State) ->
    case proctor_doctest:available() of
        false ->
            {error, {?MODULE, otp}};
        true ->
            {Args, _} = rebar_state:command_parsed_args(State),
            Config = rebar_state:get(State, proctor, []),
            ok = rebar_paths:set_paths([deps, plugins], State),
            Apps = rebar_state:project_apps(State),
            Ebins = [rebar_app_info:ebin_dir(App) || App <- Apps],
            ok = code:add_pathsa(Ebins),
            Units =
                [{module, Module} || Ebin <- Ebins, Module <- modules(Ebin), is_atom(Module)] ++
                    [{file, File} || File <- files(Config, State)],
            Options = #{skip => proplists:get_value(doctest_skip, Config, [])},
            Results = proctor_doctest:run(Units, Options),
            reported(Results, proplists:get_value(verbose, Args, false), State)
    end.

-spec format_error(term()) -> iolist().
format_error(otp) ->
    "rebar3 proctor doctest runs on ct_doctest, which OTP 29 added.";
format_error({failed, Count}) when is_integer(Count) ->
    io_lib:format("the doc examples of ~ts failed", [proctor_run:plural(Count, "module or file")]).

reported(Results, Verbose, State) ->
    _ = [rebar_api:console("~ts", [Output]) || {_, {failed, Output}} <- Results],
    _ = [
        rebar_api:console("~ts: ~p", [label(Unit), Outcome])
     || Verbose, {Unit, Outcome} <- Results
    ],
    {Passed, Examples, None, Failed} = proctor_doctest:summary(Results),
    rebar_api:info(
        "proctor: doc examples: ~b passed (~ts), ~b without examples, ~b failed",
        [
            Passed,
            proctor_run:plural(Examples, "block"),
            None,
            Failed
        ]
    ),
    case Failed of
        0 -> {ok, State};
        _ -> {error, {?MODULE, {failed, Failed}}}
    end.

label({module, Module}) -> atom_to_list(Module);
label({file, File}) -> File.

modules(Ebin) ->
    lists:append([
        proplists:get_value(modules, Keys, [])
     || App <- filelib:wildcard(filename:join(Ebin, "*.app")),
        {ok, [{application, _, Keys}]} <- [file:consult(App)],
        is_list(Keys)
    ]).

files(Config, State) ->
    Root = filename:join([Part || Part <- filename:split(rebar_dir:root_dir(State)), Part =/= "."]),
    Shown =
        case file:get_cwd() of
            {ok, Root} -> [];
            _ -> [Root]
        end,
    Named =
        case proplists:get_value(doctest_files, Config) of
            undefined -> extras(rebar_state:get(State, ex_doc, []));
            Files -> Files
        end,
    [
        Path
     || File <- Named,
        is_list(File) orelse is_binary(File),
        Path <- [filename:join(Shown ++ [File])],
        string:equal(filename:extension(Path), ".md"),
        filelib:is_regular(Path)
    ].

extras(ExDoc) ->
    case proplists:get_value(extras, ExDoc) of
        undefined -> ["README.md"];
        Extras -> [extra(Extra) || Extra <- Extras]
    end.

extra({File, _Options}) -> File;
extra(File) -> File.
