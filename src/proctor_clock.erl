-module(proctor_clock).
-moduledoc """
A virtual clock for tests, so a test moves time forward instead of sleeping.

The code under test reads time and sets timers through a clock module it is
given, instead of calling `erlang` directly. In production that module is
`erlang` itself; in tests it is `proctor_clock`, which has the same
functions with the same arguments:

```erlang
clock() -> application:get_env(my_app, clock, erlang).

expired(Deadline) -> (clock()):monotonic_time(millisecond) >= Deadline.

arm(Ms) -> (clock()):send_after(Ms, self(), tick).
```

A test starts a clock, which belongs to the calling process, and moves it:

```erlang
ok = application:set_env(my_app, clock, proctor_clock),
ok = proctor_clock:start(),
{ok, Pid} = my_server:start_link(),
ok = proctor_clock:advance(60000),
```

Time stands still until `advance/1`. `advance/1` fires the timers that fall
due, earliest first, each at its own time, and after each one waits until
the processes using the clock have handled their messages, so a timer set
while handling one fires in the same advance if it falls due in time.

## Which clock a process sees

The clock of the first process found among: the calling process, processes
named with `join/1`, the pids in `'$callers'` and `'$ancestors'`, then the
parent chain. Processes the test spawns, also through `proc_lib`, see the
test's clock. The parent chain stops at a parent that has exited, so a
process spawned by a short-lived plain `spawn` that never used the clock
needs `join/1`. Tests running at the same time each have their own. A process
that finds no clock gets real time and real timers, so the same build serves
tests that never start a clock.

## What it cannot do

Only time read and timers set through the clock module are virtual. Real
time still runs for:

- `receive ... after T`, and so `timer:sleep/1`;
- the `Timeout` of `gen_server` and `gen_statem` return values, and
  `gen_statem` `state_timeout`, event and generic timeouts, which the OTP
  behaviours set with `erlang:start_timer/4` themselves;
- the `timer` module, `os:system_time/0,1`, logger timestamps and timers in
  NIFs or ports;
- other nodes.

Code that needs those virtual has to take its timeouts from the clock, for
example by arming a `send_after/3` message instead of returning a timeout.
How `advance/1` knows the clock's processes are done is a heuristic: each
one is waiting in `receive` with an empty message queue. A process blocked
on a call to a process outside the clock counts as done.

See the virtual time guide for what OTP would need to make time virtual
without changes to the code under test.
""".

-export([start/0, stop/0, advance/1, join/1, timers/0]).
-export([
    monotonic_time/0,
    monotonic_time/1,
    system_time/0,
    system_time/1,
    send_after/3,
    send_after/4,
    start_timer/3,
    start_timer/4,
    cancel_timer/1,
    read_timer/1
]).

-define(TABLE, proctor_clock).

-doc "Where a timer message goes: a pid or a registered name.".
-type dest() :: pid() | atom().

-doc """
Start a virtual clock owned by the calling process, at the real time of
now. A clock the process already owned starts over, without its timers. The
clock stops when its owner exits.
""".
-spec start() -> ok.
start() ->
    proctor_clock_keeper:start(self()).

-doc "Stop the clock the calling process owns, dropping its timers.".
-spec stop() -> ok.
stop() ->
    proctor_clock_keeper:stop(self()).

-doc """
Move the caller's clock `Ms` milliseconds forward, firing every timer that
falls due on the way, in order. Raises `no_clock` when the caller sees no
virtual clock, and `{busy, Pids}` when processes of the clock are still not
waiting for messages 4 seconds after a timer fired (application env
`proctor` `clock_settle_limit`, in milliseconds).
""".
-spec advance(non_neg_integer()) -> ok.
advance(Ms) when is_integer(Ms), Ms >= 0 ->
    Owner = owner(),
    {Now, _} = now(Owner),
    fire(Owner, Now + erlang:convert_time_unit(Ms, millisecond, native)).

-doc """
Let `Who`, a pid or a registered name looked up at each call, see the
caller's clock: for a process outside the tree of the test, such as one the
application started. Raises `no_clock` when the caller sees none.
""".
-spec join(dest()) -> ok.
join(Who) when is_pid(Who); is_atom(Who) ->
    true = ets:insert(?TABLE, {{member, Who}, owner()}),
    ok.

-doc """
The timers of the caller's clock, earliest first: milliseconds until each
fires, its destination and the message it sends.
""".
-spec timers() -> [{non_neg_integer(), dest(), term()}].
timers() ->
    Owner = owner(),
    {Now, _} = now(Owner),
    [
        {remaining(Due, Now), Dest, Msg}
     || {{timer, _, Due, _}, {_, Dest, Msg}} <-
            ets:match_object(?TABLE, {{timer, Owner, '_', '_'}, '_'}),
        is_integer(Due),
        is_pid(Dest) orelse is_atom(Dest)
    ].

