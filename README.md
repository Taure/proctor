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

`--plan` prints every shard and the plan id and runs nothing. `--expect ID`
fails the job when its own plan id is another one. The id is short: it catches
jobs that disagree by accident and is no protection against tampering.

`--times` prints, after the run, where the time went: for the ten slowest
suites or modules, the run time, the part spent inside tests, the rest, and
the number of tests.

```
===> proctor: 362 modules ran for 7m 31s, 5m 39s of it outside the tests
      run   in tests    outside      tests
   3m 37s       0.5s     3m 37s        107  lobby_api
   1m 18s     1m 2s      15.8s         60  match_server
```

The rest is setup and cleanup: fixtures in EUnit, `init_per_suite` and
`init_per_group` in Common Test. A module that spends minutes there and less
than a second in its tests is slow because of what each test sets up. Test
cases that run in parallel can add up to more than the run time.

`--seed` runs in a random order: the suites or modules of the shard, and in
Common Test the test cases of each suite, in `all/0` and inside each group.
`--seed random` picks a seed and prints it. `--seed 4711` repeats that order.

```
===> proctor: random order, repeat it with --seed 4711
```

A run that fails prints the seed once more at its end.

A test that passes only when another one ran before it fails sooner or later,
and the seed brings the failure back. Two suites, or two test cases, keep
their order towards each other under one seed whatever else runs, so the
failure is still there with `--suite` and the same seed. The seed does not
move a suite to another shard.

A group with the `sequence` property keeps its order, and so does a group
with its own `shuffle`. Put test cases that have to run in order in such a
group. A group has its place under its name, so it stays there when its test
cases change. Test cases named with `--case` run in the order given. The
tests inside an EUnit module run in the order of the module.

### Flaky tests

`--retries 2` runs the tests that failed again, up to twice. A test that then
passes is flaky: the run passes, and proctor names it.

```
===> proctor: running 2 failed test cases again: lobby_SUITE:join, match_SUITE:timers/inner:tick
===> proctor: 1 failed test passed when run again. They are flaky:
  match_SUITE:timers/inner:tick
```

The names also go to `_build/test/proctor/ct.flaky` (or `eunit.flaky`), one a
line, so that CI can keep them; the file is gone after a run with none. On
GitHub Actions each one is also a warning on the run. A test that fails every
time fails the run, as without `--retries`.

A failed test counts as flaky only when proctor saw it pass on a retry. A
rerun that passes without having run it fails the run, and so does a test
case that skips itself on the retry: a skip is not a pass.

Common Test runs the failed test cases again, with the groups around them,
from the list rebar3 writes for `rebar3 ct --retry` in the log directory:
without `{ct_readable, false}` in `rebar.config`. That list is used only when
it names as many test cases as Common Test counted failed and skipped. It
leaves out a suite skipped for a missing `require`, and it names a test case
that returned `{skip, _}`, which Common Test does not count. Otherwise
nothing runs again and the run fails.

EUnit runs the modules of the failed tests again, all of each module. A test
that passed before and fails on a retry fails the run, also when it passes on
a later one. A test is
named by the module that ran it and its function, such as
`cart:cart_tests:total_test/0` for a test of `cart_tests` that `cart` runs.
A test EUnit cancelled, as its setup failed, ends in `(cancelled)` and counts
as run again when its module ran again.

With `--cover`, the coverage of the retries is added to that of the first
run. A run that passed only on a retry records no timings. With `--seed`, the seed
is printed when the first run fails, so the order that made a test fail can
be run again. The names in a `.flaky` file come from the tests: read them as
text, never as commands.

A retry hides a test that fails only now and then; naming it is what keeps it
from being forgotten. Look at the list, and fix the tests on it.

### Quarantine

A test known to fail now and then can be put in quarantine until it is fixed:

```erlang
{proctor, [{quarantine, ["match_SUITE:timers/inner:tick", "cart:cart_tests:total_test/0", "lobby_SUITE"]}]}.
```

A quarantined test still runs. When the only tests that failed are
quarantined, the run passes and proctor names them:

```
===> proctor: 1 test failed and is quarantined, so the run passes:
  match_SUITE:timers/inner:tick
```

Any other failure fails the run, as before. The names go to
`_build/test/proctor/ct.quarantined` (or `eunit.quarantined`), and on GitHub
Actions each one is a warning on the run. A run that passed only for the
quarantine records no timings.

Write a test as proctor prints it. The name of a suite, an EUnit module or a
group, such as `lobby_SUITE` or `match_SUITE:timers`, stands for every test
under it. An EUnit test of `cart_tests` that `cart` runs can also be written
`cart_tests:total_test/0`. With `--retries`, the tests that failed run again
first, and the quarantine holds only those that still fail.

