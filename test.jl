#!/usr/bin/env julia
# test.jl — global test runner. Discovers every sub-environment with test/runtests.jl,
# instantiates it, and runs its suite in an isolated child process. Package
# environments (Project.toml with name and uuid plus src/<Name>.jl) run through
# Pkg.test, which honours test/Project.toml; plain environments run the script directly.
#
#   julia test.jl            all suites
#   julia test.jl <tool>     one suite

using Printf: @printf
using TOML: TOML

const REPO_ROOT = @__DIR__

"""
    BOUNDS_CHECKED_SUITES

Suites whose tests run with `--check-bounds=yes`: those of a package that takes the
bounds checks out of its kernels with `@inbounds`, where a wrong index would otherwise
read or write beside an array without a word. Every other suite runs with
`--check-bounds=auto`, the mode its environment was instantiated in, so that the test
process loads the packages compiled then. The flag is given on every Julia: left to
itself, `Pkg.test` forces `yes` up to Julia 1.12, which compiles every package of a test
environment a second time, and takes the mode of the caller from 1.13 on, which checks
no bounds at all. A `Pkg.test` that a suite starts itself, as project-scaffold does for
the package it generates, is not reached by the flag and runs as that Julia has it.
"""
const BOUNDS_CHECKED_SUITES = ("hardware-diagnostics",)

"The `--check-bounds` mode of the tests of the suite `name`."
check_bounds(name::AbstractString) = name in BOUNDS_CHECKED_SUITES ? "yes" : "auto"

struct SuiteResult
    name::String
    passed::Bool
    instantiate_s::Float64
    test_s::Float64
end

"""
    exit_status(process::Base.Process) -> Int

Conventional status of a finished child: its exit code, or 128 plus the signal number when
a signal terminated it.
"""
exit_status(process::Base.Process) =
    process.termsignal != 0 ? 128 + process.termsignal : process.exitcode

"""
    is_package(dir::String) -> Bool

Whether the environment in `dir` is a package (named project with a source module).
"""
function is_package(dir::String)
    project = TOML.parsefile(joinpath(dir, "Project.toml"))
    (haskey(project, "name") && haskey(project, "uuid")) || return false
    return isfile(joinpath(dir, "src", project["name"] * ".jl"))
end

"""
    discover_test_suites(target::Union{String, Nothing}) -> Vector{String}

Names of the sub-environments that ship `test/runtests.jl`, optionally restricted to
`target`.
"""
function discover_test_suites(target::Union{String, Nothing} = nothing)
    suites = String[]
    for item in sort(readdir(REPO_ROOT))
        startswith(item, ".") && continue
        target !== nothing && item != target && continue
        dir = joinpath(REPO_ROOT, item)
        isfile(joinpath(dir, "Project.toml")) || continue
        isfile(joinpath(dir, "test", "runtests.jl")) || continue
        push!(suites, item)
    end
    return suites
end

"""
    precompile_summary(output::AbstractString) -> Vector{String}

The lines of Pkg's output that count the packages it precompiled, such as
`286 dependencies successfully precompiled in 235 seconds. 12 already precompiled.`,
without their indentation. Empty when nothing was compiled.
"""
function precompile_summary(output::AbstractString)
    lines = String[]
    for line in eachsplit(output, '\n')
        occursin(r"\bdependenc(?:y|ies)\b.*\bprecompil", line) && push!(lines, strip(line))
    end
    return lines
end

"""
    run_suite(name::String) -> SuiteResult

Instantiate the environment `name` and run its tests in a child process, with the
bounds checking [`check_bounds`](@ref) names for it. Of the instantiation only Pkg's
count of precompiled packages is printed, the whole output when it fails or a package
fails to precompile; the two stages are timed apart.
"""
function run_suite(name::String)
    dir = joinpath(REPO_ROOT, name)
    julia = `$(Base.julia_cmd()) --startup-file=no --project=$dir`
    println("\n>>> $name")
    t_start = time()
    output = IOBuffer()
    instantiate = run(
        pipeline(
            ignorestatus(`$julia -e 'using Pkg; Pkg.instantiate()'`);
            stdout = output,
            stderr = output,
        ),
    )
    instantiate_s = time() - t_start
    text = String(take!(output))
    if !success(instantiate)
        print(stderr, text)
        println(
            stderr,
            "<<< $name: instantiation failed (exit $(exit_status(instantiate)))",
        )
        return SuiteResult(name, false, instantiate_s, 0.0)
    end
    # a package that fails to precompile does not fail the instantiation: its errors are
    # shown here, where they arise, and not only when the tests fail to load it
    if occursin(r"failed to precompile|dependenc(?:y|ies) errored"i, text)
        print(stderr, text)
    else
        foreach(line -> println("    ", line), precompile_summary(text))
    end
    @printf("    instantiated in %.1f s\n", instantiate_s)
    mode = check_bounds(name)
    println("    tests with --check-bounds=", mode)
    cmd = if is_package(dir)
        `$julia -e "using Pkg; Pkg.test(; julia_args = [\"--check-bounds=$mode\"])"`
    else
        `$julia --check-bounds=$mode $(joinpath(dir, "test", "runtests.jl"))`
    end
    # the suites commit to temporary repositories; the hooks, identity and signing
    # settings of the user and of the system stay out of them
    cmd = addenv(
        cmd,
        "GIT_CONFIG_GLOBAL" => (Sys.iswindows() ? "NUL" : "/dev/null"),
        "GIT_CONFIG_NOSYSTEM" => "1",
    )
    t_test = time()
    process = run(ignorestatus(cmd))
    test_s = time() - t_test
    passed = success(process)
    @printf(
        "<<< %s: %s (tests %.1f s)\n",
        name,
        passed ? "passed" : "FAILED (exit $(exit_status(process)))",
        test_s
    )
    return SuiteResult(name, passed, instantiate_s, test_s)
end

function main(args::Vector{String} = ARGS)
    # String, not SubString: discover_test_suites dispatches on Union{String, Nothing}
    target = isempty(args) ? nothing : String(rstrip(args[1], '/'))
    suites = discover_test_suites(target)
    if isempty(suites)
        if target !== nothing
            println(stderr, "No test suite found for '$target'.")
            exit(1)
        end
        println("No test suites discovered.")
        return
    end
    println("Discovered $(length(suites)) test suite(s): ", join(suites, ", "))
    results = [run_suite(name) for name in suites]

    println("\nSummary")
    @printf(
        "  %-28s %-8s %13s %10s %10s\n",
        "suite",
        "status",
        "instantiation",
        "tests",
        "total"
    )
    for r in results
        @printf(
            "  %-28s %-8s %11.1f s %8.1f s %8.1f s\n",
            r.name,
            r.passed ? "passed" : "FAILED",
            r.instantiate_s,
            r.test_s,
            r.instantiate_s + r.test_s
        )
    end
    all(r -> r.passed, results) || exit(1)
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    main(ARGS)
end
