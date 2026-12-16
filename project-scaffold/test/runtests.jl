# Tests of project-scaffold. The action repositories whose tags are read are made with
# git in mktempdir(), so that GitHub is not contacted; the packages are generated into
# temporary directories and then judged by what a user would run in them: their own test
# suite, their entry points and the launch check of this workbench.

using Test: @test, @test_throws, @testset
using TOML: TOML

# Git reads neither the configuration of the user nor that of the system here.
ENV["GIT_CONFIG_GLOBAL"] = Sys.iswindows() ? "NUL" : "/dev/null"
ENV["GIT_CONFIG_NOSYSTEM"] = "1"

include(joinpath(@__DIR__, "..", "project-scaffold.jl"))

const TOOL_DIR = normpath(joinpath(@__DIR__, ".."))
const TOOLBOX = normpath(joinpath(TOOL_DIR, ".."))
const SETTINGS = load_settings(joinpath(TOOL_DIR, "config.toml"))
const ACTIONS = Dict(
    "actions/checkout" => 7,
    "julia-actions/setup-julia" => 3,
    "julia-actions/cache" => 3,
    "julia-actions/julia-buildpkg" => 1,
    "julia-actions/julia-runtest" => 1,
    "julia-actions/julia-processcoverage" => 1,
    "julia-actions/julia-docdeploy" => 1,
    "codecov/codecov-action" => 6,
)
const IDENTITY = (
    "GIT_AUTHOR_NAME" => "Test",
    "GIT_AUTHOR_EMAIL" => "test@example.invalid",
    "GIT_COMMITTER_NAME" => "Test",
    "GIT_COMMITTER_EMAIL" => "test@example.invalid",
)
const GUARD = "if: github.event.repository.visibility == 'public'"

function git_run(dir::AbstractString, args::AbstractString...)
    argv = collect(args)
    run(
        pipeline(
            `git -C $dir -c user.name=Test -c user.email=test@example.invalid -c init.defaultBranch=main -c commit.gpgsign=false $argv`;
            stdout = devnull,
            stderr = devnull,
        ),
    )
    return nothing
end

git_text(dir, args...) = String(strip(read(`git -C $dir $(collect(args))`, String)))

"""
    action_host() -> Tuple{String, Dict{String, String}}

A directory holding one repository per action, each with a lightweight tag `vM.0.0` on
its first commit and an annotated tag `vM.2.3` on its second, and the pin each action
must resolve to: the commit of the annotated tag, read with the git command line.
"""
function action_host()
    host = realpath(mktempdir())
    pins = Dict{String, String}()
    for (action, major) in ACTIONS
        repo = joinpath(host, split(action, '/')...)
        mkpath(repo)
        git_run(repo, "init")
        write(joinpath(repo, "action.yml"), "name: $action\n")
        git_run(repo, "add", "-A")
        git_run(repo, "commit", "-m", "feat: first")
        git_run(repo, "tag", "v$major.0.0")
        git_run(repo, "tag", "v$major")
        write(joinpath(repo, "action.yml"), "name: $action\nruns: {}\n")
        git_run(repo, "commit", "-am", "fix: second")
        git_run(repo, "tag", "-a", "v$major.2.3", "-m", "release")
        commit = git_text(repo, "rev-parse", "v$major.2.3^{commit}")
        pins[action] = "$action@$commit # v$major.2.3"
    end
    return host, pins
end

"""
    julia_status(dir, args) -> Int

Exit status of a Julia child process started in `dir` with `args`; a child killed by a
signal gives 128 plus the signal number. Its output is shown when the status is not zero,
so that a failure in the suite explains itself, unless the failure is the expected outcome
(`expected = false`). `julia` is the command that starts Julia, the running one by
default.
"""
function julia_status(
    dir::AbstractString,
    args::Vector{String};
    expected::Bool = true,
    julia::Cmd = Base.julia_cmd(),
)
    command = ignorestatus(Cmd(`$julia --startup-file=no $args`; dir))
    output = IOBuffer()
    process = run(pipeline(command; stdin = devnull, stdout = output, stderr = output))
    status = process.termsignal != 0 ? 128 + process.termsignal : process.exitcode
    (status == 0 || !expected) ||
        println("julia ", join(args, ' '), " in ", dir, ":\n", String(take!(output)))
    return status
end

"""
    floor_copy(dir) -> String

Copy of the generated package `dir` in a new temporary directory, without its manifests
(`Manifest.toml`, `JuliaManifest.toml`, versioned ones, in any subdirectory) and without
`docs/build`, so that another Julia resolves every environment afresh.
"""
function floor_copy(dir::AbstractString)
    target = joinpath(mktempdir(), basename(dir))
    cp(dir, target)
    for (root, _, files) in walkdir(target)
        for file in files
            occursin(r"^(?:Julia)?Manifest(?:-v\d+\.\d+)?\.toml$", file) &&
                rm(joinpath(root, file))
        end
    end
    rm(joinpath(target, "docs", "build"); recursive = true, force = true)
    return target
end

"""
    floor_command(spec) -> Cmd

The command of `PROJECT_SCAFFOLD_FLOOR_JULIA`: the path of an executable as one word,
spaces included, or else a command line split at whitespace (`julia +lts`).
"""
floor_command(spec::AbstractString) =
    isfile(spec) ? Cmd([String(spec)]) : Cmd(String.(split(spec)))

"""
    activation(dir, environment; julia, activate = true) -> Tuple{Int, String, String}

Exit status of a Julia child started in the generated package `dir` that includes the
`activate.jl` of `environment` (`""` for the root, else `bench`, `docs` or `test`), what
`Pkg.is_manifest_current` answers for that environment afterwards (`true`, `false` or
`nothing`, as printed), and the standard error of the child. With `activate = false` the
environment is only activated, so that the answer is the state `activate.jl` would find.
"""
function activation(
    dir::AbstractString,
    environment::AbstractString;
    julia::Cmd = Base.julia_cmd(),
    activate::Bool = true,
)
    place = repr(isempty(environment) ? dir : joinpath(dir, environment))
    first_line =
        activate ? "include(joinpath($place, \"activate.jl\"))" :
        "using Pkg; Pkg.activate($place; io = devnull)"
    # before Julia 1.11 the function takes no path and reads the active project
    current = "VERSION < v\"1.11\" ? Pkg.is_manifest_current() : Pkg.is_manifest_current($place)"
    code = "$first_line\nprint($current)\n"
    command = ignorestatus(Cmd(`$julia --startup-file=no -e $code`; dir))
    out, err = IOBuffer(), IOBuffer()
    process = run(pipeline(command; stdin = devnull, stdout = out, stderr = err))
    return process.exitcode, String(take!(out)), String(take!(err))
end

"Version of the dependency `name` in the manifest of the environment `dir`."
held_version(dir::AbstractString, name::AbstractString) =
    only(TOML.parsefile(joinpath(dir, "Manifest.toml"))["deps"][name])["version"]