Common Test failures are held only when rebar3's list names every test case
Common Test counted failed and skipped, and EUnit failures only when each
belongs to a module, as for `--retries`.

### Tags

Common Test test cases can carry tags, in their info function or for the
whole suite in `suite/0`:

```erlang
suite() -> [{tags, [db]}].

import_everything() -> [{tags, [slow]}].
import_everything(Config) -> ...
```

`--only slow` runs the test cases tagged `slow` and nothing else.
`--exclude slow` runs all but those. Both take a list such as `slow,db`. A
list in `rebar.config` is left out of every run unless `--only` names it:

```erlang
{proctor, [{exclude, [bench]}]}.
```

```
rebar3 proctor ct              # everything but bench
rebar3 proctor ct --only bench # the benchmarks
```

After the run proctor says how many test cases the tags left out. A run
with `--only` that left out every test case fails when it is the only shard,
as a misspelt tag would otherwise pass with no tests; a shard of several only
warns.

A group with no test case left is not run where `all/0` or another group
names it, so its `init_per_group` does not run either. An info function whose
tags are not atoms leaves its test case in, and `{tags, slow}` counts as
`{tags, [slow]}`. Tags do not move a suite to another shard.

`--record` is refused with `--only` or `--exclude`; the `exclude` list in
`rebar.config` is part of every run, so recording with it is fine. A suite
the list leaves empty keeps the time it had, or gets 0 if it had none.
`--group` and `--case` are refused with `--only` or `--exclude`, and the
`exclude` list is not used with them: a group or test case named runs. A
`proctor_cth` in the `ct_hooks` of `ct_opts` is refused whenever proctor
installs its own (`--seed`, `--record`, `--times` or tags), as it would take
over the run. Groups have no tags.

An EUnit module is tagged with an attribute, and `rebar3 proctor eunit` takes
`--only`, `--exclude` and the `exclude` list in `rebar.config` as for
Common Test:

```erlang
-module(price_bench_tests).
-tags([bench]).
```

A module is run or left out as a whole, with the tags of `M` and `M_tests`
together when the two run as one. proctor reads the attribute from the source
file, as it picks the modules before rebar3 compiles them. A module whose tags
are not atoms, or stand inside `-ifdef`, `-ifndef` or `-if`, runs, and does
not count as a match for `--only`; that includes `-ifdef(TEST)`. Tags in an
included `.hrl` file are not seen. `--record` is refused with `--only` or
`--exclude` here as well; a module the `exclude` list leaves out keeps the
time it had.

### GitHub Actions

```yaml
permissions:
  contents: read

jobs:
  ct:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        shard: [1, 2, 3, 4]
    steps:
      - uses: actions/checkout@v5
        with:
          persist-credentials: false
      - uses: erlef/setup-beam@v1
        with:
          version-file: .tool-versions
          version-type: strict
      - run: rebar3 proctor ct --shard ${{ matrix.shard }}/4
```

To have every job check that it runs the same plan, compute the id in one job
and pass it on:

```yaml
  plan:
    runs-on: ubuntu-latest
    outputs:
      id: ${{ steps.plan.outputs.id }}
    steps:
      # checkout and setup-beam as above
      - id: plan
        run: |
          rebar3 proctor ct --shard 1/4 --plan | tee plan.txt
          echo "id=$(grep -o 'proctor: plan [0-9a-f]*' plan.txt | cut -d' ' -f3)" >> "$GITHUB_OUTPUT"
  ct:
    needs: plan
    # matrix as above
      - run: rebar3 proctor ct --shard ${{ matrix.shard }}/4 --expect ${{ needs.plan.outputs.id }}
```

## Waiting in tests

A test that sleeps a fixed time to let something happen is slow when the
sleep is long and flaky when it is short. `include/wait.hrl` waits for the
thing itself:

```erlang
{project_plugins, [{proctor, "0.7.0"}]}.
{profiles, [{test, [{deps, [{proctor, "0.7.0"}]}]}]}.
```

Give the test dependency the same version as the plugin. While
`rebar3 proctor` runs the tests, the dependency's modules replace the
plugin's own.

```erlang
-include_lib("proctor/include/wait.hrl").

job_runs(_Config) ->
    {ok, Id} = jobs:insert(#{worker => mailer}),
    ?wait_until(jobs:state(Id) =:= completed),
    {ok, Pid} = ?wait_match({ok, _}, pool:checkout(), 1000),
    ok = pool:checkin(Pid).
```