-doc "As `erlang:monotonic_time/0`, on the caller's clock.".
-spec monotonic_time() -> integer().
monotonic_time() ->
    case clock() of
        none ->
            erlang:monotonic_time();
        Owner ->
            {Now, _} = now(Owner),
            Now
    end.

-doc "As `erlang:monotonic_time/1`, on the caller's clock.".
-spec monotonic_time(erlang:time_unit()) -> integer().
monotonic_time(Unit) ->
    case clock() of
        none -> erlang:monotonic_time(Unit);
        Owner -> erlang:convert_time_unit(element(1, now(Owner)), native, Unit)
    end.

-doc "As `erlang:system_time/0`, on the caller's clock.".
-spec system_time() -> integer().
system_time() ->
    case clock() of
        none ->
            erlang:system_time();
        Owner ->
            {Now, Offset} = now(Owner),
            Now + Offset
    end.

-doc "As `erlang:system_time/1`, on the caller's clock.".
-spec system_time(erlang:time_unit()) -> integer().
system_time(Unit) ->
    case clock() of
        none ->
            erlang:system_time(Unit);
        Owner ->
            {Now, Offset} = now(Owner),
            erlang:convert_time_unit(Now + Offset, native, Unit)
    end.

-doc "As `erlang:send_after/3`, on the caller's clock.".
-spec send_after(non_neg_integer(), dest(), term()) -> reference().
send_after(Time, Dest, Msg) ->
    send_after(Time, Dest, Msg, []).

-doc "As `erlang:send_after/4` with the `abs` option, on the caller's clock.".
-spec send_after(integer(), dest(), term(), [{abs, boolean()}]) -> reference().
send_after(Time, Dest, Msg, Options) ->
    case clock() of
        none ->
            erlang:send_after(Time, Dest, Msg, Options);
        Owner ->
            Ref = make_ref(),
            arm(Owner, due(Owner, Time, Options), Ref, Dest, Msg)
    end.

-doc "As `erlang:start_timer/3`, on the caller's clock.".
-spec start_timer(non_neg_integer(), dest(), term()) -> reference().
start_timer(Time, Dest, Msg) ->
    start_timer(Time, Dest, Msg, []).

-doc "As `erlang:start_timer/4` with the `abs` option, on the caller's clock.".
-spec start_timer(integer(), dest(), term(), [{abs, boolean()}]) -> reference().
start_timer(Time, Dest, Msg, Options) ->
    case clock() of
        none ->
            erlang:start_timer(Time, Dest, Msg, Options);
        Owner ->
            Ref = make_ref(),
            arm(Owner, due(Owner, Time, Options), Ref, Dest, {timeout, Ref, Msg})
    end.

-doc """
As `erlang:cancel_timer/1`: the milliseconds left, or `false`. A timer that
is not virtual is passed on to `erlang:cancel_timer/1`.
""".
-spec cancel_timer(reference()) -> non_neg_integer() | false.
cancel_timer(Ref) ->
    case virtual(Ref) of
        {ok, {timer, Owner, Due, _} = Key} ->
            true = ets:delete(?TABLE, Key),
            true = ets:delete(?TABLE, {ref, Ref}),
            {Now, _} = now(Owner),
            remaining(Due, Now);
        error ->
            erlang:cancel_timer(Ref)
    end.

-doc """
As `erlang:read_timer/1`: the milliseconds left, or `false`. A timer that is
not virtual is passed on to `erlang:read_timer/1`.
""".
-spec read_timer(reference()) -> non_neg_integer() | false.
read_timer(Ref) ->
    case virtual(Ref) of
        {ok, {timer, Owner, Due, _}} ->
            {Now, _} = now(Owner),
            remaining(Due, Now);
        error ->
            erlang:read_timer(Ref)
    end.

due(Owner, Time, Options) when is_integer(Time), is_list(Options) ->
    Absolute =
        case Options of
            [] -> false;
            [{abs, Abs}] when is_boolean(Abs) -> Abs;
            _ -> erlang:error(badarg, [Time, Options])
        end,
    {Now, _} = now(Owner),
    Native = erlang:convert_time_unit(Time, millisecond, native),
    case Absolute of
        true -> Native;
        false when Time >= 0 -> Now + Native;
        false -> erlang:error(badarg, [Time, Options])
    end;
due(_Owner, Time, Options) ->
    erlang:error(badarg, [Time, Options]).

arm(Owner, Due, Ref, Dest, Msg) when is_pid(Dest); is_atom(Dest) ->
    Key = {timer, Owner, Due, erlang:unique_integer([monotonic])},
    true = ets:insert(?TABLE, [{Key, {Ref, Dest, Msg}}, {{ref, Ref}, Key}]),
    Ref;
arm(_Owner, _Due, _Ref, Dest, Msg) ->
    erlang:error(badarg, [Dest, Msg]).

virtual(Ref) ->
    case ets:whereis(?TABLE) of
        undefined ->
            error;
        _ ->
            case ets:lookup(?TABLE, {ref, Ref}) of
                [{_, {timer, _, _, _} = Key}] -> {ok, Key};
                [] -> error
            end
    end.

