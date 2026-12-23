# proctor

A rebar3 plugin and plain Erlang library that splits Common Test and EUnit
runs into shards of about equal run time, one shard for each CI job.

## Layout

- `proctor_plan`, `proctor_timings`: pure. Planning and the timings file. No
  rebar3 calls belong here; other build tools use these two modules.
- `proctor_order`: pure. The random order of a seed, for units and for the
  test cases of a suite.
- `proctor_cth`, `proctor_listener`: measure suites and EUnit modules while
  they run. They write the timings line format through `proctor_timings`:
  the run time, and beside it the time inside tests and the number of tests,
  which `--times` reports.
- `proctor_tags`: pure. Reads the `-tags` attribute of an EUnit source file
  and decides whether a module runs.
- `proctor_files`: finds suites and modules on disk, and lists what was
  compiled for the check after a run.
- `proctor`, `proctor_prv_ct`, `proctor_prv_eunit`, `proctor_run`: the rebar3
  side. They narrow the run with `--suite` or `--module` and hand over to
  rebar3's own `ct` and `eunit` providers.
- `proctor_retry`: `--retries`. Reads the failed tests (the Common Test
  `retry.spec` rebar3 writes, the `.failed` file `proctor_listener` writes)
  and names the flaky ones. The providers run the failed tests again.
- `proctor_quarantine`: pure. The quarantine list in rebar.config and which
  failed tests it holds. The providers decide a run passes only when it holds
  every remaining failure.
- `include/wait.hrl`: `?wait_until` and `?wait_match` for tests. Macros
  only, no module: a project that includes it needs proctor as a test
  dependency but calls none of its code.
- `proctor_clock`, `proctor_clock_keeper`: a virtual clock for tests with
  the time and timer functions of `erlang`, so code under test takes a clock
  module (`erlang` in production). A clock belongs to the process that
  started it and is found through `'$callers'`, `'$ancestors'`, `join/1` and
  the parent chain; the keeper owns the `proctor_clock` ETS table and drops a
  clock when its owner exits. Limits and the OTP proposal are in
  `docs/virtual-time.md`.
- `proctor_prv_merge`: `rebar3 proctor merge`, which joins the timings files
  that shard jobs recorded. The rule itself is `proctor_timings:combine/2`.
- `proctor_doctest`, `proctor_doctest_io`, `proctor_prv_doctest`:
  `rebar3 proctor doctest` and `proctor_doctest:app/1` for CT. A thin layer
  over OTP 29's `ct_doctest`: each module or file runs in its own process
  under a collecting group leader, verbose, so the output is shown only for
  failures and the passed blocks can be counted. Parsing and running stay
  `ct_doctest`'s. The provider's deps are `[{default, compile}]`, since it
  runs the project's code in rebar3's own VM.

## Rules

- Every unit must land in exactly one shard. A change to the plan, to unit
  discovery or to the timings format needs a test that shows this still holds.
- Discovery follows rebar3, not our own idea of a project. `rebar3 proctor ct`
  and `rebar3 proctor eunit` over all shards must run what plain `rebar3 ct`
  and `rebar3 eunit` run. `proctor_SUITE` compares the counts; keep doing that
  for every new project shape.
- The check after a run (`proctor_run:complete/2`) is the safety net for gaps
  in discovery. It fails the job; it never widens the plan. It runs whenever
  the units come from directories, also directories named in `ct_opts` or
  with `--dir`. Only an explicit list of suites or modules turns it off.
- EUnit pairs `M` with `M_tests` only when `M` does not end in `_tests`. Use
  `proctor_files:paired/1` for that rule, nowhere a hand-written suffix.
- Default EUnit units follow rebar3's own dedupe: a test-directory `M_tests`
  is left out only when `M` is a source module. Any other pair stays two
  units, and its tests run twice, as they do under plain `rebar3 eunit`.
- `proctor_files:modules/4` returns units in rebar3's run order, source
  modules before test-directory modules. A shard runs in the order of the
  unit list it was planned from; the plan itself stays sorted by name.
- `--seed` changes the order inside a shard and nothing else. The seed never
  reaches the plan or its id. The order of a seed is a function of the seed,
  the scope and the item (`erlang:phash2/2`), so it may not change between
  releases: users write seeds down. `proctor_order_tests` pins it. In a suite
  the item is the name of the test case or of the group (`proctor_cth:key/1`),
  never the members or properties of a group.
- `proctor_cth` keeps the seed and the tags in a persistent term, because
  `post_all/3` and `post_groups/2` get no hook state. The term names the
  `ct_util_server` of the run and the hook that put it there.
- Tags, like the seed, act inside a shard only and never reach the plan or
  its id. They are read from the info functions of test cases and `suite/0`
  at the time Common Test lists the test cases, never from source files.
  EUnit modules are the exception: the modules to run are chosen before
  rebar3 compiles them, so `proctor_tags:read/1` reads the `-tags` attribute
  from the source file. A module is kept or left out whole.
  A tag on the command line is compared as text and never made an atom.
- Command-line selectors replace the ones in `ct_opts`, as in rebar3.
- A narrowed run never removes timings of units it did not run.
- The plan must be a function of unit names and the timings file only. Nothing
  machine-specific (absolute paths, directory order, time) may reach it.
- Stale or missing timings may make shards uneven. They must never drop or
  repeat a test.
- A run that failed never writes timings, nor does one that passed only on a
  retry.
- A retry never hides a test: every test that failed and then passed is
  named as flaky, in the output and in `_build/test/proctor/<kind>.flaky`.
- The quarantine never hides a test either: a run passes for it only when it
  holds every failure left after retries, and each held test is named, in the
  output and in `_build/test/proctor/<kind>.quarantined`. A run that passed
  only for the quarantine writes no timings. When proctor cannot name every
  failure (the retry spec count check, an EUnit failure with no module), the
  quarantine holds none.
- Provider `deps` stay `[{default, lock}]`, the same as rebar3's own test
  providers, so that test-profile dependencies are built.

## Testing

- `rebar3 eunit` covers the pure modules.
- `rebar3 ct` runs `proctor_SUITE`, which generates small projects and drives
  a real `rebar3` on them. It needs `rebar3` on `PATH` and takes about a
  minute. Do not assert on measured times beyond a lower bound: write the
  timings file by hand when a case needs a given split.
- `elp eqwalize-all` reports errors and exits 0. Some are in the rebar3-facing
  modules, whose types eqWAlizer cannot see. Others are stdlib calls such as
  `lists:usort/1` that the local elp build types as `term()` on OTP 29. Real
  ones hide among them, so read the list after touching the pure modules. CI
  does not gate on it.

## Roadmap

Sharding, random order, tags, retries with flaky marking, a quarantine list
and a virtual clock are in. Planned: coverage-based test selection.

## Releases

- `ci.yml` runs on pull requests. `release.yml` runs on every push to `main`:
  the same checks, then the `release` job tags a `fix:` or `feat:` merge and
  the `hex-publish` job publishes it to Hex.
- The Hex workload identity names this repository, `release.yml` and the
  `release` environment. Moving those jobs to another file breaks publishing.
- Nobody runs `rebar3 hex publish` by hand. The version comes from the tag.