"""
    probe_package(host, name, versions) -> NamedTuple

A package `name` as a git repository under `host`, with one commit for each of
`versions`, and the tree of each commit: `(; name, uuid, dir, trees)`.
"""
function probe_package(host::AbstractString, name::AbstractString, versions)
    dir = mkpath(joinpath(host, name))
    uuid = string(Base.UUID(rand(UInt128)))
    git_run(dir, "init")
    trees = String[]
    for version in versions
        write(
            joinpath(dir, "Project.toml"),
            "name = \"$name\"\nuuid = \"$uuid\"\nversion = \"$version\"\n",
        )
        mkpath(joinpath(dir, "src"))
        write(
            joinpath(dir, "src", "$name.jl"),
            "module $name\nversion() = v\"$version\"\nend\n",
        )
        git_run(dir, "add", "-A")
        git_run(dir, "commit", "-m", "release $version")
        push!(trees, git_text(dir, "rev-parse", "HEAD^{tree}"))
    end
    return (; name, uuid, dir, trees)
end

"""
    write_registry(dir, uuid, packages) -> Nothing

The files of a registry `dir` that holds `packages`, each a pair of a
[`probe_package`](@ref) and the number of its versions the registry knows, and a commit.
"""
function write_registry(dir::AbstractString, uuid::AbstractString, packages)
    lines = [
        "name = \"ProbeRegistry\"",
        "uuid = \"$uuid\"",
        "repo = \"$dir\"",
        "",
        "[packages]",
    ]
    for (package, known) in packages
        known == 0 && continue
        push!(
            lines,
            "$(package.uuid) = { name = \"$(package.name)\", path = \"$(package.name)\" }",
        )
        place = mkpath(joinpath(dir, package.name))
        write(
            joinpath(place, "Package.toml"),
            "name = \"$(package.name)\"\nuuid = \"$(package.uuid)\"\nrepo = \"$(package.dir)\"\n",
        )
        entries =
            ["[\"0.$k.0\"]\ngit-tree-sha1 = \"$(package.trees[k])\"\n" for k in 1:known]
        write(joinpath(place, "Versions.toml"), join(entries, "\n"))
    end
    write(joinpath(dir, "Registry.toml"), join(lines, "\n") * "\n")
    git_run(dir, "add", "-A")
    git_run(dir, "commit", "-m", "registry")
    return nothing
end

"""
    registry_refresh_checks(script; julia) -> Nothing

Tests of the root activation script `script` where the project file names a package that
the installed copy of its registry does not know yet. Everything is local: a registry and
two packages as git repositories in a temporary directory, and a depot of the child's own
(`JULIA_DEPOT_PATH`), so that no registry of the user is read or updated. `ProbeA` is held
at 0.1.0 by the manifest while the registry upstream has 0.2.0 as well, and `ProbeB` is
known upstream only. The script updates the registries, with one line on stderr, and
resolves again at the versions held: `ProbeB` enters the manifest and `ProbeA` stays at
0.1.0, where an update would have moved it. A package that no registry knows, after the
update as before it, ends the script in Pkg's error after that line, with the manifest as
it was.
"""
function registry_refresh_checks(script::AbstractString; julia::Cmd = Base.julia_cmd())
    host = realpath(mktempdir())
    a = probe_package(host, "ProbeA", ["0.1.0", "0.2.0"])
    b = probe_package(host, "ProbeB", ["0.1.0"])
    registry = mkpath(joinpath(host, "registry"))
    registry_uuid = string(Base.UUID(rand(UInt128)))
    git_run(registry, "init")
    write_registry(registry, registry_uuid, [a => 1])
    depot = mkpath(joinpath(host, "depot"))
    env = mkpath(joinpath(host, "Probe"))
    write(joinpath(env, "Project.toml"), "[deps]\nProbeA = \"$(a.uuid)\"\n")
    child(code) = addenv(
        ignorestatus(Cmd(`$julia --startup-file=no -e $code`; dir = env)),
        "JULIA_DEPOT_PATH" => depot,
        "JULIA_PKG_SERVER" => "",
    )
    setup = """
    using Pkg
    Pkg.Registry.add(Pkg.RegistrySpec(; url = $(repr(registry))); io = devnull)
    Pkg.activate($(repr(env)); io = devnull)
    Pkg.resolve(; io = devnull)
    """
    @test success(pipeline(child(setup); stdout = devnull, stderr = devnull))
    @test held_version(env, "ProbeA") == "0.1.0"
    # upstream the registry learns ProbeA 0.2.0 and ProbeB, the installed copy does not
    write_registry(registry, registry_uuid, [a => 2, b => 1])
    write(
        joinpath(env, "Project.toml"),
        "[deps]\nProbeA = \"$(a.uuid)\"\nProbeB = \"$(b.uuid)\"\n",
    )
    cp(script, joinpath(env, "activate.jl"))
    run_script() = begin
        err = IOBuffer()
        process = run(
            pipeline(
                child("include(\"activate.jl\"); using ProbeB; print(ProbeB.version())");
                stdout = devnull,
                stderr = err,
            ),
        )
        (process.exitcode, String(take!(err)))
    end
    line = "activate: Probe needs a package that the installed registries do not know (expected package `"
    status, err = run_script()
    @test status == 0
    @test count(line, err) == 1
    @test occursin("to be registered); updating the registries\n", err)
    @test held_version(env, "ProbeB") == "0.1.0"
    @test held_version(env, "ProbeA") == "0.1.0"
    # a package that no registry knows
    manifest = read(joinpath(env, "Manifest.toml"), String)
    open(joinpath(env, "Project.toml"), "a") do io
        println(io, "NoSuchPackage0x = \"$(Base.UUID(rand(UInt128)))\"")
    end
    status, err = run_script()
    @test status != 0
    @test count(line, err) == 1
    @test count("expected package `NoSuchPackage0x", err) == 2
    @test read(joinpath(env, "Manifest.toml"), String) == manifest
    return nothing
end

