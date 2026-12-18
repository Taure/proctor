-module(proctor_cth).
-moduledoc """
A Common Test hook that measures how long each suite takes.

Add it with `{ct_hooks, [{proctor_cth, File}]}`. Each finished suite adds a
line to `File` in the format of `m:proctor_timings`, with the suite module as
the unit. The time spent in test cases, with their `init_per_testcase` and
`end_per_testcase`, goes to `File.tests` and their number to `File.count`;
the rest of the run time is suite and group setup. A suite whose
`init_per_suite` skips it is measured as well: it takes that long on every
run that skips it. A test case is given the `proctor_started` key in its
config. `rebar3 proctor ct --record` installs
the hook on its own.

With `{ct_hooks, [{proctor_cth, #{file => File, seed => Seed}}]}` the hook
also runs the test cases of each suite in the order that
`proctor_order:shuffle/3` makes of the seed, in `all/0` and inside each group.
A group has its place under its name, whatever its members are.
A group with the `sequence` or `shuffle` property keeps its own order, also
when `all/0` gives it that property. A test specification that does so is not
seen. The seed is kept for the run in a persistent term, since Common Test
hands no state to the callbacks that see the test cases, so one run in a node
can be shuffled at a time. Give the hook as a start option: named in `suite/0`
it starts after Common Test has read the test cases of that suite.
""".

-export([init/2, terminate/1, post_groups/2, post_all/3]).
-export([pre_init_per_suite/3, post_end_per_suite/4, on_tc_skip/4]).
-export([pre_init_per_testcase/4, post_end_per_testcase/5]).

-type state() :: #{
    file := file:filename_all(),
    started := #{module() => {integer(), counters:counters_ref()}},
    token := reference() | undefined
}.

-define(SEED, {?MODULE, seed}).

-type tests() :: [term()] | {skip, term()}.

-type options() ::
    file:filename_all() | #{file := file:filename_all(), seed => proctor_order:seed()}.

