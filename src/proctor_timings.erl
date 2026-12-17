-module(proctor_timings).
-moduledoc """
Reads and writes the timings file.

The file has one line for each unit: the runner kind, the unit and its run
time in milliseconds, separated by spaces. It is plain text, sorted, and meant
to be committed, so that every job of a commit splits by the same numbers.
""".

-export([load/1, save/2, append/4, known/2, merge/4]).

-export_type([kind/0, timings/0]).

-type kind() :: ct | eunit.
-type timings() :: #{{kind(), proctor_plan:unit()} => non_neg_integer()}.

-doc "Loads a timings file. A missing file is an empty one.".
-spec load(file:filename_all()) -> {ok, timings()} | {error, term()}.
load(File) ->
    case file:read_file(File) of
        {ok, Content} -> parse(string:split(Content, "\n", all), #{});
        {error, enoent} -> {ok, #{}};
        {error, Reason} -> {error, Reason}
    end.

-doc "Writes a timings file, sorted by kind and unit.".
-spec save(file:filename_all(), timings()) -> ok | {error, term()}.
save(File, Timings) ->
    Lines = [line(Kind, Unit, Millis) || {Kind, Unit} := Millis <- maps:iterator(Timings, ordered)],
    maybe
        ok ?= filelib:ensure_dir(File),
        file:write_file(File, Lines)
    end.

-doc "Adds one measurement to the end of a timings file.".
-spec append(file:filename_all(), kind(), proctor_plan:unit(), non_neg_integer()) ->
    ok | {error, term()}.
append(File, Kind, Unit, Millis) ->
    file:write_file(File, line(Kind, Unit, Millis), [append]).

-doc "The timings of one kind, keyed by unit.".
-spec known(kind(), timings()) -> #{proctor_plan:unit() => non_neg_integer()}.
known(Kind, Timings) ->
    #{Unit => Millis || {Found, Unit} := Millis <- Timings, Found =:= Kind}.

-doc """
Brings the timings of one kind up to date.

Units of that kind that no longer exist are dropped, measured ones replace
what was there, and the other kind is left alone.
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

line(Kind, Unit, Millis) ->
    unicode:characters_to_binary([atom_to_list(Kind), $\s, Unit, $\s, integer_to_list(Millis), $\n]).

parse([], Timings) ->
    {ok, Timings};
parse([Line | Lines], Timings) ->
    case entry(string:trim(Line, trailing, "\r")) of
        blank -> parse(Lines, Timings);
        {ok, Key, Millis} -> parse(Lines, Timings#{Key => Millis});
        error -> {error, {invalid_line, Line}}
    end.

entry(<<>>) ->
    blank;
entry(Line) ->
    maybe
        [Kind, Rest] ?= string:split(Line, " "),
        [Unit, Number] ?= string:split(Rest, " ", trailing),
        {ok, Found} ?= kind(Kind),
        {Millis, <<>>} ?= string:to_integer(Number),
        true ?= Millis >= 0 andalso Unit =/= <<>>,
        {ok, {Found, unicode:characters_to_list(Unit)}, Millis}
    else
        _ -> error
    end.

kind(~"ct") -> {ok, ct};
kind(~"eunit") -> {ok, eunit};
kind(_) -> error.