"""
    stale_manifest_checks(dir, environment, name, bound; julia) -> Nothing

Tests of the `activate.jl` of `environment` (`""` for the root) of the generated package
`dir` on a manifest older than its project file, made in a copy of `dir` that keeps its
manifests. `name` is a registered dependency of that environment and `bound` its
`[compat]` entry as generated. First the bound is set to the versions below the one the
manifest holds: that version is excluded, and the environment has to be resolved anew,
with one line on stderr, at an older version. Then the bound is widened to admit both:
the manifest is stale again and has to be resolved at the older version it holds,
without a word, where an update would take the newer one.
"""
function stale_manifest_checks(
    dir::AbstractString,
    environment::AbstractString,
    name::AbstractString,
    bound::AbstractString;
    julia::Cmd = Base.julia_cmd(),
)
    copy = joinpath(mktempdir(), basename(dir))
    cp(dir, copy)
    place = isempty(environment) ? copy : joinpath(copy, environment)
    project_path = joinpath(place, "Project.toml")
    generated = read(project_path, String)
    entry = "$name = \"$bound\""
    @test count(entry, generated) == 1
    @test activation(copy, environment; julia, activate = false)[2] == "true"
    held = held_version(place, name)
    write(project_path, replace(generated, entry => "$name = \"< $held\""))
    @test activation(copy, environment; julia, activate = false)[2] == "false"
    status, current, err = activation(copy, environment; julia)
    @test (status, current) == (0, "true")
    @test occursin(
        "activate: the manifest of $(basename(place)) does not resolve at its versions (",
        err,
    )
    @test occursin("); updating the environment\n", err)
    older = held_version(place, name)
    @test VersionNumber(older) < VersionNumber(held)
    write(project_path, replace(generated, entry => "$name = \"< $held, $bound\""))
    @test activation(copy, environment; julia, activate = false)[2] == "false"
    status, current, err = activation(copy, environment; julia)
    @test (status, current) == (0, "true")
    @test !occursin("activate:", err)
    @test held_version(place, name) == older
    # a manifest older than its project file in a tree that cannot be written: no refusal
    # of the resolver, so the script ends in what stopped the resolution, without a line
    # and without an update
    write(project_path, generated)
    @test activation(copy, environment; julia, activate = false)[2] == "false"
    manifest = read(joinpath(place, "Manifest.toml"), String)
    run(`chmod -R a-w $copy`)
    if can_write(place)
        @info "tree that cannot be written not tested: this user writes into it all the same"
    else
        status, _, err = activation(copy, environment; julia)
        @test status != 0
        @test !occursin("activate:", err)
        @test read(joinpath(place, "Manifest.toml"), String) == manifest
    end
    run(`chmod -R u+w $copy`)
    return nothing
end

"""
    follows_package_checks(dir, environment, name, bound; julia, resolves) -> Nothing

Tests that the `activate.jl` of the auxiliary `environment` of the generated package
`dir` follows a change in the project file of the package, which it takes by path, in a
copy of `dir` that keeps its manifests. First the package gains a dependency, the
standard library Dates: the manifest of the environment is current by its own project
file, and has to name Dates under the package afterwards. Then the `[compat]` entry
`bound` of the registered dependency `name` of the package is set below the version the
manifest of the environment holds: it has to hold an older one afterwards. `resolves`
says whether the script resolves the manifest itself, as from Julia 1.11 on, and then
has to say on stderr that it did not resolve; before that the package is developed at
every run, without a word.
"""
function follows_package_checks(
    dir::AbstractString,
    environment::AbstractString,
    name::AbstractString,
    bound::AbstractString;
    julia::Cmd = Base.julia_cmd(),
    resolves::Bool = true,
)
    copy = joinpath(mktempdir(), basename(dir))
    cp(dir, copy)
    place = joinpath(copy, environment)
    project_path = joinpath(copy, "Project.toml")
    generated = read(project_path, String)
    package = TOML.parse(generated)["name"]
    of_package() =
        only(TOML.parsefile(joinpath(place, "Manifest.toml"))["deps"][package])["deps"]
    @test activation(copy, environment; julia)[1] == 0
    @test !("Dates" in of_package())
    @test count("[deps]\n", generated) == 1
    gained = replace(
        generated,
        "[deps]\n" => "[deps]\nDates = \"ade2ca70-3891-5945-98fb-dc099432e06a\"\n",
    )
    write(project_path, gained)
    status, _, err = activation(copy, environment; julia)
    @test status == 0
    @test !occursin("activate:", err)
    @test "Dates" in of_package()
    entry = "$name = \"$bound\""
    @test count(entry, gained) == 1
    held = held_version(place, name)
    write(project_path, replace(gained, entry => "$name = \"< $held\""))
    status, _, err = activation(copy, environment; julia)
    @test status == 0
    @test occursin(
        "activate: the manifest of $environment does not resolve at its versions (",
        err,
    ) == resolves
    @test VersionNumber(held_version(place, name)) < VersionNumber(held)
    return nothing
end

"""
    falls_back_checks(dir, environment, name, bound; julia) -> Nothing

Tests of what the `activate.jl` of the auxiliary `environment` of the generated package
`dir` does, from Julia 1.11 on, where its manifest cannot be resolved again, each in a
copy of `dir` that keeps its manifests. `name` is a registered dependency of the package
and `bound` its `[compat]` entry.

With the bound of the package set to a version no registry has, the project file of the
environment unchanged: the resolver refuses twice, two lines on stderr, the manifest as
it was, and the environment activated. For a manifest written by another patch release
of Julia in a tree that cannot be written, where the resolution would rewrite it: no
refusal of the resolver, so no update is tried, one line, the manifest as it was, and the
environment activated. With a bound in the project file of the environment itself that
nothing meets: the first line and an error, as in the root script. And in a tree that
cannot be written under a changed project file of the environment itself: the error,
without a line and without an update.
"""
function falls_back_checks(
    dir::AbstractString,
    environment::AbstractString,
    name::AbstractString,
    bound::AbstractString;
    julia::Cmd = Base.julia_cmd(),
)
    first_line = "activate: the manifest of $environment does not resolve at its versions ("
    second_line = "activate: $environment could not be updated either ("
    kept = "); going on with its manifest as it is\n"
    third_line = "activate: the manifest of $environment could not be resolved again ("
    left = "); going on with it as it is\n"
    fresh() = (copy = joinpath(mktempdir(), basename(dir)); cp(dir, copy); copy)

    copy = fresh()
    manifest = joinpath(copy, environment, "Manifest.toml")
    @test activation(copy, environment; julia)[1] == 0
    project_path = joinpath(copy, "Project.toml")
    generated = read(project_path, String)
    entry = "$name = \"$bound\""
    @test count(entry, generated) == 1
    write(project_path, replace(generated, entry => "$name = \"=99.99.99\""))
    before = read(manifest, String)
    status, _, err = activation(copy, environment; julia)
    @test status == 0
    @test occursin(first_line, err) && occursin(second_line, err) && occursin(kept, err)
    @test read(manifest, String) == before

    copy = fresh()
    manifest = joinpath(copy, environment, "Manifest.toml")
    @test activation(copy, environment; julia)[1] == 0
    running = VersionNumber(readchomp(`$julia --startup-file=no -e 'print(VERSION)'`))
    other = VersionNumber(
        running.major,
        running.minor,
        running.patch == 0 ? 1 : running.patch - 1,
    )
    text = read(manifest, String)
    @test count("julia_version = \"$running\"", text) == 1
    write(
        manifest,
        replace(text, "julia_version = \"$running\"" => "julia_version = \"$other\""),
    )
    before = read(manifest, String)
    run(`chmod -R a-w $copy`)
    if can_write(joinpath(copy, environment))
        @info "tree that cannot be written not tested: this user writes into it all the same"
    else
        status, _, err = activation(copy, environment; julia)
        @test status == 0
        @test occursin(third_line, err) && occursin(left, err)
        @test !occursin(first_line, err) && !occursin(second_line, err)
        @test read(manifest, String) == before
        # the same tree under a project file of the environment that has changed: Pkg
        # reads the manifest as stale, and the script ends in what stopped the resolution
        run(`chmod -R u+w $copy`)
        own_path = joinpath(copy, environment, "Project.toml")
        own = read(own_path, String)
        package = TOML.parsefile(joinpath(copy, "Project.toml"))["name"]
        @test count("[compat]\n", own) == 1
        write(own_path, replace(own, "[compat]\n" => "[compat]\n$package = \"0\"\n"))
        @test activation(copy, environment; julia, activate = false)[2] == "false"
        run(`chmod -R a-w $copy`)
        status, _, err = activation(copy, environment; julia)
        @test status != 0
        @test !occursin("activate:", err)
        @test read(manifest, String) == before
    end
    run(`chmod -R u+w $copy`)

    copy = fresh()
    @test activation(copy, environment; julia)[1] == 0
    own_path = joinpath(copy, environment, "Project.toml")
    own = read(own_path, String)
    package = TOML.parsefile(joinpath(copy, "Project.toml"))["name"]
    @test count("[compat]\n", own) == 1
    @test !occursin("\n$package = \"", split(own, "[compat]\n")[2])
    write(own_path, replace(own, "[compat]\n" => "[compat]\n$package = \"99\"\n"))
    status, _, err = activation(copy, environment; julia)
    @test status != 0
    @test occursin(first_line, err)
    @test !occursin(second_line, err)
    return nothing
