-module(proctor_files).
-moduledoc false.

-include_lib("kernel/include/file.hrl").

-export([suites/2, modules/4, built/1, tested/2, relative/2]).

-export_type([unreadable/0]).

-type unreadable() :: {unreadable, file:filename_all(), file:posix() | badarg}.

-spec suites(file:filename(), [file:filename()]) ->
    {ok, [proctor_plan:unit()]} | {error, unreadable()}.
suites(Root, Dirs) ->
    try
        {ok,
            lists:usort([
                unit(Dir, module(Name))
             || Dir <- Dirs,
                Name <- names(filename:join(Root, Dir)),
                lists:suffix("_SUITE.erl", Name)
            ])}
    catch
        throw:{unreadable, _, _} = Reason -> {error, Reason}
    end.

-spec modules(file:filename(), [{file:filename(), boolean()}], [file:filename()], string()) ->
    {ok, [proctor_plan:unit()]} | {error, unreadable()}.
modules(Root, Sources, Tests, Pattern) ->
    try
        Compiled = [
            module(File)
         || {Dir, Recursive} <- Sources,
            File <- files(filename:join(Root, Dir), Recursive),
            source(File)
        ],
        Matched = [
            module(File)
         || Dir <- Tests, File <- files(filename:join(Root, Dir), true), matches(File, Pattern)
        ],
        {ok, single(lists:usort(Compiled ++ Matched))}
    catch
        throw:{unreadable, _, _} = Reason -> {error, Reason}
    end.

-spec built([file:filename_all()]) -> {ok, [string()]} | {error, unreadable()}.
built(Dirs) ->
    try
        {ok,
            lists:usort([
                module(Name)
             || Dir <- Dirs, Name <- names(Dir), lists:suffix("_SUITE.beam", Name)
            ])}
    catch
        throw:{unreadable, _, _} = Reason -> {error, Reason}
    end.

-spec tested([file:filename_all()], [{file:filename_all(), string()}]) ->
    {ok, [string()]} | {error, unreadable()}.
tested(Compiled, Matched) ->
    try
        Found =
            [module(Beam) || Dir <- Compiled, Beam <- beams(Dir), tests(Beam)] ++
                [
                    module(Beam)
                 || {Dir, Pattern} <- Matched,
                    Beam <- beams(Dir),
                    matches(module(Beam) ++ ".erl", Pattern),
                    tests(Beam)
                ],
        {ok, lists:usort(Found)}
    catch
        throw:{unreadable, _, _} = Reason -> {error, Reason}
    end.

-spec relative(file:filename(), file:filename()) -> file:filename().
relative(Path, Root) ->
    RootParts = parts(Root),
    PathParts = parts(Path),
    case lists:prefix(RootParts, PathParts) of
        true -> join(lists:nthtail(length(RootParts), PathParts));
        false -> join(PathParts)
    end.

-spec single([string()]) -> [string()].
single(Modules) ->
    Modules -- [Module ++ "_tests" || Module <- Modules].

-spec unit(file:filename(), string()) -> proctor_plan:unit().
unit(".", Module) -> Module;
unit(Dir, Module) -> lists:append([Dir, "/", Module]).

-spec names(file:filename_all()) -> [file:filename()].
names(Dir) ->
    case file:list_dir(Dir) of
        {ok, Names} -> Names;
        {error, Reason} when Reason =:= enoent; Reason =:= enotdir -> [];
        {error, Reason} -> throw({unreadable, Dir, Reason})
    end.

-spec beams(file:filename_all()) -> [file:filename_all()].
beams(Dir) ->
    [filename:join(Dir, Name) || Name <- names(Dir), filename:extension(Name) =:= ".beam"].

-spec files(file:filename_all(), boolean()) -> [file:filename_all()].
files(Dir, Recursive) ->
    visit(entries(Dir), Recursive, [], #{}).

-spec entries(file:filename_all()) -> [file:filename_all()].
entries(Dir) ->
    [filename:join(Dir, Name) || Name <- names(Dir)].

-spec visit([file:filename_all()], boolean(), [file:filename_all()], #{term() => true}) ->
    [file:filename_all()].
visit([], _Recursive, Files, _Seen) ->
    Files;
visit([Path | Paths], Recursive, Files, Seen) ->
    case file:read_file_info(Path) of
        {ok, #file_info{type = regular}} ->
            visit(Paths, Recursive, [Path | Files], Seen);
        {ok, #file_info{type = directory} = Info} when Recursive ->
            Identity = identity(Path, Info),
            case Seen of
                #{Identity := true} ->
                    visit(Paths, Recursive, Files, Seen);
                #{} ->
                    visit(entries(Path) ++ Paths, Recursive, Files, Seen#{Identity => true})
            end;
        _ ->
            visit(Paths, Recursive, Files, Seen)
    end.

-spec identity(file:filename_all(), file:file_info()) -> term().
identity(Path, #file_info{inode = 0}) -> Path;
identity(_Path, #file_info{major_device = Device, inode = Inode}) -> {Device, Inode}.

-spec source(file:filename_all()) -> boolean().
source(File) ->
    lists:member(filename:extension(File), [".erl", ".yrl", ".xrl"]) andalso
        not lists:prefix("._", module(File)).

-spec matches(file:filename_all(), string()) -> boolean().
matches(File, Pattern) ->
    re:run(filename:basename(File), Pattern, [{capture, none}, unicode]) =:= match.

-spec tests(file:filename_all()) -> boolean().
tests(Beam) ->
    case beam_lib:chunks(Beam, [exports]) of
        {ok, {_, [{exports, Exports}]}} -> [] =/= [Name || {Name, 0} <- Exports, test(Name)];
        _ -> true
    end.

-spec test(atom()) -> boolean().
test(Name) ->
    Text = atom_to_list(Name),
    lists:suffix("_test", Text) orelse lists:suffix("_test_", Text).

-spec module(file:filename_all()) -> string().
module(Path) ->
    case unicode:characters_to_list(filename:rootname(filename:basename(Path))) of
        Module when is_list(Module) -> Module;
        _ -> throw({unreadable, Path, badarg})
    end.

-spec parts(file:filename()) -> [file:filename()].
parts(Path) ->
    [Part || Part <- filename:split(Path), Part =/= "."].

-spec join([file:filename()]) -> file:filename().
join([]) -> ".";
join(Parts) -> filename:join(Parts).
