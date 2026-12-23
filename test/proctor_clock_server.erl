-module(proctor_clock_server).
-behaviour(gen_server).

-export([start_link/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start_link(Test) ->
    gen_server:start_link(?MODULE, Test, []).

init(Test) ->
    _ = proctor_clock:send_after(1000, self(), beat),
    {ok, {Test, 0}}.

handle_call(_, _From, State) ->
    {reply, ok, State}.

handle_cast(_, State) ->
    {noreply, State}.

handle_info(beat, {Test, N}) ->
    Test ! {beat, N + 1},
    _ = proctor_clock:send_after(1000, self(), beat),
    {noreply, {Test, N + 1}}.
