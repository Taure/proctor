-module(proctor_listener).
-moduledoc """
An EUnit listener that measures how long each module takes.

Add it with `{report, {proctor_listener, File}}` in the EUnit options. Each
finished module adds a line to `File` in the format of `m:proctor_timings`.
The time EUnit reports for the tests of the module goes to `File.tests` and
their number to `File.count`; the rest of the run time is setup and cleanup.
EUnit reports a module that holds a single test as that test, so both forms
are measured. Each test that fails or is cancelled goes to `File.failed`,
and each that passes to `File.passed`, in the format of
`proctor_retry:note/3`, under the module being run, when the listener is
started with `[{file, File}, {notes, true}]`.
`rebar3 proctor eunit` installs it on its own for `--record`, `--times` and
`--retries`.
""".

-behaviour(eunit_listener).

-include("proctor_retry.hrl").

-export([start/1]).
-export([init/1, handle_begin/3, handle_end/3, handle_cancel/3, terminate/2]).

-type state() :: #{
    file := file:filename(),
    notes := boolean(),
    current := none | {term(), string(), integer(), non_neg_integer(), non_neg_integer()}
}.

-doc false.
-spec start(file:filename() | [{file, file:filename()} | {notes, boolean()}]) -> pid().
start(Options) ->
    eunit_listener:start(?MODULE, Options).

-doc false.
%% EUnit passes on what the report option holds.
-spec init(dynamic()) -> state().
init([{file, File}, {notes, Notes}]) when is_list(File), is_boolean(Notes) ->
    started(File, Notes);
init(File) when is_list(File) ->
    started(File, false).

started(File, Notes) ->
    receive
        {start, _Reference} -> #{file => File, notes => Notes, current => none}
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
handle_end(test, Data, State) ->
    ok = noted(proplists:get_value(status, Data), Data, State),
    ended(test, Data, State);
handle_end(group, Data, State) ->
    ended(group, Data, State).

ended(Kind, Data, #{file := File, current := {Id, Module, Start, Inside, Tests}} = State) ->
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
ended(_Kind, _Data, State) ->
    State.

%% A test is named under the module being run, the one --module runs again,
%% and by its function, or by its description when it has no function. A
%% test that a fun of another module makes keeps that module in its name.
noted(_Status, _Data, #{notes := false}) ->
    ok;
noted(ok, Data, #{file := File} = State) ->
    ok = proctor_retry:note(File ++ ".passed", unit(State), label(Data, State));
noted({cancelled, _Reason}, Data, #{file := File} = State) ->
    ok = proctor_retry:note(File ++ ".failed", unit(State), label(Data, State) ++ ?CANCELLED);
noted(_Status, Data, #{file := File} = State) ->
    ok = proctor_retry:note(File ++ ".failed", unit(State), label(Data, State)).

unit(#{current := {_, Name, _, _, _}}) -> Name;
unit(#{current := none}) -> "".

label(Data, State) ->
    case proplists:get_value(source, Data) of
        {Module, Function, Arity} when is_atom(Module), is_atom(Function), is_integer(Arity) ->
            Own = atom_to_list(Module) =:= unit(State),
            lists:flatten([
                [[atom_to_list(Module), $:] || not Own],
                io_lib:format("~ts/~b", [Function, Arity])
            ]);
        _ ->
            case proplists:get_value(desc, Data) of
                Desc when is_binary(Desc) -> line(Desc);
                _ -> "setup"
            end
    end.

written(File, Module, Start, Inside, Tests) ->
    Millis = erlang:monotonic_time(millisecond) - Start,
    _ = proctor_timings:append(File, eunit, Module, Millis, Inside, Tests),
    ok.

spent(Data) ->
    case proplists:get_value(time, Data) of
        Millis when is_integer(Millis), Millis >= 0 -> Millis;
        _ -> 0
    end.

%% A failed setup of a whole module is reported under the name of the
%% module, and is named setup like that of a fixture with no description.
line(<<"module '", _/binary>>) ->
    "setup";
line(Desc) ->
    case unicode:characters_to_list(Desc) of
        Text when is_list(Text) -> hd(string:split(Text, "\n"));
        _ -> "setup"
    end.

-doc false.
-spec handle_cancel(group | test, proplists:proplist(), state()) -> state().
handle_cancel(Kind, Data, State) ->
    Reason = proplists:get_value(reason, Data),
    ok =
        case Kind =:= test orelse Reason =/= undefined of
            true -> noted({cancelled, Reason}, Data, State);
            false -> ok
        end,
    cancelled(Data, State).

cancelled(Data, #{current := {Id, _, _, _, _}} = State) ->
    case proplists:get_value(id, Data) of
        Id -> State#{current := none};
        _ -> State
    end;
cancelled(_Data, State) ->
    State.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_Result, _State) ->
    ok.
