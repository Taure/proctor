-module(proctor_order_tests).

-include_lib("eunit/include/eunit.hrl").

-define(CASES, [one, two, three, four, five, six, seven, eight]).

seed_test() ->
    ?assertEqual({ok, 0}, proctor_order:seed("0")),
    ?assertEqual({ok, 42}, proctor_order:seed("42")),
    ?assertEqual({ok, 4294967295}, proctor_order:seed("4294967295")),
    ?assertEqual({ok, random}, proctor_order:seed("random")),
    [
        ?assertEqual(error, proctor_order:seed(Value))
     || Value <- ["4294967296", "-1", "1.5", "", "soon", "12x", " 7", "Random"]
    ].

pick_test() ->
    Seeds = [proctor_order:pick() || _ <- lists:seq(1, 200)],
    ?assert(lists:all(fun(Seed) -> Seed >= 1 andalso Seed =< 999999 end, Seeds)),
    ?assert(length(lists:usort(Seeds)) > 100),
    ?assertEqual([{ok, Seed} || Seed <- Seeds], [
        proctor_order:seed(integer_to_list(Seed))
     || Seed <- Seeds
    ]).

%% The order of a seed is part of what a user writes down to repeat a failure,
%% so it may not move between releases.
pinned_test() ->
    ?assertEqual(
        [seven, three, one, five, four, eight, two, six], proctor_order:shuffle(?CASES, 7, a_SUITE)
    ),
    ?assertEqual(
        ["test/c_SUITE", "test/a_SUITE", "test/b_SUITE"],
        proctor_order:shuffle(["test/a_SUITE", "test/b_SUITE", "test/c_SUITE"], 7, ct)
    ).

permutation_test() ->
    [
        ?assertEqual(lists:sort(?CASES), lists:sort(proctor_order:shuffle(?CASES, Seed, a_SUITE)))
     || Seed <- lists:seq(0, 50)
    ],
    ?assertEqual([], proctor_order:shuffle([], 7, a_SUITE)),
    ?assertEqual([one, one], proctor_order:shuffle([one, one], 7, a_SUITE)).

spread_test() ->
    Orders = [proctor_order:shuffle(?CASES, Seed, a_SUITE) || Seed <- lists:seq(1, 50)],
    ?assert(length(lists:usort(Orders)) >= 45),
    ?assertNotEqual(
        proctor_order:shuffle(?CASES, 7, a_SUITE), proctor_order:shuffle(?CASES, 7, b_SUITE)
    ).

%% A pair has its place by its key, whatever the item is.
keyed_test() ->
    Keys = [one, two, three, four, {group, five}],
    Order = proctor_order:shuffle(Keys, 7, a_SUITE),
    ?assertEqual(
        Order, proctor_order:keyed([{Key, Key} || Key <- Keys], 7, a_SUITE)
    ),
    ?assertEqual(
        [{item, Key} || Key <- Order],
        proctor_order:keyed([{Key, {item, Key}} || Key <- Keys], 7, a_SUITE)
    ),
    ?assertEqual([], proctor_order:keyed([], 7, a_SUITE)).

%% Leaving items out does not move the others past each other.
subset_test() ->
    [
        begin
            Whole = proctor_order:shuffle(?CASES, Seed, a_SUITE),
            Kept = [one, four, five, eight],
            ?assertEqual(
                [Case || Case <- Whole, lists:member(Case, Kept)],
                proctor_order:shuffle(Kept, Seed, a_SUITE)
            )
        end
     || Seed <- lists:seq(0, 50)
    ].
