-module(proctor_doctest_good).
-moduledoc """
A module whose examples hold.

```erlang
1> proctor_doctest_good:double(2).
4
```
""".

-export([double/1, plain/0]).

-doc """
Doubles.

```erlang
1> proctor_doctest_good:double(3).
6
2> proctor_doctest_good:double(-1).
-2
```
""".
-spec double(integer()) -> integer().
double(X) -> X * 2.

-doc "No example here.".
-spec plain() -> ok.
plain() -> ok.
