-module(proctor_run).
-moduledoc false.

-export([options/1, tag_options/0, timings/1, plan/4, announce/1, measured/2, times/2, replay/2]).
-export([complete/2, record/3, counted/2, picked/1, measured/3, flaky/3, retried/2, plural/2]).
-export([quarantined/3]).
-export([covered/2, merged/3]).
-export([format_error/1]).
-export([builtin_opts/2]).

-export_type([run/0, scope/0, state/0]).

-define(TIMINGS, "proctor.timings").
-define(SLOWEST, 10).

-type scope() :: all | named.
-type state() :: tuple().

-type run() :: #{
    kind := proctor_timings:kind(),
    scope := scope(),
    index := pos_integer(),
    count := pos_integer(),
    units := [proctor_plan:unit()],
    plan := proctor_plan:plan(),
    chosen := [proctor_plan:unit()],
    weights := proctor_plan:weights(),
    timed := non_neg_integer(),
    digest := string(),
    file := file:filename(),
    timings := proctor_timings:timings(),
    listing := boolean(),
    record := boolean(),
    times := boolean(),
    seed := undefined | proctor_order:seed(),
    only := [string()],
    exclude := [string()],
    retries := 0..10,
    quarantine := [string()]
}.

-spec options(string()) -> [tuple()].
options(Noun) ->
    [
        {shard, undefined, "shard", string,
            "The shard to run, as Index/Count, such as 2/4. Default: 1/1."},
        {record, undefined, "record", boolean,
            "Write the measured " ++ Noun ++ " times to the timings file when the run passes."},
        {times, undefined, "times", boolean,
            "After the run, print for the slowest " ++ Noun ++
                "s the run time and how much of it was inside tests."},
        {seed, undefined, "seed", string,
            "Run in the random order that this seed gives. "
            "The word random picks a seed and prints it."},
        {retries, undefined, "retries", integer,
            "Run the failed tests again, up to this many times. A test that then "
            "passes is reported as flaky, and the run passes. Default: 0."},
        {plan, undefined, "plan", boolean, "Print every shard and the plan id, and run nothing."},
        {expect, undefined, "expect", string, "Fail unless the plan id equals this one."}
    ].

-spec tag_options() -> [tuple()].
tag_options() ->
    [
        {only, undefined, "only", string,
            "Run only the test cases or modules with one of these tags, such as slow,db. "
            "Overrides the exclude list in rebar.config for these tags."},
        {exclude, undefined, "exclude", string,
            "Leave out the test cases or modules with one of these tags, besides those in the "
            "exclude list in rebar.config."}
    ].

-spec timings(state()) ->
    {ok, file:filename(), proctor_timings:timings()} | {error, {module(), term()}}.
timings(State) ->
    maybe
        {ok, File} ?= configured(rebar_state:get(State, proctor, [])),
        {ok, Timings} ?= loaded(File, State),
        {ok, File, Timings}
    end.

-spec plan(proctor_timings:kind(), [proctor_plan:unit()], scope(), state()) ->
    {ok, run()} | {error, {module(), term()}}.
plan(Kind, Units, Scope, State) ->
    {Args, _} = rebar_state:command_parsed_args(State),
    maybe
        {ok, {Index, Count}} ?= shard(proplists:get_value(shard, Args, "1/1")),
        {ok, Seed} ?= seed(proplists:get_value(seed, Args)),
        {ok, Retries} ?= proctor_retry:count(Args),
        ok ?= delimited(Units),
        {ok, File, Timings} ?= timings(State),
        {ok, Only, Exclude} ?= tagged(Args, rebar_state:get(State, proctor, [])),
        {ok, Quarantine} ?= quarantine(rebar_state:get(State, proctor, [])),
        Known = maps:with(Units, proctor_timings:known(Kind, Timings)),
        Weights = proctor_plan:weights(Units, Known),
        Plan = proctor_plan:split(Weights, Count),
        Digest = proctor_plan:digest(Plan),
        ok ?= expected(proplists:get_value(expect, Args), Digest),
        Shard = lists:nth(Index, Plan),
        {ok, #{
            kind => Kind,
            scope => Scope,
            index => Index,
            count => Count,
            units => Units,
            plan => Plan,
            chosen => ordered([Unit || Unit <- Units, lists:member(Unit, Shard)], Seed, Kind),
            weights => Weights,
            timed => map_size(Known),
            digest => Digest,
            file => File,
            timings => Timings,
            listing => proplists:get_value(plan, Args, false) =:= true,
            record => proplists:get_value(record, Args, false) =:= true,
            times => proplists:get_value(times, Args, false) =:= true,
            seed => Seed,
            only => Only,
            exclude => Exclude,
            retries => Retries,
            quarantine => Quarantine
        }}
    else
        {error, _} = Error -> Error
    end.