`?wait_until(Expr)` evaluates `Expr` until it is `true` and returns `ok`.
`?wait_match(Pattern, Expr)` evaluates `Expr` until its value matches
`Pattern`, guard and bound variables included, and returns that value.
Variables the pattern binds are not bound after the call: match the value it
returns, as above. Write a guard with `andalso`, since a comma ends the
macro argument. Both
check at once, then every 10 ms, and fail after 4 seconds, or after the
timeout in milliseconds given as the last argument. The default stays under
the 5 seconds after which EUnit cancels a test; a longer wait in EUnit needs
a `{timeout, Seconds, Test}` around the test. The failure names the
module, line, expression and the last value:

```
{wait_until_failed, [{module, jobs_SUITE}, {line, 12},
                     {expression, "jobs : state ( Id ) =:= completed"},
                     {timeout, 4000}, {value, false}]}
```

The last value is kept whole in the failure, and Common Test writes it to
its logs. Wait on a field, such as `maps:get(status, State)`, rather than on
a state that holds keys or tokens.

An exception from `Expr` ends the wait at once; catch it in `Expr` to keep
waiting. `Expr` runs to the end each time, so a slow one can run past the
timeout.

`?wait_until` waits for `true` and nothing else: an `Expr` that returns
`{ok, ready}` is tried again until the timeout.

Define `PROCTOR_WAIT_INTERVAL` or `PROCTOR_WAIT_TIMEOUT` before the include
to change the defaults for a module. When a wait replaces a loop of
`timer:sleep(Ms)` tried `Tries` times, give it `Tries * Ms` as its timeout,
or the loop's time limit gets shorter. The macros expand in the test module
and pass no fun to another one; they work in EUnit and Common Test, and
nest.

## Virtual time

A wait does not help when the test waits for time itself: a timer, a
refill, a deadline. `proctor_clock` is a clock the test moves. The code
under test reads time and sets timers through a clock module, `erlang` in
production and `proctor_clock` in tests, which has the same functions:

```erlang
%% code under test
Now = (clock()):monotonic_time(millisecond),
_ = (clock()):send_after(1000, self(), tick),

%% test
ok = application:set_env(my_app, clock, proctor_clock),
ok = proctor_clock:start(),
ok = proctor_clock:advance(1000),
```

The clock belongs to the test process and the processes it starts; tests
that run at the same time each have their own. `advance/1` fires due timers
in order and waits for the processes on the clock to handle each one.
`receive ... after`, `timer:sleep/1` and gen_server and gen_statem timeouts
stay on real time. [Virtual time](docs/virtual-time.md) has the details,
the limits and what OTP would need to make time virtual for unchanged code.

## How it splits

- A unit is a Common Test suite or an EUnit module. A source module and its
  `_tests` module in a test directory are one unit.
- Units are found the way `rebar3 ct` and `rebar3 eunit` find them. After a
  passing run proctor compares the plan with what was compiled. A suite, or a
  module with EUnit tests, that is in no shard fails the job.
- Units are sorted by recorded time, longest first. Each one goes to the shard
  that is lightest so far.
- A unit without a timing counts as the median of the others.
- The plan depends only on the unit names and the timings file. Jobs that see
  the same commit compute the same plan and print the same `plan` id.
- A shard runs its EUnit modules in the order of `rebar3 eunit`: source
  modules first, then the modules of the test directories, each by name.
  Tests that pass only in that order still fail when a shard separates them.
- `rebar3 eunit` runs `helper_tests` twice when `helper.erl` sits beside it in
  a test directory, or when both are source modules. proctor does the same, so
  the test counts of all shards add up to those of a plain run.
- `--plan` says when one unit is the longest shard on its own. More shards do
  not shorten the run then; splitting that suite or module does.

## The timings file

One line for each unit: kind, name, milliseconds.

```
ct test/lobby_SUITE 8412
ct test/match_SUITE 23170
eunit cart 310
```

- `--record` writes only when the run passed.
- A suite that `init_per_suite` skips is recorded with the short time the skip
  took, so a suite switched off there leaves the plan's sums. One that `all/0`
  skips or empties is not measured and keeps the time it had.
- `--record` with `--shard` updates the units of that shard and keeps the rest.
- Units that no longer exist are dropped on the next `--record` of the whole
  project. A run narrowed with `--suite`, `--dir`, `--module` or by `ct_opts`
  only updates what it ran.
- `--record` is refused with `--group`, `--case`, `--only` or `--exclude`,
  which would store the time of a part as that of the suite.
- Suite names are stored relative to the project root, however they were given.
- Old timings make the shards less even. They never drop or repeat a test.
- Set another path with `{proctor, [{timings, "ci/timings"}]}.` in `rebar.config`.

