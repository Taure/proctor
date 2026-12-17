-module(proctor_listener).
-moduledoc """
An EUnit listener that measures how long each module takes.

Add it with `{report, {proctor_listener, File}}` in the EUnit options. Each
finished module adds a line to `File` in the format of `m:proctor_timings`.
EUnit reports a module that holds a single test as that test, so both forms
are measured.
`rebar3 proctor eunit --record` installs it on its own.
""".

-behaviour(eunit_listener).

-export([start/0, start/1]).
-export([init/1, handle_begin/3, handle_end/3, handle_cancel/3, terminate/2]).

-type state() :: #{file := file:filename_all(), current := none | {term(), string(), integer()}}.

-doc false.
-spec start() -> pid().
start() ->
    start("proctor.measured").

-doc false.
-spec start(file:filename_all()) -> pid().
start(File) ->
    eunit_listener:start(?MODULE, File).

-doc false.
-spec init(file:filename_all()) -> state().
init(File) ->
    receive
        {start, _Reference} -> #{file => File, current => none}
    end.

-doc false.
-spec handle_begin(group | test, proplists:proplist(), state()) -> state().
handle_begin(_Kind, Data, #{current := none} = State) ->
    case proplists:get_value(desc, Data) of
        <<"module '", Quoted/binary>> ->
            started(unicode:characters_to_list(string:trim(Quoted, trailing, "'")), Data, State);
        _ ->
            State
    end;
handle_begin(_Kind, _Data, State) ->
    State.

-spec started(string() | tuple(), proplists:proplist(), state()) -> state().
started(Module, Data, State) when is_list(Module) ->
    Start = erlang:monotonic_time(millisecond),
    State#{current := {proplists:get_value(id, Data), Module, Start}};
started(_Undecodable, _Data, State) ->
    State.

-doc false.
-spec handle_end(group | test, proplists:proplist(), state()) -> state().
handle_end(_Kind, Data, #{file := File, current := {Id, Module, Start}} = State) ->
    case proplists:get_value(id, Data) of
        Id ->
            Millis = erlang:monotonic_time(millisecond) - Start,
            _ = proctor_timings:append(File, eunit, Module, Millis),
            State#{current := none};
        _ ->
            State
    end;
handle_end(_Kind, _Data, State) ->
    State.

-doc false.
-spec handle_cancel(group | test, proplists:proplist(), state()) -> state().
handle_cancel(_Kind, Data, #{current := {Id, _, _}} = State) ->
    case proplists:get_value(id, Data) of
        Id -> State#{current := none};
        _ -> State
    end;
handle_cancel(_Kind, _Data, State) ->
    State.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_Result, _State) ->
    ok.