-doc false.
-spec init(term(), options()) -> {ok, state()}.
init(_Id, #{file := File} = Options) ->
    Token = seeded(maps:get(seed, Options, undefined)),
    {ok, #{file => File, started => #{}, token => Token}};
init(Id, File) when is_binary(File) ->
    init(Id, #{file => File});
init(Id, [Char | _] = File) when is_integer(Char) ->
    init(Id, #{file => File}).

-doc false.
-spec terminate(state()) -> ok.
terminate(#{token := Token}) ->
    case persistent_term:get(?SEED, undefined) of
        {_Seed, _Run, Token} ->
            _ = persistent_term:erase(?SEED),
            ok;
        _ ->
            ok
    end.

-doc false.
-spec post_groups(module(), term()) -> term().
post_groups(Suite, [_ | _] = Groups) ->
    case seed() of
        undefined ->
            Groups;
        Seed ->
            Held = held(listed(Suite)),
            [group(Group, Suite, Seed, Held) || Group <- Groups]
    end;
post_groups(_Suite, Groups) ->
    Groups.

-doc false.
-spec post_all(module(), tests(), [term()]) -> tests().
post_all(Suite, Tests, _Groups) when is_list(Tests) ->
    case seed() of
        undefined -> Tests;
        Seed -> shuffled(Tests, Seed, Suite)
    end;
post_all(_Suite, Skip, _Groups) ->
    Skip.

-doc false.
-spec pre_init_per_suite(module(), Config, state()) -> {Config, state()}.
pre_init_per_suite(Suite, Config, #{started := Started} = State) ->
    Meter = counters:new(2, [write_concurrency]),
    {Config, State#{started := Started#{Suite => {erlang:monotonic_time(millisecond), Meter}}}}.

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

%% Common Test reports end_per_suite as skipped, and never runs it, after an
%% init_per_suite that skipped. This is its own word for that, whatever
%% another hook made of the answer of init_per_suite.
-doc false.
-spec on_tc_skip(module(), term(), term(), state()) -> state().
on_tc_skip(Suite, end_per_suite, _Reason, State) -> measured(Suite, State);
on_tc_skip(_Suite, _Case, _Reason, State) -> State.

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

group({Name, Properties, Members}, Suite, Seed, Held) when
    is_list(Properties), is_list(Members)
->
    Inner = [group(Member, Suite, Seed, Held) || Member <- Members],
    case ordered(Properties) orelse lists:member(Name, Held) of
        true -> {Name, Properties, Inner};
        false -> {Name, Properties, shuffled(Inner, Seed, {Suite, Name})}
    end;
group({Name, Members}, Suite, Seed, Held) when is_list(Members) ->
    group({Name, [], Members}, Suite, Seed, Held);
group(Member, _Suite, _Seed, _Held) ->
    Member.

%% A group has its place under its name, a test case under its own, so that
%% neither moves when the members or the properties of a group change.
shuffled(Items, Seed, Scope) ->
    proctor_order:keyed([{key(Item), Item} || Item <- Items], Seed, Scope).

key({testcase, Case, _Repeat}) when is_atom(Case) -> Case;
key({group, Name}) when is_atom(Name) -> {group, Name};
key({group, Name, _Properties}) -> {group, Name};
key({group, Name, _Properties, _Subs}) -> {group, Name};
key({Name, Properties, Members}) when is_list(Properties), is_list(Members) -> {group, Name};
key({Name, Members}) when is_list(Members) -> {group, Name};
key(Item) -> Item.

%% all/0 can give a group other properties than groups/0 did, and Common Test
%% applies them after post_groups/2 has run.
-spec listed(module()) -> [term()].
listed(Suite) ->
    try Suite:all() of
        Tests when is_list(Tests) -> Tests;
        _ -> []
    catch
        _:_ -> []
    end.

-spec held([term()]) -> [term()].
held(Tests) ->
    lists:append([outer(Test) || Test <- Tests]).

outer({group, Name, Properties}) ->
    holds(Name, Properties);
outer({group, Name, Properties, Subs}) when is_list(Subs) ->
    holds(Name, Properties) ++ lists:append([inner(Sub) || Sub <- Subs]);
outer(_Test) ->
    [].

inner({Name, Properties}) ->
    holds(Name, Properties);
inner({Name, Properties, Subs}) when is_list(Subs) ->
    holds(Name, Properties) ++ lists:append([inner(Sub) || Sub <- Subs]);
inner(_Sub) ->
    [].

holds(Name, Properties) when is_list(Properties) -> [Name || ordered(Properties)];
holds(_Name, _Properties) -> [].

%% A run of Common Test has its own ct_util_server, so the seed that a run
%% left behind is not taken for the seed of the next one. The first hook of a
%% run to bring a seed owns it, and only that hook removes it: one named in
%% suite/0 as well ends with its suite.
-spec seeded(term()) -> reference() | undefined.
seeded(undefined) ->
    undefined;
seeded(Seed) when is_integer(Seed), Seed >= 0 ->
    Run = whereis(ct_util_server),
    case persistent_term:get(?SEED, undefined) of
        {_Seed, Run, _Token} ->
            undefined;
        _ ->
            Token = make_ref(),
            ok = persistent_term:put(?SEED, {Seed, Run, Token}),
            Token
    end.

-spec seed() -> proctor_order:seed() | undefined.
seed() ->
    Run = whereis(ct_util_server),
    case persistent_term:get(?SEED, undefined) of
        {Seed, Run, _Token} when is_integer(Seed), Seed >= 0 -> Seed;
        _ -> undefined
    end.

ordered(Properties) ->
    lists:member(sequence, Properties) orelse proplists:is_defined(shuffle, Properties).

begun(Config) when is_list(Config) -> proplists:get_value(proctor_started, Config);
begun(_Config) -> undefined.