### Recording from sharded jobs

Each job records its own shard, which updates `proctor.timings` in its own
checkout:

```
rebar3 proctor ct --shard 2/4 --record
```

Collect the files of all jobs, for example as build artifacts, and join them
in a checkout of the same commit:

```
rebar3 proctor merge shard-1/proctor.timings shard-2/proctor.timings
```

- A timing that a job changed or added replaces the committed one.
- A unit that a job dropped is dropped, unless another job measured it.
- A file that is missing or holds no timings stops the merge.
- Do not record shard after shard in one checkout. Each recording changes the
  timings, so the next shard computes another plan and tests are skipped or
  repeated.

Keep the file in the repository. If jobs of one run read different timings,
for example from a cache that changed between them, they compute different
plans and a suite can be skipped. The same happens when the shard count in
the matrix is not the same in every job. `--expect` turns both into a failed
job.

## Doc examples

```
rebar3 proctor doctest
```

runs the shell sessions in the `-moduledoc` and `-doc` text of every module
of the project, and in its Markdown docs, with OTP's `ct_doctest`, and fails
when one of them no longer holds:

````erlang
-doc """
Doubles.

```erlang
1> cart:total(2).
4
```
""".
````

```
===> proctor: doc examples: 12 passed (31 blocks), 40 without examples, 0 failed
```

Only code blocks that start at a `1>` prompt run; the
[`ct_doctest`](https://www.erlang.org/doc/apps/common_test/ct_doctest.html)
documentation has the rules. A failure prints what `ct_doctest` printed for
that module or file. The Markdown files are the `extras` of the `ex_doc`
configuration, or `README.md` without one. Inline HTML in them, such as a
centred logo or `<details>`, is read past; `ct_doctest` on its own stops at
it. In `rebar.config`:

```erlang
{proctor, [
    {doctest_files, ["README.md", "guides/usage.md"]},
    {doctest_skip, [my_db, "guides/cluster.md"]}
]}.
```

To run them as part of Common Test instead, with proctor as a test
dependency:

```erlang
all() -> [doctests].

doctests(_Config) -> proctor_doctest:app(my_app).
```

`ct_doctest` came with OTP 29. On OTP 28 the command fails and
`proctor_doctest:app/1` returns `{skip, Reason}`.

## Limits

- The smallest piece is a whole suite or module. One suite that takes half of
  the total time caps what sharding can do.
- Test specs, `--retry` (use `--retries`), `group` or `testcase` in `ct_opts`, and
  `eunit_tests` in `rebar.config` are refused. The EUnit command takes
  `--module` but not `--app`, `--dir`, `--file`, `--suite`, `--test` or
  `--generator`.
- Suites are found in the `test` directory of each app and of the project
  root. Directories below them are searched when rebar3 compiles them: for an
  app with `{extra_src_dirs, [{"test", [{recursive, true}]}]}`, and for the
  root `test` of an umbrella project unless `erlc_compiler` has
  `{recursive, false}`.
- `--dir` cannot name the root of an app or of the project.
- The check after a run reads `_build`. Suite beams left there by an older
  configuration fail it; a fresh build does not have them.
- A timings file that is a symbolic link is refused.
- EUnit time is measured for each module as a whole. A module without tests
  still counts as a unit, and so does every `_SUITE` module, because
  `rebar3 eunit` looks for tests in those as well.
- At most 1024 shards.

## Without rebar3

`proctor_plan` and `proctor_timings` do the planning and do not depend on
rebar3.

`proctor_cth` is a Common Test hook and `proctor_listener` is an EUnit
listener. Each appends one line for every finished suite or module to a
measurement file of your choice. The lines have the timings format, with the
module name as the unit (`ct lobby_SUITE 8412`). Do not point them at the
committed timings file: map the names to your units and write the result with
`proctor_timings:merge/4` and `proctor_timings:save/2`.

`{proctor_cth, #{file => File, seed => 4711}}` also runs the test cases of
each suite in the order of that seed, which is `proctor_order:shuffle/3`.
`only` and `exclude`, lists of tags, leave test cases out as `--only` and
`--exclude` do. The hook then also writes, beside `File`, how many test
cases of each suite it kept (`File.kept`) and left out (`File.left`), and a
time of 0 for a suite it left with none: nothing refuses to record such a
run, so do not point it at the committed timings file.

```erlang
{ok, Timings} = proctor_timings:load("proctor.timings"),
Weights = proctor_plan:weights(Suites, proctor_timings:known(ct, Timings)),
Mine = lists:nth(2, proctor_plan:split(Weights, 4)).
```

## Licence

MIT
