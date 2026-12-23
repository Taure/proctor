# Virtual time

A test that sleeps to let a timer fire, a token bucket refill or a deadline
pass waits on the wall clock. It is slow, and under load it is flaky: the
sleep that was long enough on a laptop is too short on a busy CI runner.
`proctor_clock` replaces the wait with a clock the test moves.

## Making code testable

Read time and set timers through a clock module instead of `erlang`. The
module is `erlang` in production, so production code needs no dependency on
proctor:

```erlang
-module(my_limiter).

clock() -> application:get_env(my_app, clock, erlang).

allow(Bucket) ->
    Now = (clock()):monotonic_time(millisecond),
    refill(Bucket, Now).
```

Keep the clock module where the code already keeps its configuration: an
option of the server or the limiter, a field of a record, or the application
environment. A per-call `application:get_env/3` costs about a tenth of a
microsecond; on a hot path, read it once when the process or the object
starts.

`proctor_clock` has these functions of `erlang`, with the same arguments and
results: `monotonic_time/0,1`, `system_time/0,1`, `send_after/3,4`,
`start_timer/3,4` (option `abs` only), `cancel_timer/1` and `read_timer/1`.

## Testing

```erlang
refill_test() ->
    ok = application:set_env(my_app, clock, proctor_clock),
    ok = proctor_clock:start(),
    Bucket = my_limiter:new(#{rate => 10, per => 1000}),
    [allow = my_limiter:allow(Bucket) || _ <- lists:seq(1, 10)],
    deny = my_limiter:allow(Bucket),
    ok = proctor_clock:advance(100),
    allow = my_limiter:allow(Bucket).
```

The clock belongs to the process that started it. Processes it spawns see
it, also through `proc_lib` (`gen_server:start_link/3` and friends), and so
do pids in `'$callers'`. A process outside that tree, such as a server the
application started, sees it after `proctor_clock:join(Pid)` or
`proctor_clock:join(RegisteredName)`. Every other process gets real time, so
tests that run at the same time each have their own clock, and tests that
never start one are unaffected.

`advance(Ms)` fires the timers that fall due, earliest first. The clock
reads the due time of each timer while its message is delivered, and the
advance waits until the processes that use the clock have handled their
messages before it looks for the next timer. A timer that a handler sets in
the window fires in the same advance.

`timers/0` lists what is pending, for a test that wants to see that a timer
was set at all.

## What it cannot do

The clock is a library: only the code that asks it for the time is on it.
These still run on real time:

- `receive ... after T` and `timer:sleep/1`;
- gen_server and gen_statem timeouts in return values, `state_timeout`,
  event timeouts and generic timeouts, which the behaviours arm with
  `erlang:start_timer/4` inside `gen`;
- the `timer` module, `os:system_time/0,1`, `os:timestamp/0`, logger
  timestamps, timers inside NIFs, ports and drivers;
- other nodes.

A gen_statem that needs virtual time has to arm a timer through the clock
and handle the message as an `info` event, in place of a `state_timeout`.

Knowing that the processes of the clock are done is a heuristic: each one
is in `receive` with an empty message queue. A process blocked in a call to
a process outside the clock looks done; when the reply arrives it may set a
timer after the advance already moved past it. A process that has not
called the clock since it started is unknown to it until it does.

The parent chain stops at a parent that has exited. A process spawned with
plain `spawn` by a short-lived process that never used the clock finds no
clock and needs `join/1`.

## What OTP would need

Transparent virtual time, where code under test needs no clock module, needs
the runtime to do what the library cannot. Go's `testing/synctest` (Go 1.25)
is the model: code started in a bubble sees a fake clock, and time moves
only when every goroutine in the bubble is durably blocked.

A sketch for ERTS:

1. **A time domain per process, inherited at spawn.** Like the group leader,
   a process carries a time domain that `spawn` and friends pass on, and
   `erlang:process_flag(time_domain, D)` sets. The default domain is the
   real clock. ERTS already keeps a time offset per node for time warp; a
   domain is an offset plus a timer wheel of its own.
2. **Time BIFs read the domain.** `erlang:monotonic_time/0,1`,
   `erlang:system_time/0,1`, `os:system_time/0,1` and `erlang:timestamp/0`
   answer from the caller's domain.
3. **Timers live in the domain's wheel.** `erlang:send_after/3,4`,
   `erlang:start_timer/3,4` and, most important, `receive ... after T` arm in
   the domain of the process that sets them. Since `gen`, `gen_statem` and
   `timer` build on these, their timeouts follow without changes.
4. **Durable blocking.** The runtime knows when every process of a domain
   waits in `receive` with no message that can match, and no timer of the
   domain is due. A BIF such as `erlang:time_domain_wait(D)` returns at that
   point, and `erlang:time_domain_advance(D, Time)` moves the domain to the
   next due timer, fires it, waits again, and so on. A message from outside
   the domain wakes a process and makes it non-durable, as a network read
   does in Go.
5. **Edges.** Monitors and links across domains work as today. Timers of
   the BEAM itself (the scheduler, the code server, distribution ticks)
   stay on the real clock. Tracing and `erlang:statistics/1` report real
   time.

With that, a test would start its processes in a fresh domain, call the
code under test unchanged, and advance; `proctor_clock` shows the
semantics on a library level until then.
