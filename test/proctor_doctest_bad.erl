-module(proctor_doctest_bad).
-moduledoc "A module whose example is wrong.".

-export([triple/1]).

-doc """
Triples.

```erlang
1> proctor_doctest_bad:triple(2).
5
```
""".
-spec triple(integer()) -> integer().
triple(X) -> X * 3.
