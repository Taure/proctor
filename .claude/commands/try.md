---
description: Try the working tree of proctor on a real project without publishing it. Use when asked to see how proctor splits a given repo.
---

Try the plugin from this checkout on another project.

Ask for the project path if it was not given in $ARGUMENTS.

1. Never edit the target checkout. Add a git worktree beside it:
   `git -C <project> worktree add ../<name>-proctor -b try/proctor origin/<default branch>`
2. In the worktree, copy `src/` of this repo to `_checkouts/proctor/src/` and
   write `_checkouts/proctor/rebar.config` with `{erl_opts, [debug_info]}.`
3. Add `proctor` to `project_plugins` in the worktree's `rebar.config`.
4. Run `rebar3 proctor eunit --record` and `rebar3 proctor ct --record`, then
   each shard of `--shard I/N`, timing every run.
5. Report, for each shard: units, estimated time, measured wall time. Say
   whether the union of the shards equals the unsharded run.
6. Remove the worktree and the `try/proctor` branch.

Do not commit or push anything in the target project.
