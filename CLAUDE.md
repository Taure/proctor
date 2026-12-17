# proctor

A rebar3 plugin and plain Erlang library that splits Common Test and EUnit
runs into shards of about equal run time, one shard for each CI job.

## Layout

- `proctor_plan`, `proctor_timings`: pure. Planning and the timings file. No
  rebar3 calls belong here; other build tools use these two modules.
- `proctor_cth`, `proctor_listener`: measure suites and EUnit modules while
  they run. They write the timings line format through `proctor_timings`.
- `proctor_files`: finds suites and modules on disk.
- `proctor`, `proctor_prv_ct`, `proctor_prv_eunit`, `proctor_run`: the rebar3
  side. They narrow the run with `--suite` or `--module` and hand over to
  rebar3's own `ct` and `eunit` providers.

## Rules

- Every unit must land in exactly one shard. A change to the plan, to unit
  discovery or to the timings format needs a test that shows this still holds.
- The plan must be a function of unit names and the timings file only. Nothing
  machine-specific (absolute paths, directory order, time) may reach it.
- Stale or missing timings may make shards uneven. They must never drop or
  repeat a test.
- A run that failed never writes timings.
- Provider `deps` stay `[{default, lock}]`, the same as rebar3's own test
  providers, so that test-profile dependencies are built.

## Testing

- `rebar3 eunit` covers the pure modules.
- `rebar3 ct` runs `proctor_SUITE`, which generates small projects and drives
  a real `rebar3` on them. It needs `rebar3` on `PATH` and takes about a
  minute.
- eqWAlizer cannot see rebar3's types, so `elp eqwalize-all` reports errors in
  the rebar3-facing modules. CI does not gate on it.

## Roadmap

Sharding is the first piece. Planned on the same recording layer: retries with
flaky marking, a quarantine list, and coverage-based test selection.
