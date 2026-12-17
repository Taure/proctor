-module(proctor_files).
-moduledoc false.

-include_lib("kernel/include/file.hrl").

-export([suites/2, modules/3, relative/2]).

-spec suites(file:filename(), [file:filename()]) -> [proctor_plan:unit()].
suites(Root, Dirs) ->
    lists:usort([
        unit(Dir, module(Name))
     || Dir <- Dirs, Name <- names(filename:join(Root, Dir)), lists:suffix("_SUITE.erl", Name)
    ]).

-spec modules(file:filename(), [file:filename()], [file:filename()]) -> [proctor_plan:unit()].
modules(Root, Sources, Tests) ->
    Found = lists:usort(
        [Module || Dir <- Sources, Module <- walk(filename:join(Root, Dir))] ++
            [module(Name) || Dir <- Tests, Name <- names(filename:join(Root, Dir)), erlang(Name)]
    ),
    Modules = [Module || Module <- Found, not lists:suffix("_SUITE", Module)],
    Modules -- [Module ++ "_tests" || Module <- Modules].

-spec relative(file:filename(), file:filename()) -> file:filename().
relative(Path, Root) ->
    RootParts = parts(Root),
    PathParts = parts(Path),
    case lists:prefix(RootParts, PathParts) of
        true -> join(lists:nthtail(length(RootParts), PathParts));
        false -> join(PathParts)
    end.

-spec unit(file:filename(), string()) -> proctor_plan:unit().
unit(".", Module) -> Module;
unit(Dir, Module) -> lists:append([Dir, "/", Module]).

-spec names(file:filename_all()) -> [file:filename()].
names(Dir) ->
    case file:list_dir(Dir) of
        {ok, Names} -> Names;
        {error, _} -> []
    end.

-spec walk(file:filename_all()) -> [string()].
walk(Dir) ->
    lists:append([entry(filename:join(Dir, Name)) || Name <- names(Dir)]).

-spec entry(file:filename_all()) -> [string()].
entry(Path) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = directory}} -> walk(Path);
        {ok, #file_info{type = regular}} -> [module(Path) || erlang(Path)];
        _ -> []
    end.

-spec erlang(file:filename_all()) -> boolean().
erlang(Name) ->
    filename:extension(Name) =:= ".erl".

-spec module(file:filename_all()) -> string().
module(Path) ->
    unicode:characters_to_list(filename:rootname(filename:basename(Path))).

-spec parts(file:filename()) -> [file:filename()].
parts(Path) ->
    [Part || Part <- filename:split(Path), Part =/= "."].

-spec join([file:filename()]) -> file:filename().
join([]) -> ".";
join(Parts) -> filename:join(Parts).
