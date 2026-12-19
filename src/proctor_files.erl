-module(proctor_files).
-moduledoc false.

-include_lib("kernel/include/file.hrl").

-export([
    suites/2,
    modules/4,
    sources/3,
    built/1,
    tested/2,
    relative/2,
    inside/2,
    single/1,
    paired/1,
    text/1
]).

-export_type([unreadable/0]).

-type unreadable() :: {unreadable, file:filename_all(), file:posix() | badarg}.

-spec suites(file:filename(), [{file:filename(), boolean()}]) ->
    {ok, [proctor_plan:unit()]} | {error, unreadable()}.
suites(Root, Dirs) ->
    try
        {ok,
            lists:usort([
                unit(relative(folder(File), Root), module(File))
             || {Dir, Recursive} <- Dirs,
                File <- files(filename:join(Root, Dir), Recursive),
                source(File),
                lists:suffix("_SUITE.erl", leaf(File))
            ])}
    catch
        throw:{unreadable, _, _} = Reason -> {error, Reason}
    end.

-spec modules(file:filename(), [{file:filename(), boolean()}], [file:filename()], string()) ->
    {ok, [proctor_plan:unit()]} | {error, unreadable()}.
modules(Root, Sources, Tests, Pattern) ->
    try
        Compiled = lists:usort([
            module(File)
         || {Dir, Recursive} <- Sources,
            File <- files(filename:join(Root, Dir), Recursive),
            source(File)
        ]),
        Matched = lists:usort([
            module(File)
         || Dir <- Tests, File <- files(filename:join(Root, Dir), true), matches(File, Pattern)
        ]),
        Covered = Compiled ++ lists:append([paired(Module) || Module <- Compiled]),
        {ok, Compiled ++ (Matched -- Covered)}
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
    case inside(Path, Root) of
        {ok, Rest} -> Rest;
        error -> join(parts(Path))
    end.

-spec inside(file:filename(), file:filename()) -> {ok, file:filename()} | error.
inside(Path, Home) ->
    HomeParts = parts(Home),
    PathParts = parts(Path),
    case lists:prefix(HomeParts, PathParts) of
        true -> {ok, join(lists:nthtail(length(HomeParts), PathParts))};
        false -> error
    end.

-spec sources(file:filename(), [{file:filename(), boolean()}], [file:filename()]) ->
    {ok, #{string() => [file:filename_all()]}} | {error, unreadable()}.
sources(Root, Sources, Tests) ->
    try
        Files =
            [
                File
             || {Dir, Recursive} <- Sources, File <- files(filename:join(Root, Dir), Recursive)
            ] ++
                [File || Dir <- Tests, File <- files(filename:join(Root, Dir), true)],
        Erl = [File || File <- Files, filename:extension(File) =:= ".erl"],
        {ok, maps:groups_from_list(fun module/1, Erl)}
    catch
        throw:{unreadable, _, _} = Reason -> {error, Reason}
    end.

-spec single([string()]) -> [string()].
single(Modules) ->
    Modules -- lists:append([paired(Module) || Module <- Modules]).

-spec paired(string()) -> [string()].
paired(Module) ->
    case lists:suffix("_tests", Module) of
        true -> [];
        false -> [Module ++ "_tests"]
    end.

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
    decoded(filename:rootname(filename:basename(Path)), Path).

-spec leaf(file:filename_all()) -> string().
leaf(Path) ->
    decoded(filename:basename(Path), Path).

-spec folder(file:filename_all()) -> string().
folder(Path) ->
    decoded(filename:dirname(Path), Path).

-doc false.
-spec text(unicode:chardata()) -> string().
text(Name) ->
    case unicode:characters_to_list(Name) of
        Text when is_list(Text) -> Text;
        _ -> error({badarg, Name})
    end.

-spec decoded(file:filename_all(), file:filename_all()) -> string().
decoded(Name, Path) ->
    case unicode:characters_to_list(Name) of
        Text when is_list(Text) -> Text;
        _ -> throw({unreadable, Path, badarg})
    end.

-spec parts(file:filename()) -> [file:filename()].
parts(Path) ->
    [
        Part
     || Part <- [decoded(filename:flatten(Name), Path) || Name <- filename:split(Path)],
        Part =/= "."
    ].

-spec join([file:filename()]) -> file:filename().
join([]) -> ".";
join(Parts) -> filename:join(Parts).
