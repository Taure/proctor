-module(proctor_prv_merge).
-moduledoc false.

-export([init/1, do/1, format_error/1]).

-spec init(proctor_run:state()) -> {ok, proctor_run:state()}.
init(State) ->
    Provider = providers:create([
        {name, merge},
        {namespace, proctor},
        {module, ?MODULE},
        {bare, true},
        {deps, []},
        {example, "rebar3 proctor merge shard-1.timings shard-2.timings"},
        {short_desc, "Join the timings files that shards recorded"},
        {desc,
            "Takes the timings files that the jobs of one commit wrote with --record "
            "and writes their changes into the timings file of this checkout."},
        {opts, []}
    ]),
    {ok, rebar_state:add_provider(State, Provider)}.

-spec do(proctor_run:state()) -> {ok, proctor_run:state()} | {error, term()}.
do(State) ->
    {Args, Rest} = rebar_state:command_parsed_args(State),
    Files = proplists:get_all_values(task, Args) ++ Rest,
    maybe
        ok ?= given(Files),
        {ok, File, Base} ?= proctor_run:timings(State),
        {ok, Recorded} ?= loaded(Files),
        Merged = proctor_timings:combine(Base, Recorded),
        ok ?= saved(File, Merged, State),
        rebar_api:info("proctor: merged ~b files into ~ts, ~b timings changed", [
            length(Files), File, changed(Base, Merged)
        ]),
        {ok, State}
    else
        {error, _} = Error -> Error
    end.

-spec format_error(term()) -> iolist().
format_error(files) ->
    "proctor merge takes the timings files that the shards recorded, "
    "such as rebar3 proctor merge shard-1.timings shard-2.timings";
format_error({empty, File}) ->
    io_lib:format("~ts is missing or holds no timings, so it was not merged", [File]).

given([]) -> {error, {?MODULE, files}};
given(_) -> ok.

loaded([]) ->
    {ok, []};
loaded([File | Files]) ->
    maybe
        {ok, Timings} ?= proctor_timings:load(File),
        true ?= map_size(Timings) > 0,
        {ok, Rest} ?= loaded(Files),
        {ok, [Timings | Rest]}
    else
        false -> {error, {?MODULE, {empty, File}}};
        {error, {_, _}} = Error -> Error;
        {error, Reason} -> {error, {proctor_run, {timings, File, Reason}}}
    end.

saved(File, Timings, State) ->
    case proctor_timings:save(filename:join(rebar_dir:root_dir(State), File), Timings) of
        ok -> ok;
        {error, Reason} -> {error, {proctor_run, {timings, File, Reason}}}
    end.

changed(Base, Merged) ->
    length([Key || Key := Millis <- Merged, maps:get(Key, Base, none) =/= Millis]) +
        length([Key || Key := _ <- Base, not is_map_key(Key, Merged)]).
