-module(proctor_plan_tests).

-include_lib("eunit/include/eunit.hrl").

weights_known_test() ->
    ?assertEqual(
        #{"a" => 30, "b" => 10}, proctor_plan:weights(["a", "b"], #{"a" => 30, "b" => 10})
    ).

weights_median_test() ->
    Timings = #{"a" => 10, "b" => 20, "c" => 900},
    ?assertMatch(#{"new" := 20}, proctor_plan:weights(["a", "b", "c", "new"], Timings)).

weights_even_test() ->
    ?assertMatch(#{"new" := 10}, proctor_plan:weights(["a", "b", "new"], #{"a" => 10, "b" => 20})).

weights_gone_test() ->
    Timings = #{"a" => 10, "gone" => 900},
    ?assertEqual(#{"a" => 10, "new" => 10}, proctor_plan:weights(["a", "new"], Timings)).

weights_none_test() ->
    ?assertEqual(#{"a" => 1, "b" => 1}, proctor_plan:weights(["a", "b"], #{})).

weights_zero_test() ->
    ?assertEqual(#{"a" => 1}, proctor_plan:weights(["a"], #{"a" => 0})).

split_heavy_test() ->
    Weights = #{"a" => 900, "b" => 300, "c" => 300, "d" => 200, "e" => 100},
    ?assertEqual([["a"], ["b", "c", "d", "e"]], proctor_plan:split(Weights, 2)).

split_ties_test() ->
    Weights = #{"a" => 1, "b" => 1, "c" => 1, "d" => 1},
    ?assertEqual([["a", "c"], ["b", "d"]], proctor_plan:split(Weights, 2)).

split_single_test() ->
    ?assertEqual([["a", "b"]], proctor_plan:split(#{"a" => 5, "b" => 7}, 1)).

split_spare_test() ->
    ?assertEqual([["b"], ["a"], []], proctor_plan:split(#{"a" => 5, "b" => 7}, 3)).

split_none_test() ->
    ?assertEqual([[], []], proctor_plan:split(#{}, 2)).

split_once_test_() ->
    [?_test(once(Size, Count)) || Size <- [0, 1, 7, 40, 200], Count <- [1, 2, 3, 8]].

once(Size, Count) ->
    Weights = generated(Size),
    Plan = proctor_plan:split(Weights, Count),
    ?assertEqual(Count, length(Plan)),
    ?assertEqual(lists:sort(maps:keys(Weights)), lists:sort(lists:append(Plan))),
    Loads = [lists:sum([maps:get(Unit, Weights) || Unit <- Units]) || Units <- Plan],
    Heaviest = lists:max([0 | maps:values(Weights)]),
    ?assert(lists:max(Loads) - lists:min(Loads) =< Heaviest).

generated(Size) ->
    _ = rand:seed(exsss, {Size, 7, 11}),
    #{"unit_" ++ integer_to_list(Number) => rand:uniform(5000) || Number <- lists:seq(1, Size)}.

shard_test_() ->
    [
        ?_assertEqual({ok, {2, 4}}, proctor_plan:shard("2/4")),
        ?_assertEqual({ok, {1, 1}}, proctor_plan:shard("1/1")),
        ?_assertEqual({ok, {12, 12}}, proctor_plan:shard("12/12")),
        ?_assertEqual({ok, {1, 1024}}, proctor_plan:shard("1/1024")),
        ?_assertEqual(error, proctor_plan:shard("1/1025")),
        ?_assertEqual(error, proctor_plan:shard("1/50000000")),
        ?_assertEqual(error, proctor_plan:shard("0/4")),
        ?_assertEqual(error, proctor_plan:shard("5/4")),
        ?_assertEqual(error, proctor_plan:shard("-1/4")),
        ?_assertEqual(error, proctor_plan:shard("2")),
        ?_assertEqual(error, proctor_plan:shard("2/4/6")),
        ?_assertEqual(error, proctor_plan:shard("2/4x")),
        ?_assertEqual(error, proctor_plan:shard("a/b")),
        ?_assertEqual(error, proctor_plan:shard(""))
    ].

digest_test() ->
    Plan = [["a", "c"], ["b"]],
    ?assertEqual(proctor_plan:digest(Plan), proctor_plan:digest(Plan)),
    ?assertNotEqual(proctor_plan:digest(Plan), proctor_plan:digest([["a"], ["b", "c"]])),
    ?assertNotEqual(proctor_plan:digest([["a", "b"], []]), proctor_plan:digest([["a"], ["b"]])),
    ?assertMatch({match, _}, re:run(proctor_plan:digest(Plan), "^[0-9a-f]{8}$")).
