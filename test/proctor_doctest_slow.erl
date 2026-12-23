-module(proctor_doctest_slow).
-moduledoc "A module whose example never returns.".

-export([hang/0]).

-doc """
Hangs.

```erlang
1> proctor_doctest_slow:hang().
ok
```
""".
-spec hang() -> ok.
hang() ->
    receive
        never -> ok
    end.
