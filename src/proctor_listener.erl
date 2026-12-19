-module(proctor_listener).
-moduledoc """
An EUnit listener that measures how long each module takes.

Add it with `{report, {proctor_listener, File}}` in the EUnit options. Each
finished module adds a line to `File` in the format of `m:proctor_timings`.
The time EUnit reports for the tests of the module goes to `File.tests` and
their number to `File.count`; the rest of the run time is setup and cleanup.
EUnit reports a module that holds a single test as that test, so both forms
are measured. Each test that fails or is cancelled goes to `File.failed`,
in the format of `proctor_retry:failure/3`.
`rebar3 proctor eunit` installs it on its own for `--record`, `--times` and
`--retries`.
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
handle_end(test, Data, State) ->
    ok = failed(proplists:get_value(status, Data), Data, State),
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

failed(ok, _Data, _State) ->
    ok;
failed(_Status, Data, #{file := File} = State) ->
    {Module, Test} = test(proplists:get_value(source, Data), Data, State),
    _ = proctor_retry:failure(File ++ ".failed", Module, Test),
    ok.

test({Module, Function, Arity}, _Data, _State) when
    is_atom(Module), is_atom(Function), is_integer(Arity)
->
    {atom_to_list(Module), io_lib:format("~ts/~b", [Function, Arity])};
test(_Source, Data, #{current := Current}) ->
    Module =
        case Current of
            {_, Name, _, _, _} -> Name;
            none -> ""
        end,
    case proplists:get_value(desc, Data) of
        Desc when is_binary(Desc) -> {Module, line(Desc)};
        _ -> {Module, "setup"}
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
            true -> failed({cancelled, Reason}, Data, State);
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
