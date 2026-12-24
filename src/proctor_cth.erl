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

With `only` and `exclude`, lists of tags, the hook leaves test cases out.
A test case runs when it has one of the tags in `only` (or `only` is empty)
and none of the tags in `exclude`. A test case has the tags of its info
function and those of `suite/0`, given as `{tags, [Tag]}` with atoms (or
`{tags, Tag}` for one):

```erlang
suite() -> [{tags, [db]}].
slow() -> [{tags, [slow]}].
```

A group that has no test case left is left out where `all/0` or another
group names it; its definition stays, with no members. Groups have no tags
of their own. An info function whose tags are not atoms leaves its test case
in. For each suite the hook writes how many test cases it kept to
`File.kept` and left out to `File.left`, and a suite with none left adds a
time of 0 to `File`.
""".

-export([init/2, terminate/1, post_groups/2, post_all/3]).
-export([pre_init_per_suite/3, post_end_per_suite/4, on_tc_skip/4]).
-export([pre_init_per_testcase/4, post_end_per_testcase/5]).

-type state() :: #{
    file := file:filename_all(),
    started := #{module() => {integer(), counters:counters_ref()}},
    token := reference() | undefined
}.

-type setting() :: #{
    file := file:filename_all(),
    seed := proctor_order:seed() | undefined,
    only := [string()],
    exclude := [string()]
}.

-doc "A tag for `only` and `exclude`, as an atom or a string.".
-type tag() :: atom() | string().

-define(SETTING, {?MODULE, setting}).

-type tests() :: [term()] | {skip, term()}.

-type options() ::
    file:filename_all()
    | #{
        file := file:filename_all(),
        seed => proctor_order:seed(),
        only => [tag()],
        exclude => [tag()]
    }.

-doc false.
-spec init(term(), options()) -> {ok, state()}.
init(_Id, #{file := File} = Options) ->
    Setting = #{
        file => File,
        seed => seed(maps:get(seed, Options, undefined)),
        only => names(maps:get(only, Options, [])),
        exclude => names(maps:get(exclude, Options, []))
    },
    {ok, #{file => File, started => #{}, token => claimed(Setting)}};
init(Id, File) when is_binary(File) ->
    init(Id, #{file => File});
init(Id, [Char | _] = File) when is_integer(Char) ->
    init(Id, #{file => File}).

-doc false.
-spec terminate(state()) -> ok.
terminate(#{token := Token}) ->
    case persistent_term:get(?SETTING, undefined) of
        {_Setting, _Run, Token} ->
            _ = persistent_term:erase(?SETTING),
            ok;
        _ ->
            ok
    end.

-doc false.
-spec post_groups(module(), term()) -> term().
post_groups(Suite, [_ | _] = Groups) ->
    case setting() of
        undefined ->
            Groups;
        #{seed := undefined} = Setting ->
            defined(Groups, Suite, Setting);
        #{seed := Seed} = Setting ->
            Held = held(listed(Suite)),
            [group(Group, Suite, Seed, Held) || Group <- defined(Groups, Suite, Setting)]
    end;
post_groups(_Suite, Groups) ->
    Groups.

-doc false.
-spec post_all(module(), tests(), [term()]) -> tests().
post_all(Suite, Tests, _Groups) when is_list(Tests) ->
    case setting() of
        undefined -> Tests;
        #{seed := undefined} = Setting -> kept(Tests, Suite, Setting);
        #{seed := Seed} = Setting -> shuffled(kept(Tests, Suite, Setting), Seed, Suite)
    end;
post_all(_Suite, Skip, _Groups) ->
    Skip.

-doc false.
-spec pre_init_per_suite(module(), Config, state()) -> {Config, state()}.
pre_init_per_suite(Suite, Config, #{started := Started} = State) ->
    Meter = counters:new(2, [write_concurrency]),
    {Config, State#{started := Started#{Suite => {erlang:monotonic_time(millisecond), Meter}}}}.

-doc false.
-spec pre_init_per_testcase(module(), atom(), term(), state()) -> {term(), state()}.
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

%% A setting with no tags reads no info function. A suite whose listing
%% cannot be read is left as it is, for Common Test to report: a crash here
%% would take the suite out of the run, and the run would still pass.
-spec kept([term()], module(), setting()) -> [term()].
kept(Tests, _Suite, #{only := [], exclude := []}) ->
    Tests;
kept(Tests, Suite, #{file := File} = Setting) ->
    try
        Groups = groups(Suite),
        Runs = runs(Suite, Tests, Groups, Setting),
        Kept = members(Tests, Runs, emptied(Groups, Runs)),
        ok = counted(File, Suite, Runs),
        Kept
    catch
        _:_ -> Tests
    end.

-spec defined([term()], module(), setting()) -> [term()].
defined(Groups, _Suite, #{only := [], exclude := []}) ->
    Groups;
defined(Groups, Suite, Setting) ->
    try
        Runs = runs(Suite, listed(Suite), Groups, Setting),
        Empty = emptied(Groups, Runs),
        [definition(Group, Runs, Empty) || Group <- Groups]
    catch
        _:_ -> Groups
    end.

%% Whether each test case runs, decided once for every test case all/0
%% reaches, itself or through groups. A test case only a group all/0 never
%% names is not counted and is kept. A suite with none left never reaches
%% init_per_suite and takes no time on a run like this one. Common Test lists
%% a suite twice; the last line of a unit is the one that counts.
runs(Suite, Tests, Groups, #{only := Only, exclude := Exclude}) ->
    Common = tags(Suite, suite),
    Defs = defs(Groups),
    Cases =
        cases(Tests) ++
            [Case || Name <- reached(refs(Tests), Defs, []), Case <- cases(defined(Name, Defs))],
    #{Case => runs(joined(Common, tags(Suite, Case)), Only, Exclude) || Case <- Cases}.

reached([], _Defs, Seen) ->
    Seen;
reached([Name | Names], Defs, Seen) ->
    case lists:member(Name, Seen) of
        true -> reached(Names, Defs, Seen);
        false -> reached(refs(defined(Name, Defs)) ++ Names, Defs, [Name | Seen])
    end.

defined(Name, Defs) ->
    lists:append([Members || {Found, Members} <- Defs, Found =:= Name]).

refs(Members) ->
    [Name || Member <- Members, Name <- ref(Member)].

ref({group, Name}) -> [Name];
ref({group, Name, _Properties}) -> [Name];
ref({group, Name, _Properties, _Subs}) -> [Name];
ref({_Name, Properties, Members}) when is_list(Properties), is_list(Members) -> refs(Members);
ref({_Name, Members}) when is_list(Members) -> refs(Members);
ref(_Other) -> [].

joined(malformed, _Own) -> malformed;
joined(_Common, malformed) -> malformed;
joined(Common, Own) -> Common ++ Own.

counted(File, Suite, Runs) ->
    Kept = length([Case || Case := true <- Runs]),
    Unit = atom_to_list(Suite),
    _ = proctor_timings:counted(File, ct, Unit, Kept, map_size(Runs) - Kept),
    _ = [proctor_timings:append(File, ct, Unit, 0, 0, 0) || Kept =:= 0, map_size(Runs) > 0],
    ok.

-spec cases([term()]) -> [atom()].
cases(Members) ->
    [Case || Member <- Members, Case <- case_names(Member)].

-spec case_names(term()) -> [atom()].

case_names({group, _Name}) ->
    [];
case_names({group, _Name, _Properties}) ->
    [];
case_names({group, _Name, _Properties, _Subs}) ->
    [];
case_names({testcase, Case, _Repeat}) when is_atom(Case) -> [Case];
case_names({_Name, Properties, Members}) when is_list(Properties), is_list(Members) ->
    cases(Members);
case_names({_Name, Members}) when is_list(Members) -> cases(Members);
case_names(Case) when is_atom(Case) -> [Case];
case_names(_Other) ->
    [].

defs(Groups) ->
    lists:append([named(Group) || Group <- Groups]).

named({Name, Properties, Members}) when is_list(Properties), is_list(Members) -> [{Name, Members}];
named({Name, Members}) when is_list(Members) -> [{Name, Members}];
named(_Other) -> [].

%% A group that empties leaves the groups that name it with fewer members, so
%% this repeats until no other group empties.
emptied(Groups, Context) ->
    emptied(defs(Groups), Context, []).

emptied(Defs, Context, Empty) ->
    Now = lists:usort([Name || {Name, Members} <- Defs, [] =:= members(Members, Context, Empty)]),
    case Now of
        Empty -> Empty;
        _ -> emptied(Defs, Context, Now)
    end.

definition({Name, Properties, Members}, Context, Empty) when
    is_list(Properties), is_list(Members)
->
    {Name, Properties, members(Members, Context, Empty)};
definition({Name, Members}, Context, Empty) when is_list(Members) ->
    {Name, members(Members, Context, Empty)};
definition(Other, _Context, _Empty) ->
    Other.

members(Members, Context, Empty) ->
    lists:append([member(Member, Context, Empty) || Member <- Members]).

member({group, Name} = Group, _Context, Empty) ->
    [Group || not lists:member(Name, Empty)];
member({group, Name, _Properties} = Group, _Context, Empty) ->
    [Group || not lists:member(Name, Empty)];
member({group, Name, Properties, Subs}, _Context, Empty) ->
    [{group, Name, Properties, subs(Subs, Empty)} || not lists:member(Name, Empty)];
member({testcase, Case, _Repeat} = Test, Context, _Empty) when is_atom(Case) ->
    [Test || verdict(Case, Context)];
member({Name, Properties, Members}, Context, Empty) when is_list(Properties), is_list(Members) ->
    case members(Members, Context, Empty) of
        [] -> [];
        Kept -> [{Name, Properties, Kept}]
    end;
member({Name, Members}, Context, Empty) when is_list(Members) ->
    case members(Members, Context, Empty) of
        [] -> [];
        Kept -> [{Name, Kept}]
    end;
member(Case, Context, _Empty) when is_atom(Case) ->
    [Case || verdict(Case, Context)];
member(Other, _Context, _Empty) ->
    [Other].

%% The groups an all/0 entry names below its group must not name one that
%% was left out: Common Test refuses the suite for that.
subs(Subs, Empty) when is_list(Subs) ->
    [
        sub(Sub, Empty)
     || Sub <- Subs, not (is_tuple(Sub) andalso lists:member(element(1, Sub), Empty))
    ];
subs(Subs, _Empty) ->
    Subs.

sub({Name, Properties, Subs}, Empty) -> {Name, Properties, subs(Subs, Empty)};
sub(Sub, _Empty) -> Sub.

verdict(Case, Runs) ->
    maps:get(Case, Runs, true).

%% Tags an info function does not give as atoms are no tags to leave a test
%% out by: such a test runs, and Common Test reports what it makes of them.
runs(malformed, _Only, _Exclude) ->
    true;
runs(Tags, Only, Exclude) ->
    (Only =:= [] orelse [] =/= [Tag || Tag <- Tags, lists:member(Tag, Only)]) andalso
        [] =:= [Tag || Tag <- Tags, lists:member(Tag, Exclude)].

-spec tags(module(), atom()) -> [string()] | malformed.
tags(Suite, Name) ->
    case erlang:function_exported(Suite, Name, 0) of
        true ->
            try
                [Tag || Entry <- Suite:Name(), is_tuple(Entry), Tag <- listed_tags(Entry)]
            catch
                _:_ -> malformed
            end;
        false ->
            []
    end.

listed_tags({tags, Tag}) when is_atom(Tag) -> [atom_to_list(Tag)];
listed_tags({tags, Tags}) -> [atom_to_list(Tag) || Tag <- Tags];
listed_tags(_Entry) -> [].

-spec groups(module()) -> [term()].
groups(Suite) ->
    try Suite:groups() of
        Groups when is_list(Groups) -> Groups;
        _ -> []
    catch
        _:_ -> []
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

-spec seed(term()) -> proctor_order:seed() | undefined.
seed(undefined) -> undefined;
seed(Seed) when is_integer(Seed), Seed >= 0 -> Seed.

-spec names(term()) -> [string()].
names(Tags) when is_list(Tags) -> [name(Tag) || Tag <- Tags].

-spec name(term()) -> string().
name(Tag) when is_atom(Tag) -> atom_to_list(Tag);
name([Char | _] = Tag) when is_integer(Char) -> text(Tag).

-spec text(term()) -> string().
text(Text) when is_list(Text) ->
    [Char || Char <- Text, is_integer(Char) orelse error({badtext, Text})].

-spec file(term()) -> file:filename_all().
file(File) when is_binary(File) -> File;
file(File) when is_list(File) -> text(File).

%% A run of Common Test has its own ct_util_server, so the setting that a run
%% left behind is not taken for the setting of the next one. The first hook of
%% a run to bring a seed or tags owns the setting, and only that hook removes
%% it: one named in suite/0 as well ends with its suite.
-spec claimed(setting()) -> reference() | undefined.
claimed(#{seed := undefined, only := [], exclude := []}) ->
    undefined;
claimed(Setting) ->
    Run = whereis(ct_util_server),
    case persistent_term:get(?SETTING, undefined) of
        {_Setting, Run, _Token} ->
            undefined;
        _ ->
            Token = make_ref(),
            ok = persistent_term:put(?SETTING, {Setting, Run, Token}),
            Token
    end.

-spec setting() -> setting() | undefined.
setting() ->
    Run = whereis(ct_util_server),
    case persistent_term:get(?SETTING, undefined) of
        {#{file := File, seed := Seed, only := Only, exclude := Exclude}, Run, _Token} ->
            #{
                file => file(File),
                seed => seed(Seed),
                only => names(Only),
                exclude => names(Exclude)
            };
        _ ->
            undefined
    end.

ordered(Properties) ->
    lists:member(sequence, Properties) orelse proplists:is_defined(shuffle, Properties).

begun(Config) when is_list(Config) -> proplists:get_value(proctor_started, Config);
begun(_Config) -> undefined.
