-module(proctor_listener).
-moduledoc """
An EUnit listener that measures how long each module takes.

Add it with `{report, {proctor_listener, File}}` in the EUnit options. Each
finished module adds a line to `File` in the format of `m:proctor_timings`.
The time EUnit reports for the tests of the module goes to `File.tests` and
their number to `File.count`; the rest of the run time is setup and cleanup.
EUnit reports a module that holds a single test as that test, so both forms
are measured.
`rebar3 proctor eunit --record` installs it on its own.
""".

-behaviour(eunit_listener).

-export([start/1]).
-export([init/1, handle_begin/3, handle_end/3, handle_cancel/3, terminate/2]).

-type state() :: #{
    file := file:filename(),
    current := none | {term(), string(), integer(), non_neg_integer(), non_neg_integer()}
}.

-doc false.
-spec start(file:filename()) -> pid().
start(File) ->
    eunit_listener:start(?MODULE, File).

-doc false.
-spec init(file:filename()) -> state().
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
    State#{current := {proplists:get_value(id, Data), Module, Start, 0, 0}};
started(_Undecodable, _Data, State) ->
    State.

-doc false.
-spec handle_end(group | test, proplists:proplist(), state()) -> state().
handle_end(Kind, Data, #{file := File, current := {Id, Module, Start, Inside, Tests}} = State) ->
    case {proplists:get_value(id, Data), Kind} of
        {Id, test} ->
            written(File, Module, Start, Inside + spent(Data), Tests + 1),
            State#{current := none};
        {Id, group} ->
            written(File, Module, Start, Inside, Tests),
            State#{current := none};
        {_, test} ->
            State#{current := {Id, Module, Start, Inside + spent(Data), Tests + 1}};
        {_, group} ->
            State
    end;
handle_end(_Kind, _Data, State) ->
    State.

written(File, Module, Start, Inside, Tests) ->
    Millis = erlang:monotonic_time(millisecond) - Start,
    _ = proctor_timings:append(File, eunit, Module, Millis, Inside, Tests),
    ok.

spent(Data) ->
    case proplists:get_value(time, Data) of
        Millis when is_integer(Millis), Millis >= 0 -> Millis;
        _ -> 0
    end.

-doc false.
-spec handle_cancel(group | test, proplists:proplist(), state()) -> state().
handle_cancel(_Kind, Data, #{current := {Id, _, _, _, _}} = State) ->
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
