-module(proctor_doctest_io).
-moduledoc false.

-export([start/0, stop/1]).

-spec start() -> pid().
start() ->
    spawn(fun() -> serve([]) end).

-spec stop(pid()) -> unicode:chardata().
stop(Collector) ->
    Ref = monitor(process, Collector),
    Collector ! {stop, self(), Ref},
    receive
        {Ref, Output} ->
            true = demonitor(Ref, [flush]),
            Output;
        {'DOWN', Ref, process, Collector, _} ->
            []
    end.

serve(Output) ->
    receive
        {io_request, From, ReplyAs, Request} when is_pid(From) ->
            {Reply, Written} = request(Request),
            From ! {io_reply, ReplyAs, Reply},
            serve([Output | Written]);
        {stop, From, Ref} when is_pid(From) ->
            From ! {Ref, Output}
    end.

request({put_chars, Encoding, Chars}) ->
    written(Encoding, Chars);
request({put_chars, Encoding, Module, Function, Args}) when
    is_atom(Module), is_atom(Function), is_list(Args)
->
    written(Encoding, apply(Module, Function, Args));
request({requests, Requests}) when is_list(Requests) ->
    {ok, [element(2, request(Request)) || Request <- Requests]};
request({get_geometry, _}) ->
    {{error, enotsup}, []};
request(getopts) ->
    {[{binary, false}, {encoding, unicode}], []};
request(_) ->
    {{error, request}, []}.

written(Encoding, Chars) ->
    case unicode:characters_to_binary(Chars, Encoding, unicode) of
        Binary when is_binary(Binary) -> {ok, Binary};
        _ -> {{error, put_chars}, []}
    end.
