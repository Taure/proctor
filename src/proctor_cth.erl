-module(proctor_cth).
-moduledoc """
A Common Test hook that measures how long each suite takes.

Add it with `{ct_hooks, [{proctor_cth, File}]}`. Each finished suite adds a
line to `File` in the format of `m:proctor_timings`, with the suite module as
the unit. The time spent in test cases, with their `init_per_testcase` and
`end_per_testcase`, goes to `File.tests` and their number to `File.count`;
the rest of the run time is suite and group setup. A suite whose
`init_per_suite` skips it is measured as well: it takes that long on every run
that skips it. A test case is given the `proctor_started` key in its config. `rebar3 proctor ct --record` installs
the hook on its own.
""".

-export([init/2, pre_init_per_suite/3, post_init_per_suite/4, post_end_per_suite/4]).
-export([pre_init_per_testcase/4, post_end_per_testcase/5]).

-type state() :: #{
    file := file:filename_all(),
    started := #{module() => {integer(), counters:counters_ref()}}
}.

-doc false.
-spec init(term(), file:filename_all()) -> {ok, state()}.
init(_Id, File) ->
    {ok, #{file => File, started => #{}}}.

-doc false.
-spec pre_init_per_suite(module(), Config, state()) -> {Config, state()}.
pre_init_per_suite(Suite, Config, #{started := Started} = State) ->
    Meter = counters:new(2, [write_concurrency]),
    {Config, State#{started := Started#{Suite => {erlang:monotonic_time(millisecond), Meter}}}}.

%% Common Test calls no end_per_suite for a suite that skipped itself.
-doc false.
-spec post_init_per_suite(module(), term(), Return, state()) -> {Return, state()}.
post_init_per_suite(Suite, _Config, Return, State) ->
    case skips(Return) of
        true -> {Return, measured(Suite, State)};
        false -> {Return, State}
    end.

-spec skips(term()) -> boolean().
skips({skip, _Reason}) -> true;
skips({skip_and_save, _Reason, _Saved}) -> true;
skips(_Return) -> false.

-doc false.
-spec pre_init_per_testcase(module(), atom(), Config, state()) -> {Config, state()}.
pre_init_per_testcase(_Suite, _Case, Config, State) when is_list(Config) ->
    {[{proctor_started, erlang:monotonic_time(microsecond)} | Config], State};
pre_init_per_testcase(_Suite, _Case, Config, State) ->
    {Config, State}.

-doc false.
-spec post_end_per_testcase(module(), atom(), term(), Return, state()) -> {Return, state()}.
post_end_per_testcase(Suite, _Case, Config, Return, #{started := Started} = State) ->
    case {Started, begun(Config)} of
        {#{Suite := {_, Meter}}, Begun} when is_integer(Begun) ->
            ok = counters:add(Meter, 1, erlang:monotonic_time(microsecond) - Begun),
            ok = counters:add(Meter, 2, 1),
            {Return, State};
        _ ->
            {Return, State}
    end.

-doc false.
-spec post_end_per_suite(module(), term(), Return, state()) -> {Return, state()}.
post_end_per_suite(Suite, _Config, Return, State) ->
    {Return, measured(Suite, State)}.

-spec measured(module(), state()) -> state().
measured(Suite, #{file := File, started := Started} = State) ->
    case Started of
        #{Suite := {Start, Meter}} ->
            Millis = erlang:monotonic_time(millisecond) - Start,
            Inside = counters:get(Meter, 1) div 1000,
            Tests = counters:get(Meter, 2),
            _ = proctor_timings:append(File, ct, atom_to_list(Suite), Millis, Inside, Tests),
            State#{started := maps:remove(Suite, Started)};
        #{} ->
            State
    end.

begun(Config) when is_list(Config) -> proplists:get_value(proctor_started, Config);
begun(_Config) -> undefined.
