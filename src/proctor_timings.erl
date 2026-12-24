-module(proctor_timings).
-moduledoc """
Reads and writes the timings file.

The file has one line for each unit: the runner kind, the unit and its run
time in milliseconds, separated by spaces. It is plain text, sorted, and meant
to be committed, so that every job of a commit splits by the same numbers.
""".

-include_lib("kernel/include/file.hrl").

-export([load/1, save/2, save/3, append/4, known/2, merge/4, combine/2]).
-export([append/6, detail/1, clear/1, counted/5, counts/1]).

-define(LIMIT, 1048576).

-export_type([kind/0, timings/0, detail/0]).

-doc "The runner a timing belongs to.".
-type kind() :: ct | eunit.
-doc "The run time in milliseconds of each unit of each kind.".
-type timings() :: #{{kind(), proctor_plan:unit()} => non_neg_integer()}.
-doc """
For each unit of each kind: the run time, the time inside its tests, both in
milliseconds, and the number of tests.
""".
-type detail() :: #{
    {kind(), proctor_plan:unit()} =>
        {Wall :: non_neg_integer(), Inside :: non_neg_integer(), Tests :: non_neg_integer()}
}.

-doc """
Loads a timings file. A missing file is an empty one.

Only a regular file of at most one mebibyte is read. A symbolic link is not
followed.
""".
-spec load(file:filename_all()) -> {ok, timings()} | {error, term()}.
load(File) ->
    case file:read_link_info(File) of
        {ok, #file_info{type = regular, size = Size}} when Size =< ?LIMIT -> read(File);
        {ok, #file_info{type = regular}} -> {error, too_large};
        {ok, #file_info{}} -> {error, not_a_file};
        {error, enoent} -> {ok, #{}};
        {error, Reason} -> {error, Reason}
    end.

-doc "Writes a timings file, sorted by kind and unit.".
-spec save(file:filename_all(), timings()) -> ok | {error, term()}.
save(File, Timings) ->
    save(File, draft(File), Timings).

-doc false.
-spec save(file:filename_all(), file:filename_all(), timings()) -> ok | {error, term()}.
save(File, Draft, Timings) ->
    Lines = [line(Kind, Unit, Millis) || {Kind, Unit} := Millis <- maps:iterator(Timings, ordered)],
    maybe
        ok ?= filelib:ensure_dir(File),
        {ok, Device} ?= file:open(Draft, [write, exclusive, raw, binary]),
        ok ?= discarded(stored(Device, Lines), Draft),
        discarded(file:rename(Draft, File), Draft)
    else
        {error, _} = Error -> Error
    end.

-doc "Adds one measurement to the end of a timings file.".
-spec append(file:filename_all(), kind(), proctor_plan:unit(), non_neg_integer()) ->
    ok | {error, term()}.
append(File, Kind, Unit, Millis) ->
    file:write_file(File, line(Kind, Unit, Millis), [append]).

-doc """
Adds one measurement together with what the unit spent inside its tests.

The run time goes to `File`, as with `append/4`. The time inside the tests
goes to `File.tests` and the number of tests to `File.count`, in the same
line format.
""".
-spec append(
    file:filename_all(),
    kind(),
    proctor_plan:unit(),
    non_neg_integer(),
    non_neg_integer(),
    non_neg_integer()
) -> ok | {error, term()}.
append(File, Kind, Unit, Millis, Inside, Tests) ->
    maybe
        ok ?= append(File, Kind, Unit, Millis),
        ok ?= append(beside(File, ".tests"), Kind, Unit, Inside),
        append(beside(File, ".count"), Kind, Unit, Tests)
    end.

-doc """
Adds how many test cases of a unit a run kept and left out, to `File.kept`
and `File.left`.
""".
-spec counted(
    file:filename_all(), kind(), proctor_plan:unit(), non_neg_integer(), non_neg_integer()
) -> ok | {error, term()}.
counted(File, Kind, Unit, Kept, Left) ->
    maybe
        ok ?= append(beside(File, ".kept"), Kind, Unit, Kept),
        append(beside(File, ".left"), Kind, Unit, Left)
    end.

-doc "Loads what `counted/5` wrote, as `{Kept, Left}` for each unit; nothing when it wrote none.".
-spec counts(file:filename_all()) ->
    #{{kind(), proctor_plan:unit()} => {non_neg_integer(), non_neg_integer()}}.
counts(File) ->
    case {load(beside(File, ".kept")), load(beside(File, ".left"))} of
        {{ok, Kept}, {ok, Left}} ->
            #{Key => {Count, maps:get(Key, Left, 0)} || Key := Count <- Kept};
        _ ->
            #{}
    end.

-doc "Loads what `append/6` wrote: run time, time inside the tests and number of tests.".
-spec detail(file:filename_all()) -> {ok, detail()} | {error, term()}.
detail(File) ->
    maybe
        {ok, Wall} ?= load(File),
        {ok, Inside} ?= load(beside(File, ".tests")),
        {ok, Tests} ?= load(beside(File, ".count")),
        {ok,
            #{
                Key => {Millis, maps:get(Key, Inside, 0), maps:get(Key, Tests, 0)}
             || Key := Millis <- Wall
            }}
    else
        {error, _} = Error -> Error
    end.

-doc """
Removes a measurement file and the files `append/6` and `counted/5` keep
beside it, and the tests `m:proctor_listener` writes to `File.failed` and
`File.passed`.
""".
-spec clear(file:filename_all()) -> ok.
clear(File) ->
    _ = [
        file:delete(Name)
     || Name <- [
            File
            | [
                beside(File, Suffix)
             || Suffix <- [".tests", ".count", ".kept", ".left", ".failed", ".passed"]
            ]
        ]
    ],
    ok.

-doc """
The timings of one kind, keyed by unit.

```erlang
1> proctor_timings:known(ct, #{{ct, "a_SUITE"} => 900, {eunit, "cart"} => 20}).
#{"a_SUITE" => 900}
```
""".
-spec known(kind(), timings()) -> #{proctor_plan:unit() => non_neg_integer()}.
known(Kind, Timings) ->
    #{Unit => Millis || {Found, Unit} := Millis <- Timings, Found =:= Kind}.

-doc """
Brings the timings of one kind up to date.

Units of that kind that are not in `Units` are dropped, measured ones replace
what was there, and the other kind is left alone.

```erlang
1> Timings = #{{ct, "a_SUITE"} => 900, {ct, "old_SUITE"} => 50,
               {eunit, "cart"} => 20}.
2> proctor_timings:merge(ct, ["a_SUITE", "b_SUITE"], #{"b_SUITE" => 300}, Timings).
#{{ct,"a_SUITE"} => 900,{ct,"b_SUITE"} => 300,{eunit,"cart"} => 20}
```
""".
-spec merge(kind(), [proctor_plan:unit()], #{proctor_plan:unit() => non_neg_integer()}, timings()) ->
    timings().
merge(Kind, Units, Measured, Timings) ->
    Kept =
        #{
            Key => Millis
         || {Found, Unit} = Key := Millis <- Timings,
            Found =/= Kind orelse lists:member(Unit, Units)
        },
    maps:merge(Kept, #{{Kind, Unit} => Millis || Unit := Millis <- Measured}).

-doc """
Joins timings files that separate jobs recorded from the same `Base`.

A timing that a job changed or added wins over the one in `Base`, and the
last job in the list wins when two of them changed the same unit. A unit that
a job dropped is dropped, unless another job measured it.

```erlang
1> Base = #{{ct, "a_SUITE"} => 900, {ct, "b_SUITE"} => 100}.
2> proctor_timings:combine(Base, [
       #{{ct, "a_SUITE"} => 800, {ct, "b_SUITE"} => 100},
       #{{ct, "a_SUITE"} => 900}
   ]).
#{{ct,"a_SUITE"} => 800}
```
""".
-spec combine(timings(), [timings()]) -> timings().
combine(Base, Recorded) ->
    Changed = maps:from_list([
        {Key, Millis}
     || Timings <- Recorded, Key := Millis <- Timings, maps:get(Key, Base, none) =/= Millis
    ]),
    Kept =
        #{
            Key => Millis
         || Key := Millis <- Base, [] =:= [Key || Timings <- Recorded, not is_map_key(Key, Timings)]
        },
    maps:merge(Kept, Changed).

beside(File, Suffix) ->
    unicode:characters_to_list([File, Suffix]).

line(Kind, Unit, Millis) ->
    unicode:characters_to_binary([atom_to_list(Kind), $\s, Unit, $\s, integer_to_list(Millis), $\n]).

draft(File) ->
    lists:flatten(
        io_lib:format("~ts.~ts.~b.tmp", [File, os:getpid(), erlang:unique_integer([positive])])
    ).

stored(Device, Lines) ->
    Written = file:write(Device, Lines),
    Closed = file:close(Device),
    case Written of
        ok -> Closed;
        {error, _} -> Written
    end.

discarded(ok, _Draft) ->
    ok;
discarded({error, _} = Error, Draft) ->
    _ = file:delete(Draft),
    Error.

read(File) ->
    case file:read_file(File) of
        {ok, Content} -> parse(string:split(Content, "\n", all), 1, #{});
        {error, Reason} -> {error, Reason}
    end.

parse([], _Number, Timings) ->
    {ok, Timings};
parse([Line | Lines], Number, Timings) ->
    case entry(string:trim(Line, trailing, "\r")) of
        blank -> parse(Lines, Number + 1, Timings);
        {ok, Key, Millis} -> parse(Lines, Number + 1, Timings#{Key => Millis});
        error -> {error, {invalid_line, Number}}
    end.

entry(<<>>) ->
    blank;
entry(Line) ->
    maybe
        [Kind, Rest] ?= string:split(Line, " "),
        [Unit, Number] ?= string:split(Rest, " ", trailing),
        {ok, Found} ?= kind(Kind),
        {Millis, <<>>} ?= string:to_integer(Number),
        true ?= Millis >= 0,
        [_ | _] = Name ?= unicode:characters_to_list(Unit),
        {ok, {Found, Name}, Millis}
    else
        _ -> error
    end.

kind(~"ct") -> {ok, ct};
kind(~"eunit") -> {ok, eunit};
kind(_) -> error.