end

"Whether a file can be made in `dir`, which a mode of 0555 does not settle for root."
function can_write(dir::AbstractString)
    probe = joinpath(dir, "probe")
    try
        touch(probe)
    catch err
        err isa Base.IOError || rethrow()
        return false
    end
    rm(probe)
    return true
end

"Lines of `text` that are no comments, on one line with single spaces."
code_of(text::AbstractString) = replace(
    join(filter(line -> !startswith(lstrip(line), "#"), split(text, '\n')), ' '),
    r"\s+" => " ",
)

"Statuses of the launch check of `dir`: check id => `ok`, `FAIL`, `note` or `waived`."
function launch_statuses(dir::AbstractString, slug::AbstractString)
    script = joinpath(TOOLBOX, "launch-check", "launch-check.jl")
    command = ignorestatus(
        `$(Base.julia_cmd()) --startup-file=no $script $dir --repository $slug`,
    )
    text = read(pipeline(command; stderr = devnull), String)
    statuses = Dict{String, String}()
    for line in split(text, '\n')
        m = match(r"^(ok|FAIL|note|waived)\s+(\S+)$", line)
        m === nothing || (statuses[m.captures[2]] = m.captures[1])
    end
    return statuses
end

tracked(dir) = sort!(String.(split(git_text(dir, "ls-files"), '\n')))
project(dir, parts...) = TOML.parsefile(joinpath(dir, parts..., "Project.toml"))

const COMMON_FILES = [
    ".JuliaFormatter.toml",
    ".github/dependabot.yml",
    ".github/workflows/CI.yml",
    ".github/workflows/Format.yml",
    ".gitignore",
    "CITATION.cff",
    "LICENSE",
    "Project.toml",
    "README.md",
    "activate.jl",
    "bench/Project.toml",
    "bench/activate.jl",
    "bench/benchmarks.jl",
    "docs/Project.toml",
    "docs/activate.jl",
    "docs/make.jl",
    "docs/src/index.md",
    "src/Spectra.jl",
    "test/Project.toml",
    "test/activate.jl",
    "test/runtests.jl",
]
const PIPELINE_FILES = ["configs/minimal.toml", "scripts/run.jl"]

