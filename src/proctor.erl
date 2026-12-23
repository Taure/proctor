-module(proctor).
-moduledoc """
The rebar3 plugin entry point.

Adds `rebar3 proctor ct` and `rebar3 proctor eunit`, which run one shard of
the project's Common Test suites or EUnit modules, and `rebar3 proctor merge`,
which joins the timings files that shard jobs recorded, and
`rebar3 proctor doctest`, which runs the examples in the documentation. The planning itself is
in `m:proctor_plan` and `m:proctor_timings`, which do not depend on rebar3.
""".

-export([init/1]).

-doc false.
-spec init(proctor_run:state()) -> {ok, proctor_run:state()}.
init(State) ->
    {ok, Added} = proctor_prv_ct:init(State),
    {ok, Tested} = proctor_prv_eunit:init(Added),
    {ok, Merged} = proctor_prv_merge:init(Tested),
    proctor_prv_doctest:init(Merged).
