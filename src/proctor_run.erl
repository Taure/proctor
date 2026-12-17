-module(proctor_run).
-moduledoc false.

-export([plan/3, announce/1, measured/2, record/3, format_error/1]).

-export_type([run/0]).

-define(TIMINGS, "proctor.timings").

-type run() :: #{
    kind := proctor_timings:kind(),
    index := pos_integer(),
    count := pos_integer(),
    units := [proctor_plan:unit()],
    chosen := [proctor_plan:unit()],
    weights := proctor_plan:weights(),
    timed := non_neg_integer(),
    digest := string(),
    file := file:filename(),
    timings := proctor_timings:timings(),
    record := boolean()
}.

-spec plan(proctor_timings:kind(), [proctor_plan:unit()], rebar_state:t()) ->
    {ok, run()} | {error, {module(), term()}}.
plan(Kind, Units, State) ->
    {Args, _} = rebar_state:command_parsed_args(State),
    File = proplists:get_value(timings, rebar_state:get(State, proctor, []), ?TIMINGS),
    maybe
        {ok, {Index, Count}} ?= shard(proplists:get_value(shard, Args, "1/1")),
        ok ?= commas(Units),
        {ok, Timings} ?= proctor_timings:load(filename:join(rebar_dir:root_dir(State), File)),
        Known = maps:with(Units, proctor_timings:known(Kind, Timings)),
        Weights = proctor_plan:weights(Units, Known),
        Plan = proctor_plan:split(Weights, Count),
        {ok, #{
            kind => Kind,
            index => Index,
            count => Count,
            units => Units,
            chosen => lists:nth(Index, Plan),
            weights => Weights,
            timed => map_size(Known),
            digest => proctor_plan:digest(Plan),
            file => File,
            timings => Timings,
            record => proplists:get_value(record, Args, false) =:= true
        }}
    else
        {error, {shard, _} = Reason} -> {error, {?MODULE, Reason}};
        {error, {comma, _} = Reason} -> {error, {?MODULE, Reason}};
        {error, Reason} -> {error, {?MODULE, {timings, File, Reason}}}
    end.

-spec announce(run()) -> run | skip.
announce(#{units := [], kind := Kind}) ->
    rebar_api:info("proctor: no ~ts found", [noun(Kind)]),
    skip;
announce(#{chosen := [], index := Index, count := Count, kind := Kind}) ->
    rebar_api:info("proctor: shard ~b/~b has no ~ts", [Index, Count, noun(Kind)]),
    skip;
announce(#{index := Index, count := Count, units := Units, chosen := Chosen} = Run) ->
    #{kind := Kind, digest := Digest} = Run,
    rebar_api:info("proctor: shard ~b/~b, ~b of ~b ~ts, ~ts, plan ~ts", [
        Index, Count, length(Chosen), length(Units), noun(Kind), estimate(Run), Digest
    ]),
    rebar_api:info("proctor: running ~ts", [lists:join(", ", Chosen)]),
    run.

-spec measured(proctor_timings:kind(), rebar_state:t()) -> file:filename().
measured(Kind, State) ->
    File = filename:join([rebar_dir:base_dir(State), "proctor", atom_to_list(Kind) ++ ".measured"]),
    ok = filelib:ensure_dir(File),
    _ = file:delete(File),
    File.

-spec record(run(), file:filename(), rebar_state:t()) -> ok | {error, {module(), term()}}.
record(#{kind := Kind, units := Units, chosen := Chosen, file := File} = Run, Measured, State) ->
    #{timings := Timings} = Run,
    maybe
        {ok, Found} ?= proctor_timings:load(Measured),
        Names = proctor_timings:known(Kind, Found),
        Taken =
            #{
                Unit => maps:get(named(Kind, Unit), Names)
             || Unit <- Chosen, is_map_key(named(Kind, Unit), Names)
            },
        Merged = proctor_timings:merge(Kind, Units, Taken, Timings),
        ok ?= proctor_timings:save(filename:join(rebar_dir:root_dir(State), File), Merged),
        rebar_api:info("proctor: recorded ~b of ~b ~ts in ~ts", [
            map_size(Taken), length(Chosen), noun(Kind), File
        ])
    else
        {error, Reason} -> {error, {?MODULE, {timings, File, Reason}}}
    end.

-spec format_error(term()) -> iolist().
format_error({shard, Value}) ->
    io_lib:format("--shard takes Index/Count with Index from 1 to Count, such as 2/4. Got ~ts", [
        Value
    ]);
format_error({comma, Unit}) ->
    io_lib:format("Cannot run ~ts: rebar3 splits names on commas", [Unit]);
format_error({timings, File, Reason}) ->
    io_lib:format("Cannot use the timings file ~ts: ~0tp", [File, Reason]).

shard(Value) ->
    case proctor_plan:shard(Value) of
        {ok, Shard} -> {ok, Shard};
        error -> {error, {shard, Value}}
    end.

commas(Units) ->
    case [Unit || Unit <- Units, lists:member($,, Unit)] of
        [] -> ok;
        [Unit | _] -> {error, {comma, Unit}}
    end.

estimate(#{timed := 0}) ->
    "no timings yet";
estimate(#{units := Units, chosen := Chosen, weights := Weights, timed := Timed}) ->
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

named(ct, Unit) -> filename:basename(Unit);
named(eunit, Unit) -> Unit.

noun(ct) -> "suites";
noun(eunit) -> "modules".
