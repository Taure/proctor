-module(proctor_cth).
-moduledoc """
A Common Test hook that measures how long each suite takes.

Add it with `{ct_hooks, [{proctor_cth, File}]}`. Each finished suite adds a
line to `File` in the format of `m:proctor_timings`, with the suite module as
the unit. `rebar3 proctor ct --record` installs it on its own.
""".

-export([init/2, pre_init_per_suite/3, post_end_per_suite/4]).

-type state() :: #{file := file:filename_all(), started := #{module() => integer()}}.

-doc false.
-spec init(term(), file:filename_all()) -> {ok, state()}.
init(_Id, File) ->
    {ok, #{file => File, started => #{}}}.

-doc false.
-spec pre_init_per_suite(module(), Config, state()) -> {Config, state()}.
pre_init_per_suite(Suite, Config, #{started := Started} = State) ->
    {Config, State#{started := Started#{Suite => erlang:monotonic_time(millisecond)}}}.

-doc false.
-spec post_end_per_suite(module(), term(), Return, state()) -> {Return, state()}.
post_end_per_suite(Suite, _Config, Return, #{file := File, started := Started} = State) ->
    case Started of
        #{Suite := Start} ->
            Millis = erlang:monotonic_time(millisecond) - Start,
            _ = proctor_timings:append(File, ct, atom_to_list(Suite), Millis),
            {Return, State#{started := maps:remove(Suite, Started)}};
        #{} ->
            {Return, State}
    end.