remaining(Due, Now) ->
    max(0, erlang:convert_time_unit(Due - Now, native, millisecond)).

fire(Owner, Target) ->
    Due = [{{{timer, Owner, '$1', '_'}, '_'}, [{'=<', '$1', Target}], ['$_']}],
    case ets:select(?TABLE, Due, 1) of
        {[{{timer, _, At, _} = Key, {Ref, Dest, Msg}}], _} ->
            true = ets:delete(?TABLE, Key),
            true = ets:delete(?TABLE, {ref, Ref}),
            ok = move(Owner, At),
            ok = deliver(Dest, Msg),
            ok = settle(Owner),
            fire(Owner, Target);
        _ ->
            ok = move(Owner, Target),
            settle(Owner)
    end.

move(Owner, To) ->
    {_, Offset} = now(Owner),
    true = ets:insert(?TABLE, {{now, Owner}, {To, Offset}}),
    ok.

deliver(Dest, Msg) ->
    try erlang:send(Dest, Msg) of
        _ -> ok
    catch
        error:badarg -> ok
    end.

settle(Owner) ->
    Limit = erlang:monotonic_time(millisecond) + limit(),
    settle(Owner, Limit, 0).

settle(_Owner, _Limit, Quiet) when Quiet >= 2 ->
    ok;
settle(Owner, Limit, Quiet) ->
    case [Pid || Pid <- members(Owner), busy(Pid)] of
        [] ->
            erlang:yield(),
            settle(Owner, Limit, Quiet + 1);
        Busy ->
            case erlang:monotonic_time(millisecond) > Limit of
                true ->
                    erlang:error({busy, Busy});
                false ->
                    erlang:yield(),
                    settle(Owner, Limit, 0)
            end
    end.

limit() ->
    case application:get_env(proctor, clock_settle_limit) of
        {ok, Ms} when is_integer(Ms), Ms >= 0 -> Ms;
        _ -> 4000
    end.

members(Owner) ->
    Self = self(),
    Named = [
        Pid
     || Name <- ets:select(?TABLE, [{{{member, '$1'}, Owner}, [{is_atom, '$1'}], ['$1']}]),
        is_atom(Name),
        Pid <- [whereis(Name)],
        is_pid(Pid)
    ],
    Pids = [
        Pid
     || Pid <- ets:select(?TABLE, [{{{member, '$1'}, Owner}, [{is_pid, '$1'}], ['$1']}]),
        is_pid(Pid)
    ],
    lists:usort(Pids ++ Named) -- [Self].

busy(Pid) ->
    case process_info(Pid, [status, message_queue_len]) of
        [{status, waiting}, {message_queue_len, 0}] -> false;
        [{status, suspended}, {message_queue_len, 0}] -> false;
        undefined -> false;
        _ -> true
    end.

owner() ->
    case clock() of
        none -> erlang:error(no_clock);
        Owner -> Owner
    end.

now(Owner) ->
    case ets:lookup(?TABLE, {now, Owner}) of
        [{_, {Now, Offset}}] when is_integer(Now), is_integer(Offset) -> {Now, Offset};
        [] -> erlang:error(no_clock)
    end.

clock() ->
    case ets:whereis(?TABLE) of
        undefined -> none;
        _ -> resolve()
    end.

resolve() ->
    Self = self(),
    case found(Self) of
        none ->
            Named = [Name || {registered_name, Name} <- [process_info(Self, registered_name)]],
            Found =
                case first(Named ++ dictionary('$callers') ++ dictionary('$ancestors')) of
                    none -> parents(parent(Self), 64);
                    Owner -> Owner
                end,
            joined(Found, Self);
        Owner ->
            Owner
    end.

joined(none, _Self) ->
    none;
joined(Owner, Self) ->
    true = ets:insert(?TABLE, {{member, Self}, Owner}),
    Owner.

first([Who | Rest]) ->
    case found(Who) of
        none -> first(Rest);
        Owner -> Owner
    end;
first([]) ->
    none.

parents(undefined, _Depth) ->
    none;
parents(_Pid, 0) ->
    none;
parents(Pid, Depth) ->
    case found(Pid) of
        none -> parents(parent(Pid), Depth - 1);
        Owner -> Owner
    end.

parent(Pid) ->
    case process_info(Pid, parent) of
        {parent, Parent} when is_pid(Parent) -> Parent;
        _ -> undefined
    end.

dictionary(Key) ->
    case get(Key) of
        Whos when is_list(Whos) -> [Who || Who <- Whos, is_pid(Who) orelse is_atom(Who)];
        _ -> []
    end.

found(Who) ->
    case ets:lookup(?TABLE, {member, Who}) of
        [{_, Owner}] when is_pid(Owner) ->
            case ets:member(?TABLE, {now, Owner}) of
                true -> Owner;
                false -> none
            end;
        [] when is_atom(Who) ->
            case whereis(Who) of
                Pid when is_pid(Pid) -> found(Pid);
                undefined -> none
            end;
        _ ->
            none
    end.
