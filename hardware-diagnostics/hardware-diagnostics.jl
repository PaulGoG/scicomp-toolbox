#!/usr/bin/env julia
# Entry point of the hardware-diagnostics tool. Runs in its own environment, which it
# activates, unless it is started in an environment that holds HardwareDiagnostics: then
# it runs there. That is the way to run it with a GPU package, both in one environment
# (see README.md). It loads the accelerator packages selected by the configuration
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
holds_package(Base.active_project()) || include(joinpath(@__DIR__, "activate.jl"))

using HardwareDiagnostics

# a project that holds another copy of the package would run that copy, not this one
if realpath(pkgdir(HardwareDiagnostics)) != realpath(@__DIR__)
    println(
        stderr,
        "hardware-diagnostics: the active project holds another copy of HardwareDiagnostics, at $(pkgdir(HardwareDiagnostics)); develop this one into it with Pkg.develop(path = \"$(@__DIR__)\")",
    )
    exit(2)
end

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
# a plan with nothing to run, such as --gpu-only without a functional device, is reported
# the same way
try
    run_diagnostics(CONFIG; base_dir = @__DIR__, loaded_backends = LOADED_BACKENDS)
catch err
    (err isa ArgumentError && startswith(err.msg, "nothing to benchmark")) || rethrow()
    println(stderr, "hardware-diagnostics: ", err.msg)
    exit(2)
end
