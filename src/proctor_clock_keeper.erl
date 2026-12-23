-module(proctor_clock_keeper).
-moduledoc false.
-behaviour(gen_server).

-export([ensure/0, start/1, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(TABLE, proctor_clock).

-type monitors() :: #{pid() => reference()}.

-spec ensure() -> ok.
ensure() ->
    case whereis(?MODULE) of
        undefined ->
            case gen_server:start({local, ?MODULE}, ?MODULE, [], []) of
                {ok, _} -> ok;
                {error, {already_started, _}} -> ok
            end;
        _ ->
            ok
    end.

-spec start(pid()) -> ok.
start(Owner) ->
    ok = ensure(),
    gen_server:call(?MODULE, {start, Owner}, infinity).

-spec stop(pid()) -> ok.
stop(Owner) ->
    ok = ensure(),
    gen_server:call(?MODULE, {stop, Owner}, infinity).

-spec init([]) -> {ok, monitors()}.
init([]) ->
    Init = whereis(init),
    true = is_pid(Init) andalso group_leader(Init, self()),
    _ = ets:new(?TABLE, [named_table, public, ordered_set, {read_concurrency, true}]),
    {ok, #{}}.

-spec handle_call({start | stop, pid()}, gen_server:from(), monitors()) ->
    {reply, ok, monitors()}.
handle_call({start, Owner}, _From, Monitors) ->
    ok = forget(Owner),
    true = ets:insert(?TABLE, [
        {{now, Owner}, {erlang:monotonic_time(), erlang:time_offset()}},
        {{member, Owner}, Owner}
    ]),
    {reply, ok, watch(Owner, Monitors)};
handle_call({stop, Owner}, _From, Monitors) ->
    ok = forget(Owner),
    {reply, ok, unwatch(Owner, Monitors)}.

-spec handle_cast(term(), monitors()) -> {noreply, monitors()}.
handle_cast(_, Monitors) ->
    {noreply, Monitors}.

-spec handle_info(term(), monitors()) -> {noreply, monitors()}.
handle_info({'DOWN', _, process, Owner, _}, Monitors) when is_pid(Owner) ->
    ok = forget(Owner),
    {noreply, maps:remove(Owner, Monitors)};
handle_info(_, Monitors) ->
    {noreply, Monitors}.

forget(Owner) ->
    true = ets:delete(?TABLE, {now, Owner}),
    true = ets:match_delete(?TABLE, {{member, '_'}, Owner}),
    true = ets:match_delete(?TABLE, {{ref, '_'}, {timer, Owner, '_', '_'}}),
    true = ets:match_delete(?TABLE, {{timer, Owner, '_', '_'}, '_'}),
    ok.

watch(Owner, Monitors) when is_map_key(Owner, Monitors) ->
    Monitors;
watch(Owner, Monitors) ->
    Monitors#{Owner => monitor(process, Owner)}.

unwatch(Owner, Monitors) ->
    case Monitors of
        #{Owner := Ref} ->
            true = demonitor(Ref, [flush]),
            maps:remove(Owner, Monitors);
        #{} ->
            Monitors
    end.