-spec announce(run()) -> run | skip.
announce(#{listing := true, plan := Plan, count := Count} = Run) ->
    #{kind := Kind, units := Units, weights := Weights, digest := Digest} = Run,
    rebar_api:info("proctor: ~b ~ts in ~b shards, ~ts", [
        length(Units), noun(Kind), Count, estimate(Units, Run)
    ]),
    listed(Plan, 1, Count, Weights),
    capped(lists:max([{total(Shard, Weights), Shard} || Shard <- Plan]), Run),
    rebar_api:info("proctor: plan ~ts", [Digest]),
    skip;
announce(#{units := [], kind := Kind}) ->
    rebar_api:info("proctor: no ~ts found", [noun(Kind)]),
    skip;
announce(#{chosen := [], index := Index, count := Count, kind := Kind}) ->
    rebar_api:info("proctor: shard ~b/~b has no ~ts", [Index, Count, noun(Kind)]),
    skip;
announce(#{index := Index, count := Count, units := Units, chosen := Chosen} = Run) ->
    #{kind := Kind, digest := Digest} = Run,
    rebar_api:info("proctor: shard ~b/~b, ~b of ~b ~ts, ~ts, plan ~ts", [
        Index, Count, length(Chosen), length(Units), noun(Kind), estimate(Chosen, Run), Digest
    ]),
    ok = seeded(Run),
    ok = filtered(Run),
    ok = held(Run),
    rebar_api:info("proctor: running ~ts", [lists:join(", ", Chosen)]),
    run.

-spec measured(proctor_timings:kind(), state()) -> file:filename().
measured(Kind, State) ->
    measured(Kind, ".measured", State).

-doc "A cleared file under `_build/test/proctor` for the measurements of a run.".
-spec measured(proctor_timings:kind(), string(), state()) -> file:filename().
measured(Kind, Suffix, State) ->
    File = filename:join(dir(State), atom_to_list(Kind) ++ Suffix),
    ok = filelib:ensure_dir(File),
    ok = proctor_timings:clear(File),
    File.

-doc "Names the flaky tests of a run and writes them to `_build/test/proctor`.".
-spec flaky(run(), [string()], state()) -> ok.
flaky(#{kind := Kind}, Flaky, State) ->
    case proctor_retry:written(report(Kind, ".flaky", State), Flaky) of
        ok ->
            ok;
        {error, Reason} ->
            rebar_api:warn("proctor: cannot write the flaky tests to ~ts: ~0tp", [
                dir(State), Reason
            ])
    end,
    case Flaky of
        [] ->
            ok;
        [_ | _] ->
            rebar_api:warn(
                "proctor: ~ts passed when run again. They are flaky:~ts",
                [plural(length(Flaky), "failed test"), [["\n  ", Name] || Name <- Flaky]]
            ),
            _ = [
                rebar_api:console(
                    "::warning title=Flaky test::~ts failed and then passed when run again", [
                        proctor_retry:escaped(Name)
                    ]
                )
             || os:getenv("GITHUB_ACTIONS") =:= "true", Name <- Flaky
            ],
            ok
    end.

-doc """
Names the failed tests of a run that the quarantine held, writes them to
`_build/test/proctor`, and keeps a run that passed only for them from
recording timings.
""".
-spec quarantined(run(), [string()], state()) -> run().
quarantined(#{kind := Kind} = Run, Held, State) ->
    case proctor_retry:written(report(Kind, ".quarantined", State), Held) of
        ok ->
            ok;
        {error, Reason} ->
            rebar_api:warn("proctor: cannot write the quarantined tests to ~ts: ~0tp", [
                dir(State), Reason
            ])
    end,
    case Held of
        [] ->
            Run;
        [_ | _] ->
            rebar_api:warn(
                "proctor: ~ts failed and ~ts quarantined, so the run passes:~ts",
                [
                    plural(length(Held), "test"),
                    case Held of
                        [_] -> "is";
                        _ -> "are"
                    end,
                    [["\n  ", Name] || Name <- Held]
                ]
            ),
            _ = [
                rebar_api:console(
                    "::warning title=Quarantined test::~ts failed and is quarantined", [
                        proctor_retry:escaped(Name)
                    ]
                )
             || os:getenv("GITHUB_ACTIONS") =:= "true", Name <- Held
            ],
            unrecorded(Run)
    end.

unrecorded(#{record := true} = Run) ->
    rebar_api:info("proctor: no timings recorded, quarantined tests failed", []),
    Run#{record := false};
unrecorded(Run) ->
    Run.

-doc "A count and a noun, such as 1 failed test or 2 failed tests.".
-spec plural(non_neg_integer(), string()) -> string().
plural(1, Noun) -> "1 " ++ Noun;
plural(Count, Noun) -> integer_to_list(Count) ++ " " ++ Noun ++ "s".

-doc "A run that passed only when failed tests ran again records no timings.".
-spec retried(run(), {{ok, term()} | {error, term()}, {ok, term()} | {error, term()}}) -> run().
retried(#{record := true} = Run, {{error, _}, {ok, _}}) ->
    rebar_api:info(
        "proctor: no timings recorded, the run passed only when failed tests ran again", []
    ),
    Run#{record := false};
retried(Run, _Results) ->
    Run.

-doc """
Before a retry, keeps a copy of the coverage data of the runs so far: rebar3
writes the data of the retry alone over it. `none` without coverage.
""".
-spec covered(proctor_timings:kind(), state()) -> none | file:filename().
covered(Kind, State) ->
    {Args, _} = rebar_state:command_parsed_args(State),
    Data = coverdata(Kind, State),
    Enabled =
        proplists:get_value(cover, Args, false) =:= true orelse
            rebar_state:get(State, cover_enabled, false) =:= true,
    case Enabled andalso filelib:is_regular(Data) of
        true ->
            Aside = Data ++ ".before",
            {ok, _} = file:copy(Data, Aside),
            Aside;
        false ->
            none
    end.

-doc "After a retry, joins the coverage data kept by `covered/2` with that of the retry.".
-spec merged(none | file:filename(), proctor_timings:kind(), state()) -> ok.
merged(none, _Kind, _State) ->
    ok;
merged(Aside, Kind, State) ->
    Data = coverdata(Kind, State),
    _ = cover:start(),
    ok = cover:import(Aside),
    _ = [ok = cover:import(Data) || filelib:is_regular(Data)],
    ok = cover:export(Data),
    _ = file:delete(Aside),
    ok.

coverdata(Kind, State) ->
    filename:join([rebar_dir:base_dir(State), "cover", atom_to_list(Kind) ++ ".coverdata"]).

-spec times(run(), file:filename()) -> ok.
times(#{times := false}, _Measured) ->
    ok;
times(#{kind := Kind}, Measured) ->
    case proctor_timings:detail(Measured) of
        {ok, Detail} when map_size(Detail) > 0 ->
            Rows = lists:reverse(
                lists:sort([
                    {Wall, Unit, Inside, Tests}
                 || {_, Unit} := {Wall, Inside, Tests} <- Detail
                ])
            ),
            rebar_api:info("proctor: ~b ~ts ran for ~ts, ~ts of it outside the tests", [
                length(Rows),
                noun(Kind),
                brief(lists:sum([Wall || {Wall, _, _, _} <- Rows])),
                brief(lists:sum([outside(Wall, Inside) || {Wall, _, Inside, _} <- Rows]))
            ]),
            rebar_api:console("~ts", [cells(["run", "in tests", "outside", "tests"], "")]),
            _ = [rebar_api:console("~ts", [row(Row)]) || Row <- lists:sublist(Rows, ?SLOWEST)],
            rest(length(Rows) - ?SLOWEST, Kind);
        _ ->
            rebar_api:info("proctor: no ~ts were measured", [noun(Kind)])
    end.

-spec replay(run(), {ok, term()} | {error, term()}) -> ok.
replay(#{seed := Seed}, {error, _}) when is_integer(Seed) ->
    rebar_api:info("proctor: this run failed in the order of --seed ~b", [Seed]);
replay(_Run, _Result) ->
    ok.

-spec complete(run(), {ok, [string()]} | {error, proctor_files:unreadable()}) ->
    ok | {error, {module(), term()}}.
complete(#{kind := Kind, units := Units}, {ok, Found}) ->
    case Found -- planned(Kind, Units) of
        [] -> ok;
        Missed -> {error, {?MODULE, {unplanned, Kind, Missed}}}
    end;
complete(_Run, {error, Reason}) ->
    {error, {?MODULE, Reason}}.

-spec record(run(), file:filename(), state()) -> ok | {error, {module(), term()}}.
record(#{record := false}, _Measured, _State) ->
    ok;
record(#{kind := Kind, chosen := Chosen, file := File} = Run, Measured, State) ->
    #{timings := Timings} = Run,
    maybe
        {ok, Found} ?= proctor_timings:load(Measured),
        All = proctor_timings:known(Kind, Found),
        Emptied = emptied(Measured),
        Old = proctor_timings:known(Kind, Timings),
        Taken =
            #{
                Unit => maps:get(named(Kind, Unit), All)
             || Unit <- Chosen,
                is_map_key(named(Kind, Unit), All),
                not (lists:member(named(Kind, Unit), Emptied) andalso is_map_key(Unit, Old))
            },
        Merged = proctor_timings:merge(Kind, kept(Run), Taken, Timings),
        ok ?= proctor_timings:save(filename:join(rebar_dir:root_dir(State), File), Merged),
        rebar_api:info("proctor: recorded ~b of ~b ~ts in ~ts", [
            map_size(Taken), length(Chosen), noun(Kind), File
        ])
    else
        {error, Reason} -> {error, {?MODULE, {timings, File, Reason}}}
    end.

-doc """
After a run with tags, says how many test cases they left out. A run with
`--only` that left every test case out fails when it is the only shard: no
other shard can hold one, so a tag is misspelt or names nothing in the
suites run.
""".
-spec counted(run(), file:filename()) -> ok | {error, {module(), term()}}.
counted(#{only := [], exclude := []}, _Measured) ->
    ok;
counted(#{only := Only, count := Count}, Measured) ->
    Counts = maps:values(proctor_timings:counts(Measured)),
    Kept = lists:sum([Number || {Number, _} <- Counts]),
    Left = lists:sum([Number || {_, Number} <- Counts]),
    rebar_api:info("proctor: ~b of ~b test cases left out by tag", [Left, Kept + Left]),
    case {Only, Kept} of
        {[_ | _], 0} when Count =:= 1 ->
            {error, {?MODULE, {unmatched, Only}}};
        {[_ | _], 0} ->
            rebar_api:warn("proctor: no test case in this shard has the tags in --only", []);
        _ ->
            ok
    end.

-spec format_error(term()) -> iolist().
format_error({shard, Value}) ->
    io_lib:format(
        "--shard takes Index/Count with Index from 1 to Count and Count up to 1024, "
        "such as 2/4. Got ~ts",
        [Value]
    );
format_error({seed, Value}) ->
    io_lib:format("--seed takes a whole number from 0 to 4294967295, or random. Got ~0tp", [Value]);
format_error({both, Tags}) when is_list(Tags) ->
    io_lib:format("--only and --exclude both name ~ts", [lists:join(", ", Tags)]);
format_error({unmatched, Only}) when is_list(Only) ->
    io_lib:format(
        "No test case or module has the tags in --only (~ts). Check their spelling, "
        "or what is run",
        [lists:join(", ", Only)]
    );
format_error({name, Unit}) ->
    io_lib:format("Cannot run ~0tp: a name cannot hold a comma or a control character", [Unit]);
format_error({timings, File, Reason}) ->
    io_lib:format("Cannot use the timings file ~ts: ~0tp", [File, Reason]);
format_error(config) ->
    "The proctor entry in rebar.config must be a list such as "
    "[{timings, \"proctor.timings\"}, {exclude, [bench]}, {quarantine, [\"a_SUITE:case\"]}], "
    "with atoms for tags and strings for quarantined tests.";
format_error({expect, Expected, Digest}) ->
    io_lib:format(
        "The plan is ~ts but --expect says ~ts. This job sees other suites, modules, "
        "timings or shard count than the job that made the plan.",
        [Digest, Expected]
    );
format_error({unplanned, Kind, Missed}) when is_list(Missed) ->
    io_lib:format(
        "These ~ts were built but are in no shard, so their tests did not run: ~ts. "
        "Please report this at https://github.com/Taure/proctor/issues",
        [noun(Kind), lists:join(", ", Missed)]
    );
format_error({unreadable, Dir, Reason}) ->
    io_lib:format("Cannot read ~ts: ~0tp", [Dir, Reason]).

configured(Config) when is_list(Config) ->
    case {proplists:get_value(timings, Config, ?TIMINGS), excluded(Config), quarantine(Config)} of
        {[Char | _] = File, {ok, _}, {ok, _}} when is_integer(Char) -> {ok, File};
        _ -> {error, {?MODULE, config}}
    end;
configured(_) ->
    {error, {?MODULE, config}}.

shard(Value) ->
    case proctor_plan:shard(Value) of
        {ok, Shard} -> {ok, Shard};
        error -> {error, {?MODULE, {shard, Value}}}
    end.

%% Tags name test cases of Common Test and EUnit modules. An exclude list in
%% rebar.config gives way to --only, as a tag asked for by name is meant to
%% run.
tagged(Args, Config) ->
    case picked(Args) of
        true -> {ok, [], []};
        false -> chosen(Args, Config)
    end.

-doc "Whether a run names its groups or test cases, which then run whatever their tags.".
-spec picked(proplists:proplist()) -> boolean().
picked(Args) ->
    proplists:is_defined(group, Args) orelse proplists:is_defined(testcase, Args).

chosen(Args, Config) ->
    maybe
        {ok, Default} ?= excluded(Config),
        Only = given(proplists:get_value(only, Args)),
        Exclude = given(proplists:get_value(exclude, Args)),
        [] ?= [Tag || Tag <- Only, lists:member(Tag, Exclude)],
        {ok, Only, lists:usort([Tag || Tag <- Default, not lists:member(Tag, Only)] ++ Exclude)}
    else
        [_ | _] = Both -> {error, {?MODULE, {both, Both}}};
        {error, _} = Invalid -> Invalid
    end.

excluded(Config) when is_list(Config) ->
    case proplists:get_value(exclude, Config, []) of
        Tags when is_list(Tags) ->
            Names = [atom_to_list(Tag) || Tag <- Tags, is_atom(Tag)],
            case length(Names) =:= length(Tags) of
                true -> {ok, Names};
                false -> {error, {?MODULE, config}}
            end;
        _ ->
            {error, {?MODULE, config}}
    end;
excluded(_Config) ->
    {error, {?MODULE, config}}.

quarantine(Config) when is_list(Config) ->
    case proctor_quarantine:entries(proplists:get_value(quarantine, Config, [])) of
        {ok, Entries} -> {ok, Entries};
        error -> {error, {?MODULE, config}}
    end;
quarantine(_Config) ->
    {error, {?MODULE, config}}.

given(undefined) ->
    [];
given(Value) ->
    lists:usort([Tag || Part <- string:lexemes(Value, ","), Tag <- [string:trim(Part)], Tag =/= ""]).

seed(undefined) ->
    {ok, undefined};
seed(Value) ->
    case proctor_order:seed(Value) of
        {ok, random} -> {ok, proctor_order:pick()};
        {ok, Seed} -> {ok, Seed};
        error -> {error, {?MODULE, {seed, Value}}}
    end.

ordered(Units, undefined, _Kind) -> Units;
ordered(Units, Seed, Kind) -> proctor_order:shuffle(Units, Seed, Kind).

filtered(#{only := Only, exclude := Exclude, kind := Kind}) ->
    _ = [
        rebar_api:info("proctor: only ~ts tagged ~ts", [items(Kind), lists:join(", ", Only)])
     || Only =/= []
    ],
    _ = [
        rebar_api:info("proctor: leaving out ~ts tagged ~ts", [
            items(Kind), lists:join(", ", Exclude)
        ])
     || Exclude =/= []
    ],
    ok.

held(#{quarantine := []}) ->
    ok;
held(#{quarantine := Quarantine}) ->
    rebar_api:info("proctor: quarantined, run but not failing the run: ~ts", [
        lists:join(", ", Quarantine)
    ]).

items(ct) -> "test cases";
items(eunit) -> "modules".

seeded(#{seed := undefined}) ->
    ok;
seeded(#{seed := Seed}) ->
    rebar_api:info("proctor: random order, repeat it with --seed ~b", [Seed]).

delimited(Units) ->
    case
        [
            Unit
         || Unit <- Units,
            string:lexemes([$a, $, | Unit] ++ ",a", ",") =/= ["a", Unit, "a"] orelse
                [] =/= [Char || Char <- Unit, Char < $\s orelse Char =:= 127]
        ]
    of
        [] -> ok;
        [Unit | _] -> {error, {?MODULE, {name, Unit}}}
    end.

loaded(File, State) ->
    case proctor_timings:load(filename:join(rebar_dir:root_dir(State), File)) of
        {ok, Timings} -> {ok, Timings};
        {error, Reason} -> {error, {?MODULE, {timings, File, Reason}}}
    end.

expected(undefined, _Digest) -> ok;
expected(Digest, Digest) -> ok;
expected(Expected, Digest) -> {error, {?MODULE, {expect, Expected, Digest}}}.

listed([], _Index, _Count, _Weights) ->
    ok;
listed([Units | Plan], Index, Count, Weights) ->
    rebar_api:info("proctor: shard ~b/~b, ~b units, ~ts: ~ts", [
        Index, Count, length(Units), span(total(Units, Weights)), lists:join(", ", Units)
    ]),
    listed(Plan, Index + 1, Count, Weights).

capped({Millis, [Unit]}, #{count := Count, kind := Kind, timings := Timings}) when
    Count > 1, is_map_key({Kind, Unit}, Timings)
->
    rebar_api:info(
        "proctor: ~ts takes ~ts and is the longest shard on its own. "
        "More shards will not shorten the run",
        [Unit, span(Millis)]
    );
capped(_Longest, _Run) ->
    ok.

outside(Wall, Inside) ->
    max(0, Wall - Inside).

row({Wall, Unit, Inside, Tests}) ->
    cells([brief(Wall), brief(Inside), brief(outside(Wall, Inside)), integer_to_list(Tests)], Unit).

cells(Cells, Unit) ->
    [[string:pad(Cell, 9, leading), "  "] || Cell <- Cells] ++ [Unit].

rest(More, Kind) when More > 0 ->
    rebar_api:console("~ts", [io_lib:format("and ~b more ~ts", [More, noun(Kind)])]);
rest(_More, _Kind) ->
    ok.

%% Suites that tags left with nothing to run: the 0 they took is no time to
%% put in the place of one measured when they ran.
-spec emptied(file:filename()) -> [proctor_plan:unit()].
emptied(Measured) ->
    [Unit || {ct, Unit} := {0, Left} <- proctor_timings:counts(Measured), Left > 0].

planned(ct, Units) -> [filename:basename(Unit) || Unit <- Units];
planned(eunit, Units) -> Units ++ lists:append([proctor_files:paired(Unit) || Unit <- Units]).

kept(#{scope := all, units := Units}) ->
    Units;
kept(#{scope := named, units := Units, kind := Kind, timings := Timings}) ->
    Units ++ maps:keys(proctor_timings:known(Kind, Timings)).

estimate(_Units, #{timed := 0}) ->
    "no timings yet";
estimate(Chosen, #{units := Units, weights := Weights, timed := Timed}) ->
    io_lib:format("about ~ts of ~ts~ts", [
        span(total(Chosen, Weights)), span(total(Units, Weights)), untimed(length(Units) - Timed)
    ]).

untimed(0) -> "";
untimed(Count) -> io_lib:format(" (~b without a timing)", [Count]).

total(Units, Weights) ->
    lists:sum([maps:get(Unit, Weights) || Unit <- Units]).

span(Millis) when Millis < 60000 ->
    io_lib:format("~bs", [(Millis + 500) div 1000]);
span(Millis) ->
    Seconds = (Millis + 500) div 1000,
    io_lib:format("~bm ~bs", [Seconds div 60, Seconds rem 60]).

brief(Millis) when Millis < 10000 ->
    io_lib:format("~.1fs", [Millis / 1000]);
brief(Millis) ->
    span(Millis).

named(ct, Unit) -> filename:basename(Unit);
named(eunit, Unit) -> Unit.

dir(State) ->
    filename:join(rebar_dir:base_dir(State), "proctor").

report(Kind, Suffix, State) ->
    filename:join(dir(State), atom_to_list(Kind) ++ Suffix).

noun(ct) -> "suites";
noun(eunit) -> "modules".

-spec builtin_opts(ct | eunit, state()) -> [term()].
builtin_opts(Name, State) ->
    providers:opts(builtin(Name, State)).

%% A global plugin is set up before rebar3 adds its own providers.
builtin(Name, State) ->
    case providers:get_provider(Name, rebar_state:providers(State)) of
        not_found ->
            {ok, Built} = init(Name, State),
            providers:get_provider(Name, rebar_state:providers(Built));
        Provider ->
            Provider
    end.

init(ct, State) -> rebar_prv_common_test:init(State);
init(eunit, State) -> rebar_prv_eunit:init(State).
