-module(proctor_tagged).
-moduledoc "A suite for proctor_cth_tests to leave test cases out of by tag.".

-export([all/0, groups/0, slow/0, db/0, both/0, odd/0, broken/0, lone/0]).

all() ->
    [
        plain,
        slow,
        both,
        {group, outer},
        {testcase, slow, [{repeat, 2}]},
        {group, held, [sequence]}
    ].

groups() ->
    [
        {outer, [parallel], [slow, {group, inner}, {deep, [], [db]}]},
        {inner, [], [db, {group, held}]},
        {held, [slow]},
        {spare, [], [lone]},
        not_a_group
    ].

slow() -> [{tags, [slow, also]}].

db() -> [{timetrap, {seconds, 1}}, {tags, [db]}].

both() -> [{tags, [slow]}, {tags, [db]}].

odd() -> [{tags, slow}].

broken() -> error(broken).

lone() -> [{tags, [db]}].
