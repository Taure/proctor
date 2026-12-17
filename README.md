# proctor

Splits Common Test and EUnit runs across CI jobs so that each job takes about
the same time.

```
rebar3 proctor ct --shard 2/4
rebar3 proctor eunit --shard 2/4
```

Every job runs one shard. Together the shards run each suite and each module
exactly once.

## Install

```erlang
{project_plugins, [proctor]}.
```

Requires OTP 28 or later.

## Use

Run everything once and record how long each suite and module takes:

```
rebar3 proctor ct --record
rebar3 proctor eunit --record
```

This writes `proctor.timings` in the project root. Commit it. Then run shards:

```
rebar3 proctor ct --shard 1/4
```

```
===> proctor: shard 1/4, 9 of 41 suites, about 3m 5s of 12m 20s, plan 5788194a
===> proctor: running test/lobby_SUITE, test/match_SUITE, ...
```

Without a timings file the shards hold the same number of suites. That still
works, it is only less even.

Both commands take the options of `rebar3 ct` and `rebar3 eunit`. With
`--suite`, `--dir` or `--module` only what is named is split.

### GitHub Actions

```yaml
jobs:
  ct:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        shard: [1, 2, 3, 4]
    steps:
      - uses: actions/checkout@v5
      - uses: erlef/setup-beam@v1
        with:
          version-file: .tool-versions
          version-type: strict
      - run: rebar3 proctor ct --shard ${{ matrix.shard }}/4
```

## How it splits

- A unit is a Common Test suite or an EUnit module. A module and its `_tests`
  module are one unit.
- Units are sorted by recorded time, longest first. Each one goes to the shard
  that is lightest so far.
- A unit without a timing counts as the median of the others.
- The plan depends only on the unit names and the timings file. Jobs that see
  the same commit compute the same plan and print the same `plan` id.

## The timings file

One line for each unit: kind, name, milliseconds.

```
ct test/lobby_SUITE 8412
ct test/match_SUITE 23170
eunit cart 310
```

- `--record` writes only when the run passed.
- `--record` with `--shard` updates the units of that shard and keeps the rest.
- Units that no longer exist are dropped on the next `--record`.
- Old timings make the shards less even. They never drop or repeat a test.
- Set another path with `{proctor, [{timings, "ci/timings"}]}.` in `rebar.config`.

Keep the file in the repository. If jobs of one run read different timings,
for example from a cache that changed between them, they compute different
plans and a suite can be skipped. Compare the `plan` id in the job logs when
in doubt.

## Limits

- The smallest piece is a whole suite or module. One suite that takes half of
  the total time caps what sharding can do.
- Test specs, `--retry` and `eunit_tests` in `rebar.config` are refused. The
  EUnit command takes `--module` but not `--app`, `--dir`, `--file`,
  `--suite`, `--test` or `--generator`.
- Suites are found in the `test` directory of each app and of the project
  root, not in directories below them. This is what `rebar3 ct` does.
- EUnit time is measured for each module as a whole. A module that ends up
  with no tests still counts as a unit.

## Without rebar3

`proctor_plan` and `proctor_timings` do the planning and do not depend on
rebar3. `proctor_cth` is a Common Test hook and `proctor_listener` is an EUnit
listener; both write the timings format.

```erlang
{ok, Timings} = proctor_timings:load("proctor.timings"),
Weights = proctor_plan:weights(Suites, proctor_timings:known(ct, Timings)),
Mine = lists:nth(2, proctor_plan:split(Weights, 4)).
```

## Licence

MIT
