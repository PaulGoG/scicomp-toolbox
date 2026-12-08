#!/usr/bin/env julia
# Entry point of the hardware-diagnostics tool. Runs in its own environment, which it
# activates, unless it is started in an environment that holds HardwareDiagnostics: then
# it runs there, provided the copy held is this one. That is the way to run it with a GPU
# package, both in one environment (see README.md). It loads the accelerator packages selected by the configuration
# (their package extensions attach the GPU backends), then runs discovery, cross-engine
# verification, the benchmark stages and the exports.
#
#   julia run.jl hardware-diagnostics [options]                  (see --help)
#   julia run.jl --project ENV hardware-diagnostics [options]    ENV holds the package

using TOML: TOML

# the active project runs the tool when its [deps] table lists the package; a project file
# that is missing or does not parse leaves the activation of the tool's own environment
function holds_package(project)
    (project === nothing || !isfile(project)) && return false
    parsed = TOML.tryparsefile(project)
    parsed isa TOML.ParserError && return false
    deps = get(parsed, "deps", nothing)
    return deps isa AbstractDict && haskey(deps, "HardwareDiagnostics")
end

# A project that holds another copy of the package would run that copy, not this one.
# Asked before anything is loaded: the other copy need not even precompile.
function check_held_copy(project)
    remedy = "develop this one into it with Pkg.develop(path = \"$(@__DIR__)\"), or run the tool in its own environment with `julia run.jl hardware-diagnostics`"
    id = Base.identify_package("HardwareDiagnostics")
    # the copy of this project, not one that an environment further along the load path
    # holds under the same name
    held = id === nothing ? nothing : Base.locate_package(id, project)
    if held === nothing
        println(
            stderr,
            "hardware-diagnostics: the active project, $project, lists HardwareDiagnostics and holds no copy of it; $remedy",
        )
        exit(2)
    elseif !samefile(held, joinpath(@__DIR__, "src", "HardwareDiagnostics.jl"))
        println(
            stderr,
            "hardware-diagnostics: the active project, $project, holds another copy of HardwareDiagnostics, at $(dirname(dirname(held))); $remedy",
        )
        exit(2)
    end
    return nothing
end
if holds_package(Base.active_project())
    check_held_copy(Base.active_project())
else
    include(joinpath(@__DIR__, "activate.jl"))
end

using HardwareDiagnostics

# Invalid options and configurations are reported as one line, without a stack trace.
const CONFIG = try
    configure(ARGS, @__DIR__)
catch err
    err isa ArgumentError || rethrow()
    println(stderr, "hardware-diagnostics: ", err.msg)
    exit(2)
end
CONFIG === nothing && exit(0)
# a GPU package outside the supported versions is reported the same way
const LOADED_BACKENDS = try
    load_accelerator_packages(CONFIG.gpu_backend)
catch err
    err isa ArgumentError || rethrow()
    println(stderr, "hardware-diagnostics: ", err.msg)
    exit(2)
end
# a plan with nothing to run, such as --gpu-only without a functional device, a CPU
# backend of KernelAbstractions that does not start and a KernelAbstractions of another
# series are reported the same way
const REPORTED_IN_ONE_LINE =
    ("nothing to benchmark", "the CPU backend of KernelAbstractions", "KernelAbstractions ")
try
    run_diagnostics(CONFIG; base_dir = @__DIR__, loaded_backends = LOADED_BACKENDS)
catch err
    (err isa ArgumentError && any(startswith(err.msg, p) for p in REPORTED_IN_ONE_LINE)) ||
        rethrow()
    println(stderr, "hardware-diagnostics: ", err.msg)
    exit(2)
end
