-module(proctor_quarantine_tests).
-include_lib("eunit/include/eunit.hrl").

entries_test() ->
    ?assertEqual(
        {ok, ["a_SUITE", "cart"]}, proctor_quarantine:entries(["cart", "a_SUITE", "cart"])
    ),
    ?assertEqual({ok, []}, proctor_quarantine:entries([])),
    ?assertEqual(error, proctor_quarantine:entries([cart])),
    ?assertEqual(error, proctor_quarantine:entries([""])),
    ?assertEqual(error, proctor_quarantine:entries(["a\nb"])),
    ?assertEqual(error, proctor_quarantine:entries([[$a, 127, $b]])),
    ?assertEqual({ok, [[$a, 126, $b]]}, proctor_quarantine:entries([[$a, 126, $b]])),
    ?assertEqual({ok, [[$a, 128, $b]]}, proctor_quarantine:entries([[$a, 128, $b]])),
    ?assertEqual(error, proctor_quarantine:entries("cart")),
    ?assertEqual(error, proctor_quarantine:entries(cart)).

ct_test() ->
    Held = ["flaky_SUITE:run", "deep_SUITE:outer", "whole_SUITE"],
    ?assert(proctor_quarantine:covered(ct, Held, "flaky_SUITE:run")),
    ?assert(proctor_quarantine:covered(ct, Held, "deep_SUITE:outer:case")),
    ?assert(proctor_quarantine:covered(ct, Held, "deep_SUITE:outer/inner:case")),
    ?assert(proctor_quarantine:covered(ct, Held, "whole_SUITE:anything")),
    ?assertNot(proctor_quarantine:covered(ct, Held, "flaky_SUITE:run_more")),
    ?assertNot(proctor_quarantine:covered(ct, Held, "flaky_SUITE:other")),
    ?assertNot(proctor_quarantine:covered(ct, Held, "deep_SUITE:outer_two:case")),
    ?assertNot(proctor_quarantine:covered(ct, Held, "whole_SUITE_two:case")).

ct_group_test() ->
    ?assertNot(proctor_quarantine:covered(ct, ["outer"], "deep_SUITE:outer/inner:case")),
    ?assertNot(proctor_quarantine:covered(ct, ["outer/inner:case"], "deep_SUITE:outer/inner:case")).

eunit_test() ->
    Held = ["cart:cart_tests:broken_test/0", "stock", "other_tests:slow_test/0"],
    ?assert(proctor_quarantine:covered(eunit, Held, "cart:cart_tests:broken_test/0")),
    ?assert(proctor_quarantine:covered(eunit, Held, "stock:setup (cancelled)")),
    ?assert(proctor_quarantine:covered(eunit, Held, "stock:total_test/0")),
    ?assert(proctor_quarantine:covered(eunit, Held, "other:other_tests:slow_test/0")),
    ?assertNot(proctor_quarantine:covered(eunit, Held, "cart:cart_tests:total_test/0")),
    ?assertNot(proctor_quarantine:covered(eunit, Held, "stocks:total_test/0")).

eunit_cancelled_test() ->
    ?assert(proctor_quarantine:covered(eunit, ["stock:setup"], "stock:setup (cancelled)")),
    ?assertNot(proctor_quarantine:covered(ct, ["stock:setup"], "stock:setup (cancelled)")).

eunit_own_test() ->
    ?assert(proctor_quarantine:covered(eunit, ["cart_tests"], "cart:cart_tests:broken_test/0")),
    ?assertNot(proctor_quarantine:covered(eunit, ["broken_test/0"], "cart_tests:broken_test/0")),
    ?assertNot(
        proctor_quarantine:covered(eunit, ["broken_test/0"], "cart:cart_tests:broken_test/0")
    ).

held_test() ->
    Held = ["flaky_SUITE"],
    ?assertEqual(
        {ok, ["flaky_SUITE:a", "flaky_SUITE:b"]},
        proctor_quarantine:held(ct, Held, ["flaky_SUITE:b", "flaky_SUITE:a"])
    ),
    ?assertEqual(none, proctor_quarantine:held(ct, Held, ["flaky_SUITE:a", "other_SUITE:a"])),
    ?assertEqual(none, proctor_quarantine:held(ct, Held, [])),
    ?assertEqual(none, proctor_quarantine:held(ct, [], ["flaky_SUITE:a"])).