@testset "project-scaffold" begin
    @testset "helpers of the suite" begin
        # a child killed by a signal is no success
        @test julia_status(
            mktempdir(),
            ["-e", "ccall(:raise, Cint, (Cint,), 9)"];
            expected = false,
        ) == 137
        @test julia_status(mktempdir(), ["-e", "exit(3)"]; expected = false) == 3
        # a path with a space runs as one executable
        dir = joinpath(mktempdir(), "with space")
        mkpath(dir)
        link = joinpath(dir, "julia")
        symlink(first(Base.julia_cmd().exec), link)
        @test floor_command(link) == Cmd([link])
        @test julia_status(dir, ["-e", "exit(0)"]; julia = floor_command(link)) == 0
        @test floor_command("julia +lts") == `julia +lts`
    end

    @testset "settings" begin
        @test (SETTINGS.julia, SETTINGS.license, SETTINGS.style, SETTINGS.branch) ==
              ("1.10", "MIT", "blue", "main")
        @test SETTINGS.actions == ACTIONS
        @test SETTINGS.host == "https://github.com"
        @test SETTINGS.compat_extra == Dict("JET" => ["0.9"])
        defaults = validate_settings(Dict{String, Any}())
        @test all(
            getfield(defaults, name) == getfield(SETTINGS, name) for
            name in fieldnames(Settings)
        )
        bad(raw) = validate_settings(raw)
        @test_throws "colour" bad(Dict("package" => Dict("colour" => 1)))
        @test_throws "figures" bad(Dict("figures" => Dict()))
        @test_throws "julia" bad(Dict("package" => Dict("julia" => "1.10.2")))
        @test_throws "julia" bad(Dict("package" => Dict("julia" => 1.10)))
        # below the floor the generated test environment does not resolve; above the
        # running Julia nothing can be resolved for it
        @test_throws "at least 1.10" bad(Dict("package" => Dict("julia" => "1.9")))
        @test_throws "above the Julia" bad(Dict("package" => Dict("julia" => "9.0")))
        @test_throws "julia" bad(Dict("package" => Dict("julia" => "1.10\n")))
        current = "$(VERSION.major).$(VERSION.minor)"
        @test bad(Dict("package" => Dict("julia" => current))).julia == current
        # and the names git itself refuses
        for branch in (
            "ma in",
            "ma\"in",
            "main\n",
            "-main",
            "a..b",
            "",
            "main.lock",
            "main/",
            "a//b",
            "a/.b",
            "main.",
            "a.lock/b",
        )
            @test_throws "branch" bad(Dict("package" => Dict("branch" => branch)))
        end
        @test bad(Dict("package" => Dict("branch" => "release/1.x"))).branch ==
              "release/1.x"
        @test_throws "style" bad(Dict("package" => Dict("style" => "default")))
        @test_throws "actions/checkout" bad(
            Dict("actions" => Dict("actions/checkout" => true)),
        )
        # a table in the file replaces the default one and must name every action in use
        partial = Dict("actions" => Dict("actions/checkout" => 7))
        @test_throws "is missing" bad(partial)
        moved = bad(Dict("actions" => merge(ACTIONS, Dict("actions/checkout" => 8))))
        @test moved.actions["actions/checkout"] == 8
        @test_throws "JET" bad(Dict("compat_extra" => Dict("JET" => "0.9")))
        @test_throws "not a compat entry" bad(
            Dict("compat_extra" => Dict("JET" => ["0.9.x"])),
        )
        # licences by the SPDX identifier PkgTemplates has a text for; its legacy aliases
        # would reach CITATION.cff unmapped
        @test bad(Dict("package" => Dict("license" => "BSD-3-Clause"))).license ==
              "BSD-3-Clause"
        for alias in ("BSD3", "ASL", "GPL-3.0+", "Foo")
            @test_throws "license" bad(Dict("package" => Dict("license" => alias)))
        end
        @test_throws "host" bad(Dict("remote" => Dict("host" => 1)))
        @test_throws ArgumentError load_settings(joinpath(mktempdir(), "absent.toml"))
    end

    @testset "names and authors" begin
        @test package_name("Spectra.jl") == "Spectra"
        @test package_name("Spectra2D") == "Spectra2D"
        for text in
            ("spectra", "My-Pkg", "Spectra.jl.jl", "", "2Fast", "Spectra Kit", ".jl")
            @test_throws ArgumentError package_name(text)
        end
        @test parse_authors("Jane Doe, John Roe") == ["Jane Doe", "John Roe"]
        @test parse_authors("  Paul-Adrian Gogîță ") == ["Paul-Adrian Gogîță"]
        for text in
            ("", " , ", "Jane,,John", "Jane Doe <jane@example.org>", "jane@example.org")
            @test_throws ArgumentError parse_authors(text)
        end
        # characters that would end a string literal or be interpolated where names go
        for text in (
            "Jane \"JJ\" Doe",
            "Jane \\ Doe",
            "Jane \$HOME",
            "Jane\tDoe",
            "Jane Doe, John\nRoe",
        )
            @test_throws ArgumentError parse_authors(text)
        end
        @test_throws ArgumentError package_name("Spectra\n")
        # the name of a module the generated environments load
        for name in ("Test", "JET.jl", "Documenter", "Base")
            @test_throws "load" package_name(name)
        end
        for text in ("A {B", "A }B", "Jane \xff Doe")
            @test_throws ArgumentError parse_authors(text)
        end
        @test cff_authors(["Jane Doe"]) ==
              "  - family-names: \"Doe\"\n    given-names: \"Jane\""
        @test cff_authors(["Mary Ann Smith", "CERN"]) ==
              "  - family-names: \"Smith\"\n    given-names: \"Mary Ann\"\n  - name: \"CERN\""
    end

    @testset "pins" begin
        sha(c) = repeat(string(c), 40)
        listing = join(
            [
                "$(sha('a'))\trefs/tags/v6.0.2",
                "$(sha('b'))\trefs/tags/v7",
                "$(sha('c'))\trefs/tags/v7.0.0",
                "$(sha('d'))\trefs/tags/v7.0.9",
                "$(sha('e'))\trefs/tags/v7.0.10",
                "$(sha('f'))\trefs/tags/v7.0.10^{}",
                "$(sha('1'))\trefs/tags/v7.1.0-rc.1",
                "$(sha('2'))\trefs/tags/v8.0.0",
                "$(sha('3'))\trefs/heads/main",
                "",
            ],
            "\n",
        )
        # the highest release of the series, numerically; the commit of an annotated tag
        @test select_pin(listing, 7) == (sha('f'), "v7.0.10")
        @test select_pin(listing, 6) == (sha('a'), "v6.0.2")
        @test select_pin(listing, 8) == (sha('2'), "v8.0.0")
        @test select_pin(listing, 9) === nothing
        @test select_pin("", 7) === nothing

        host, pins = action_host()
        local_settings = Settings("1.10", "MIT", "blue", "main", ACTIONS, host, Dict())
        @test resolve_pins(local_settings) == pins
        newer = Settings(
            "1.10",
            "MIT",
            "blue",
            "main",
            Dict("actions/checkout" => 8),
            host,
            Dict(),
        )
        @test_throws "actions/checkout" resolve_pins(newer)
        absent =
            Settings("1.10", "MIT", "blue", "main", Dict("org/absent" => 1), host, Dict())
        @test_throws "org/absent" resolve_pins(absent)
    end

    @testset "compat, rendering, project files" begin
        @test compat_entry(v"1.2.3") == "1"
        @test compat_entry(v"2.0.0") == "2"
        @test compat_entry(v"0.8.19") == "0.8"
        @test compat_entry(v"0.0.3") == "0.0.3"
        @test compat_entry(v"0.13.5", ["0.9"]) == "0.9, 0.13"
        @test compat_entry(v"0.9.20", ["0.9"]) == "0.9"
        @test compat_entry(v"1.11.0", ["0.7"]) == "0.7, 1"

        version = formatter_version()
        @test occursin(r"^\d+\.\d+\.\d+$", version)
        @test occursin(
            "JuliaFormatter = \"=$version\"",
            read(joinpath(TOOLBOX, "formatter", "Project.toml"), String),
        )

        values = Dict("PKG" => "Spectra", "PIN a/b" => "a/b@0 # v1", "RAW" => "<<PKG>>")
        @test render("using <<PKG>>\n- uses: <<PIN a/b>>\n", values) ==
              "using Spectra\n- uses: a/b@0 # v1\n"
        # GitHub expressions pass, inserted text is not read again
        @test render("\${{ matrix.version }} <<RAW>>", values) ==
              "\${{ matrix.version }} <<PKG>>"
        @test_throws "MISSING" render("<<PKG>> <<MISSING>>", values)

        table = Dict{String, Any}(
            "version" => "0.1.0",
            "name" => "Spectra",
            "authors" => ["Jane Doe", "John Roe"],
            "uuid" => "00000000-0000-0000-0000-000000000001",
            "compat" => Dict("julia" => "1.10", "Aqua" => "0.8"),
            "sources" => Dict("Spectra" => Dict("path" => "..")),
            "deps" => Dict(
                "Test" => "8dfed614-e22c-5e08-85e1-65c5234f0b40",
                "Aqua" => "4c88cf16-eb10-579e-8560-4a9242c79595",
            ),
        )
        text = project_text(table)
        @test TOML.parse(text) == table
        @test endswith(text, "\"\n") && !endswith(text, "\n\n")
        order(names...) = issorted([findfirst(name, text)[1] for name in names])
        @test order(
            "name =",
            "uuid =",
            "authors =",
            "version =",
            "[deps]",
            "[sources]",
            "[compat]",
        )
        @test order("Aqua = \"4c88", "Test = \"8dfe")
        @test order("Aqua = \"0.8\"", "julia = \"1.10\"")
        @test occursin("Spectra = {path = \"..\"}", text)
        @test project_text(Dict("compat" => Dict("julia" => "1.10"), "deps" => Dict())) ==
              "[compat]\njulia = \"1.10\"\n"

        before = Base.active_project()
        resolved = resolve_packages(["Test", "TOML"])
        @test resolved["Test"][1] == "8dfed614-e22c-5e08-85e1-65c5234f0b40"
        @test resolved["TOML"][1] == "fa267f1f-6049-4f14-aa54-33bafae1ed76"
        @test resolved["TOML"][2] isa VersionNumber
        @test Base.active_project() == before == joinpath(TOOL_DIR, "Project.toml")
        # also when the registry does not know a name
        @test_throws Exception resolve_packages(["NoSuchPackage0x"])
        @test Base.active_project() == before
    end

    @testset "template values" begin
        pins = Dict(
            action => "$action@$(repeat('0', 40)) # v1.0.0" for action in keys(ACTIONS)
        )
        request = Request(
            "Spectra",
            "/tmp",
            "user",
            ["Jane Doe", "CERN"],
            "1.11",
            true,
            true,
            true,
        )
        values = template_values(request, SETTINGS, pins; stable = v"1.13.4")
        @test (values["PKG"], values["USER"], values["JULIA"]) ==
              ("Spectra", "user", "1.11")
        @test (values["BRANCH"], values["LICENSE"], values["STABLE"]) ==
              ("main", "MIT", "1.13")
        @test values["FORMATTER"] == formatter_version()
        @test occursin(r"^20\d\d$", values["YEAR"])
        @test values["AUTHORS_BIBTEX"] == "Jane Doe and CERN"
        @test values["AUTHORS_TEXT"] == "Jane Doe, CERN"
        @test values["AUTHORS_CFF"] == cff_authors(["Jane Doe", "CERN"])
        @test values["PIN actions/checkout"] == pins["actions/checkout"]
        @test values["JULIA_DIRECTORIES"] ==
              "      - \"/\"\n      - \"/test\"\n      - \"/docs\"\n      - \"/bench\""
        @test occursin("scripts/", values["TREE_SCRIPTS"])
        @test occursin("data/", values["IGNORE_RUNS"])
        bare = Request("Spectra", "/tmp", "user", ["Jane Doe"], "1.10", false, true, true)
        plain = template_values(bare, SETTINGS, pins)
        for key in (
            "TREE_SCRIPTS",
            "ENTRY_SCRIPTS",
            "FULL_TREE_CONFIGS",
            "FULL_TREE_SCRIPTS",
            "IGNORE_RUNS",
        )
            @test plain[key] == "" && !isempty(values[key])
        end
        @test plain["STABLE"] == "$(VERSION.major).$(VERSION.minor)"
        # every template renders from these values, and nothing else is asked for
        for name in readdir(joinpath(TOOL_DIR, "templates"))
            text = render(read(joinpath(TOOL_DIR, "templates", name), String), values)
            @test !occursin(r"<<[A-Z]", text)
        end
    end

    @testset "command line errors" begin
        dir = mktempdir()
        full = ["Spectra", "--dir", dir, "--user", "user", "--authors", "Jane Doe"]
        without(flag) =
            (k = findfirst(==(flag), full); full[setdiff(eachindex(full), k:(k + 1))])
        @test_throws "NAME" main(full[2:end]; io = devnull)
        @test_throws "--dir" main(without("--dir"); io = devnull)
        @test_throws "--user" main(without("--user"); io = devnull)
        @test_throws "--authors" main(without("--authors"); io = devnull)
        @test_throws ArgumentError main([full; "--colour"]; io = devnull)
        @test_throws ArgumentError main([full; "Other"]; io = devnull)
        @test_throws ArgumentError main([full; "--julia"]; io = devnull)
        @test_throws ArgumentError main([full; "--julia"; "1"]; io = devnull)
        @test_throws "at least 1.10" main([full; "--julia"; "1.9"]; io = devnull)
        @test_throws ArgumentError main([full[1:4]; "user\n"; full[6:end]]; io = devnull)
        @test_throws ArgumentError main(["spectra"; full[2:end]]; io = devnull)
        @test_throws ArgumentError main([full[1:4]; "-user-"; full[6:end]]; io = devnull)
        @test_throws ArgumentError main([full[1:6]; "Jane <j@example.org>"]; io = devnull)
        @test isempty(readdir(dir))
        io = IOBuffer()
        @test main(["--help"]; io) === nothing
        @test occursin("project-scaffold", String(take!(io)))
    end

    @testset "package with the pipeline layer, through the command line" begin
        host, pins = action_host()
        config = joinpath(mktempdir(), "config.toml")
        shipped = read(joinpath(TOOL_DIR, "config.toml"), String)
        @test occursin("\"https://github.com\"", shipped)
        write(config, replace(shipped, "\"https://github.com\"" => repr(host)))
        parent = realpath(mktempdir())
        io = IOBuffer()
        dir = withenv(IDENTITY...) do
            main(
                [
                    "Spectra.jl",
                    "--dir",
                    parent,
                    "--user",
                    "user",
                    "--authors",
                    "Jane Doe, John Roe",
                    "--config",
                    config,
                ];
                io,
            )
        end
        report = String(take!(io))
        @test dir == joinpath(parent, "Spectra")
        @test readdir(parent) == ["Spectra"]
        @test occursin("Created $dir", report)
        @test occursin("repos/user/Spectra.jl/actions/permissions", report)
        @test !occursin("note:", report)

        # one conventional commit on main holds exactly the generated files
        @test tracked(dir) == sort!([COMMON_FILES; PIPELINE_FILES])
        @test git_text(dir, "log", "--format=%s") == "chore: scaffold of Spectra.jl"
        @test git_text(dir, "branch", "--show-current") == "main"
        @test isempty(git_text(dir, "status", "--porcelain"))
        @test isfile(joinpath(dir, ".git", "hooks", "commit-msg"))
        texts = Dict(path => read(joinpath(dir, path), String) for path in tracked(dir))
        @test all(!occursin(r"<<[A-Z]", text) for text in values(texts))

        # project files
        root = project(dir)
        @test (root["name"], root["version"], root["authors"]) ==
              ("Spectra", "0.1.0", ["Jane Doe", "John Roe"])
        @test sort!(collect(keys(root["deps"]))) == ["DrWatson", "TOML"]
        @test sort!(collect(keys(root["compat"]))) == ["DrWatson", "TOML", "julia"]
        @test (root["compat"]["julia"], root["compat"]["TOML"]) == ("1.10", "1")
        test = project(dir, "test")
        @test sort!(collect(keys(test["deps"]))) ==
              ["Aqua", "ExplicitImports", "JET", "Spectra", "Test"]
        @test test["deps"]["Spectra"] == root["uuid"]
        @test test["sources"] == Dict("Spectra" => Dict("path" => ".."))
        @test sort!(collect(keys(test["compat"]))) ==
              ["Aqua", "ExplicitImports", "JET", "Test", "julia"]
        @test startswith(test["compat"]["JET"], "0.9, 0.")
        @test test["compat"]["julia"] == "1.10"
        docs = project(dir, "docs")
        @test sort!(collect(keys(docs["deps"]))) == ["Documenter", "Spectra"]
        @test docs["sources"] == test["sources"]
        @test sort!(collect(keys(docs["compat"]))) == ["Documenter", "julia"]
        bench = project(dir, "bench")
        @test sort!(collect(keys(bench["deps"]))) == ["BenchmarkTools", "Spectra"]
        @test sort!(collect(keys(bench["compat"]))) == ["BenchmarkTools", "julia"]

        # the licence names the authors and nothing else of them
        holder = only(filter(startswith("Copyright"), split(texts["LICENSE"], '\n')))
        @test occursin("Jane Doe", holder) && occursin("John Roe", holder)
        @test !occursin('@', holder)

        # workflows: the resolved pins, and every job dormant in a private repository
        ci, format =
            texts[".github/workflows/CI.yml"], texts[".github/workflows/Format.yml"]
        uses = [
            strip(split(line, "- uses:")[2]) for
            line in split(ci * format, '\n') if occursin("- uses:", line)
        ]
        @test length(uses) == 15
        @test Set(uses) == Set(values(pins))
        @test count(GUARD, ci) == 2 && count(GUARD, format) == 1
        @test occursin("version: ['min', '1']", ci)
        @test occursin("version = \"$(formatter_version())\"", format)
        step = match(r"julia --color=yes -e '\n(.*?)'\n"s, format)
        @test step !== nothing
        format_step = String(step.captures[1])
        @test julia_status(dir, ["-e", format_step]) == 0
        @test isempty(git_text(dir, "status", "--porcelain"))
        write(joinpath(dir, "bench", "broken.jl"), "function f(\n")
        @test julia_status(dir, ["-e", format_step]; expected = false) == 1
        rm(joinpath(dir, "bench", "broken.jl"))
        bot = texts[".github/dependabot.yml"]
        @test count("open-pull-requests-limit: 0", bot) == 2
        @test occursin("      - \"/bench\"\n    schedule:", bot)
        @test occursin("\n/data/\n/plots/\n", texts[".gitignore"])
        mkpath(joinpath(dir, "test", "data"))
        write(joinpath(dir, "test", "data", "fixture.csv"), "1\n")
        @test occursin("test/data/", git_text(dir, "status", "--porcelain"))
        rm(joinpath(dir, "test", "data"); recursive = true)
        mkpath(joinpath(dir, "data", "runs"))
        write(joinpath(dir, "data", "runs", "result.csv"), "1\n")
        @test isempty(git_text(dir, "status", "--porcelain"))
        rm(joinpath(dir, "data"); recursive = true)
        @test startswith(
            texts["docs/make.jl"],
            "include(joinpath(@__DIR__, \"activate.jl\"))\n\nusing ",
        )
        @test occursin("Remotes.GitHub(\"user\", \"Spectra.jl\")", texts["docs/make.jl"])
        # the generated files agree with the formatter configuration they ship, and the
        # formatter stays out of the hook, a Julia script under .git
        @test occursin("\nignore = [\".git\"]\n", texts[".JuliaFormatter.toml"])
        hook = read(joinpath(dir, ".git", "hooks", "commit-msg"))
        @test julia_status(TOOLBOX, [joinpath("formatter", "format.jl"), dir, "--check"]) ==
              0
        @test julia_status(TOOLBOX, [joinpath("formatter", "format.jl"), dir]) == 0
        @test read(joinpath(dir, ".git", "hooks", "commit-msg")) == hook
        @test occursin(
            "@static if VERSION >= v\"$(VERSION.major).$(VERSION.minor)\"",
            texts["test/runtests.jl"],
        )
        @test occursin("family-names: \"Roe\"", texts["CITATION.cff"])
        @test occursin("author = {Jane Doe and John Roe}", texts["README.md"])
        @test occursin("julia scripts/run.jl", texts["README.md"])

        # the launch check fails on the launch work and on nothing else
        statuses = launch_statuses(dir, "user/Spectra.jl")
        @test length(statuses) == 19
        @test sort!([id for (id, status) in statuses if status == "FAIL"]) == ["badges", "changelog", "dependabot"]
        @test [id for (id, status) in statuses if status == "note"] == ["dependabot-cooldown"]
        @test count(==("ok"), values(statuses)) == 15

        # what the README tells a user to run
        # JET is loaded at top level, so a loop in the testset, which makes Julia
        # compile the block as a whole, does not hide it
        suite = texts["test/runtests.jl"]
        @test occursin(
            r"^@static if VERSION >= v\"\d+\.\d+\"\n    using JET: JET\nend$"m,
            suite,
        )
        inner = "    @testset \"Static QA\" begin"
        @test count(inner, suite) == 1
        looped = replace(
            suite,
            inner => "    for x in 1:2\n        @test x > 0\n    end\n" * inner,
        )
        write(joinpath(dir, "test", "runtests.jl"), looped)
        @test julia_status(dir, ["-e", "include(\"activate.jl\"); Pkg.test()"]) == 0
        write(joinpath(dir, "test", "runtests.jl"), suite)
        @test julia_status(dir, ["scripts/run.jl"]) == 0
        @test julia_status(dir, ["scripts/run.jl", "absent.toml"]; expected = false) != 0
        @test julia_status(dir, ["bench/benchmarks.jl"]) == 0
        @test julia_status(dir, ["docs/make.jl"]) == 0
        @test isfile(joinpath(dir, "docs", "build", "index.html"))
        # the root script resolves a manifest older than its project file; those of the
        # auxiliary environments, which take the package by path, resolve any manifest
        # from Julia 1.11 on, and go on with it where that cannot be done
        scripts = [
            code_of(texts[path]) for path in
            ("activate.jl", "bench/activate.jl", "docs/activate.jl", "test/activate.jl")
        ]
        @test all(script -> count("Pkg.resolve(", script) == 1, scripts)
        @test all(script -> count("Pkg.update(", script) == 1, scripts)
        @test count("=== false", scripts[1]) == 1
        @test !occursin("!== nothing", scripts[1])
        @test !occursin("going on with its manifest as it is", scripts[1])
        @test all(script -> count("!== nothing", script) == 1, scripts[2:4])
        @test all(
            script -> count("going on with its manifest as it is", script) == 1,
            scripts[2:4],
        )
        # an update only where the resolver has refused; an interrupt, which can arrive
        # inside the error of a task of Pkg, ends every script
        @test count("err isa Pkg.Resolve.ResolverError || rethrow()", scripts[1]) == 1
        # the root script updates the registries once for a package they do not know yet;
        # the scripts that take the package by path go on with their manifest instead
        @test count("Pkg.Registry.update(", scripts[1]) == 1
        @test count("occursin(\"to be registered\", shown)", scripts[1]) == 1
        @test all(script -> !occursin("Pkg.Registry.update(", script), scripts[2:4])
        @test all(
            script -> count("if err isa Pkg.Resolve.ResolverError", script) == 1,
            scripts[2:4],
        )
        @test all(
            script -> count("occursin(r\"[Ii]nterrupt\", shown)", script) == 2,
            scripts[2:4],
        )
        @test all(script -> count("could not be resolved again", script) == 1, scripts[2:4])
        # the gallery of FigureStandard takes its package by path as well: its script is
        # that of an auxiliary environment without the branch for Julia 1.10
        template =
            code_of(read(joinpath(TOOL_DIR, "templates", "activate_sub.jl.tpl"), String))
        branch = "if VERSION < v\"1.11\" Pkg.develop(Pkg.PackageSpec(; path = dirname(@__DIR__)); io = devnull) else "
        @test count(branch, template) == 1
        @test count(" end Pkg.instantiate", template) == 1
        gallery = code_of(
            read(joinpath(TOOLBOX, "figure-standard", "gallery", "activate.jl"), String),
        )
        @test gallery ==
              replace(template, branch => "", " end Pkg.instantiate" => " Pkg.instantiate")
        # every tool of the workbench has the root script without its branch for Julia 1.10
        root_template =
            code_of(read(joinpath(TOOL_DIR, "templates", "activate.jl.tpl"), String))
        question = "if (VERSION < v\"1.11\" ? Pkg.is_manifest_current() : Pkg.is_manifest_current(@__DIR__)) === false "
        @test count(question, root_template) == 1
        of_a_tool = replace(
            root_template,
            question => "if Pkg.is_manifest_current(@__DIR__) === false ",
        )
        tools =
            filter(tool -> isfile(joinpath(TOOLBOX, tool, "activate.jl")), readdir(TOOLBOX))
        @test length(tools) >= 12
        for tool in tools
            @test code_of(read(joinpath(TOOLBOX, tool, "activate.jl"), String)) == of_a_tool
        end
        # the root script and, where the auxiliary environments do not develop the
        # package first, that of bench/ are run on such a manifest
        stale_manifest_checks(dir, "", "DrWatson", root["compat"]["DrWatson"])
        registry_refresh_checks(joinpath(dir, "activate.jl"))
        if VERSION >= v"1.11"
            stale_manifest_checks(
                dir,
                "bench",
                "BenchmarkTools",
                bench["compat"]["BenchmarkTools"],
            )
            falls_back_checks(dir, "bench", "DrWatson", root["compat"]["DrWatson"])
        end
        # bench/ follows a change in the project file of the package it takes by path
        follows_package_checks(
            dir,
            "bench",
            "DrWatson",
            root["compat"]["DrWatson"];
            resolves = VERSION >= v"1.11",
        )
        # the compat floor, when PROJECT_SCAFFOLD_FLOOR_JULIA names a Julia of its series:
        # the path of an executable (spaces allowed) or a command line such as `julia +lts`
        floor_julia = strip(get(ENV, "PROJECT_SCAFFOLD_FLOOR_JULIA", ""))
        if !haskey(ENV, "PROJECT_SCAFFOLD_FLOOR_JULIA")
            @info "floor run skipped: PROJECT_SCAFFOLD_FLOOR_JULIA is not set"
        elseif isempty(floor_julia)
            @test !isempty(floor_julia)
        else
            julia = floor_command(floor_julia)
            series = readchomp(
                `$julia --startup-file=no -e 'print(VERSION.major, ".", VERSION.minor)'`,
            )
            @test series == root["compat"]["julia"]
            floor_dir = floor_copy(dir)
            for args in (
                ["test/activate.jl"],
                ["-e", "include(\"activate.jl\"); Pkg.test()"],
                ["scripts/run.jl"],
                ["bench/benchmarks.jl"],
                ["docs/make.jl"],
            )
                @test julia_status(floor_dir, args; julia) == 0
            end
            # before Julia 1.11 the activation script asks for the state of the manifest
            # in another way
            stale_manifest_checks(
                floor_dir,
                "",
                "DrWatson",
                root["compat"]["DrWatson"];
                julia,
            )
            registry_refresh_checks(joinpath(floor_dir, "activate.jl"); julia)
            follows_package_checks(
                floor_dir,
                "bench",
                "DrWatson",
                root["compat"]["DrWatson"];
                julia,
                resolves = VersionNumber(series) >= v"1.11",
            )
        end
        # manifests and the built site are ignored: the tree is still clean
        @test isfile(joinpath(dir, "Manifest.toml"))
        @test isempty(git_text(dir, "status", "--porcelain"))

        # an existing package directory is refused before anything is written
        @test_throws ArgumentError main(
            [
                "Spectra",
                "--dir",
                parent,
                "--user",
                "user",
                "--authors",
                "Jane Doe",
                "--config",
                config,
            ];
            io = devnull,
        )
        @test isempty(git_text(dir, "status", "--porcelain"))
    end

    @testset "package without the pipeline layer, without a git identity" begin
        _, pins = action_host()
        parent = realpath(mktempdir())
        request =
            Request("Spectra", parent, "user", ["Jane Doe"], "1.11", false, true, true)
        io = IOBuffer()
        # with EMAIL set git could make up an identity; the tool does not let it
        dir = withenv("EMAIL" => "someone@example.invalid") do
            scaffold(request, SETTINGS; pins, io)
        end
        report = String(take!(io))
        @test dir == joinpath(parent, "Spectra")
        @test !success(pipeline(`git -C $dir log -1`; stdout = devnull, stderr = devnull))
        # git has no identity here, so the commit is left to the user
        @test occursin("note: the first commit was not made", report)
        @test isdir(joinpath(dir, ".git"))
        git_run(dir, "commit", "-m", "chore: scaffold of Spectra.jl")
        @test tracked(dir) == COMMON_FILES
        @test !ispath(joinpath(dir, "scripts")) && !ispath(joinpath(dir, "configs"))
        root = project(dir)
        @test !haskey(root, "deps")
        @test root["compat"] == Dict("julia" => "1.11")
        @test project(dir, "test")["compat"]["julia"] == "1.11"
        readme = read(joinpath(dir, "README.md"), String)
        @test !occursin("scripts", readme) && occursin("Julia 1.11 or later", readme)
        @test !occursin("data/", read(joinpath(dir, ".gitignore"), String))
        @test !any(
            name -> occursin("Manifest", name),
            [f for (_, _, fs) in walkdir(dir) for f in fs],
        )

        # a parent that does not exist
        gone = Request(
            "Spectra",
            joinpath(parent, "absent"),
            "user",
            ["Jane Doe"],
            "1.10",
            false,
            false,
            false,
        )
        @test_throws ArgumentError scaffold(gone, SETTINGS; pins, io = devnull)
        low = Request("Spectra", parent, "user", ["Jane Doe"], "1.9", false, false, false)
        @test_throws "at least 1.10" scaffold(low, SETTINGS; pins, io = devnull)
        # a generation that fails after the skeleton exists removes it again: here a
        # branch name, unchecked in a Settings made by hand, breaks docs/make.jl
        broken = Settings("1.10", "MIT", "blue", "ma\"in", ACTIONS, "unused", Dict())
        empty = realpath(mktempdir())
        failing =
            Request("Spectra", empty, "user", ["Jane Doe"], "1.10", false, false, false)
        message = try
            scaffold(failing, broken; pins, io = devnull)
            ""
        catch err
            err isa ErrorException || rethrow()
            err.msg
        end
        @test occursin("formatting the generated package failed", message)
        @test occursin("make.jl", message)
        @test isempty(readdir(empty))
        # neither repository nor hook when both are declined
        other = realpath(mktempdir())
        quiet = Request("Spectra", other, "user", ["Jane Doe"], "1.10", false, false, false)
        plain = scaffold(quiet, SETTINGS; pins, io = devnull)
        @test !ispath(joinpath(plain, ".git"))
    end
end
