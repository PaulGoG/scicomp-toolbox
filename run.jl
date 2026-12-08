#!/usr/bin/env julia
# run.jl — workbench dispatcher: lists and executes tools.
#
#   julia run.jl <tool> [args...]              run a sub-environment tool or a standalone script
#   julia run.jl --threads N <tool> [args...]  Julia thread count of the child process
#                                              (default: JULIA_NUM_THREADS, else auto)
#   julia run.jl --project ENV <tool> [args...]   environment of the child process, for
#                                              hardware-diagnostics with a GPU package:
#                                              ENV holds the tool and the package
#   julia run.jl --list                        catalogue of tools and standalone scripts
#   julia run.jl --help

using Printf: @printf
using TOML: TOML

const REPO_ROOT = @__DIR__
const STANDALONE_DIR = joinpath(REPO_ROOT, "standalone")
# directories holding a Project.toml that are environments but not tools: the pinned
# formatter, and standalone/, whose Project.toml exists only so its scripts can be tested
const NON_TOOL_ENVIRONMENTS = Set(["formatter", "standalone"])
# tools whose entry point runs in an environment that holds their package instead of
# activating their own; the others would drop --project without a word
const HELD_ENVIRONMENT_TOOLS = Set(["hardware-diagnostics"])

"""
    find_subenvironments() -> Vector{Pair{String, String}}

Tool directories: immediate subdirectories holding a `Project.toml`, excluding the
auxiliary environments. Each name is paired with its entry script `<name>/<name>.jl`,
or `""` when that file is absent.
"""
function find_subenvironments()
    tools = Pair{String, String}[]
    for item in sort(readdir(REPO_ROOT))
        startswith(item, ".") && continue
        item in NON_TOOL_ENVIRONMENTS && continue
        dir = joinpath(REPO_ROOT, item)
        (isdir(dir) && isfile(joinpath(dir, "Project.toml"))) || continue
        entry = joinpath(dir, "$item.jl")
        push!(tools, item => (isfile(entry) ? entry : ""))
    end
    return tools
end

"""
    find_standalone_scripts() -> Vector{String}

File names of the scripts in `standalone/`.
"""
function find_standalone_scripts()
    isdir(STANDALONE_DIR) || return String[]
    return filter(f -> endswith(f, ".jl"), sort(readdir(STANDALONE_DIR)))
end

"""
    extract_description(dir::String) -> String

First paragraph line of `dir/README.md` that is neither a heading nor a badge, truncated
to 80 characters.
"""
function extract_description(dir::String)
    readme = joinpath(dir, "README.md")
    isfile(readme) || return "No description available."
    for line in eachline(readme)
        text = strip(line)
        (isempty(text) || startswith(text, "#") || startswith(text, "[![")) && continue
        return length(text) > 80 ? first(text, 77) * "..." : String(text)
    end
    return "No description available."
end

function print_help()
    println(
        """
Workbench dispatcher

Usage:
  julia run.jl <tool> [args...]              run a tool or a standalone script
  julia run.jl --threads N <tool> [args...]  Julia thread count of the child (default: auto)
  julia run.jl --project ENV <tool> [args...]   environment of the child process, for
                                             hardware-diagnostics with a GPU package:
                                             ENV holds the tool and the package
  julia run.jl --list                        catalogue of tools and standalone scripts
  julia run.jl --help                        this message

--threads and --project precede the tool name, in either order; --project=ENV is read
alike. ENV is a directory, relative to the working directory, or a shared environment
written @name; its [deps] has to list the package of the tool.

Examples:
  julia run.jl hardware-diagnostics --quick --cpu-only
  julia run.jl --threads 8 hardware-diagnostics --gpu-backend oneapi
  julia run.jl --project @hardware-diagnostics-gpu hardware-diagnostics --gpu-backend oneapi
  julia run.jl sysinfo
""",
    )
end

function list_tools()
    println("Sub-environment tools")
    tools = find_subenvironments()
    if isempty(tools)
        println("  (none)")
    else
        for (name, entry) in tools
            @printf("  %-24s %s\n", name, extract_description(joinpath(REPO_ROOT, name)))
            @printf(
                "  %-24s entry: %s\n",
                "",
                isempty(entry) ? "missing $name/$name.jl" : relpath(entry, REPO_ROOT)
            )
        end
    end
    println("\nStandalone scripts (standalone/)")
    scripts = find_standalone_scripts()
    if isempty(scripts)
        println("  (none)")
    else
        for script in scripts
            name = replace(script, r"\.jl$" => "")
            @printf("  %-24s julia run.jl %s\n", name, name)
        end
    end
end

"""
    exit_status(process::Base.Process) -> Int

Conventional status of a finished child: its exit code, or 128 plus the signal number when
a signal terminated it.
"""
exit_status(process::Base.Process) =
    process.termsignal != 0 ? 128 + process.termsignal : process.exitcode

"""
    project_argument(value::String) -> String

Value of `--project` for the child process: a shared environment (`@name`) as given, a
directory made absolute against the working directory of the caller.
"""
project_argument(value::String) = startswith(value, "@") ? value : abspath(value)

"""
    project_file(environment::String) -> Union{String, Nothing}

Project file of an environment as `--project` names it: the file itself, the first of
`JuliaProject.toml` and `Project.toml` in a directory, or the project file of a shared
environment written `@name`. `nothing` when there is none.
"""
function project_file(environment::String)
    if startswith(environment, "@")
        file = Base.load_path_expand(environment)
        return (file !== nothing && isfile(file)) ? file : nothing
    end
    isfile(environment) && return environment
    for name in ("JuliaProject.toml", "Project.toml")
        file = joinpath(environment, name)
        isfile(file) && return file
    end
    return nothing
end

"""
    held_package(environment::String, tool::String) -> Union{String, Nothing}

Name of the package of `tool` (the `name` of `<tool>/Project.toml`) when the `[deps]` of
`environment` list it, `nothing` otherwise: without a project file, with one that does
not parse, or with one that does not list the package.
"""
function held_package(environment::String, tool::String)
    name = get(TOML.parsefile(joinpath(REPO_ROOT, tool, "Project.toml")), "name", nothing)
    file = project_file(environment)
    (name isa String && file !== nothing) || return nothing
    parsed = TOML.tryparsefile(file)
    parsed isa TOML.ParserError && return nothing
    deps = get(parsed, "deps", nothing)
    return (deps isa AbstractDict && haskey(deps, name)) ? name : nothing
end

"""
    dispatch(target::String, args::Vector{String}, threads::String,
             project::Union{String, Nothing} = nothing)

Run a tool (`<name>/<name>.jl` with its own project) or a standalone script, forwarding
`args`; the child's exit status becomes this process's exit status. With `project` the
child is started in that environment instead (`--project=<project>`), for a tool that
runs in an environment holding it. Such an environment is checked before the child
starts: one line on stderr and exit status 1 for a tool that activates its own
environment whatever it is started in, and for an environment whose `[deps]` does not
list the package of the tool, where the tool would run without it.
"""
function dispatch(
    target::String,
    args::Vector{String},
    threads::String,
    project::Union{String, Nothing} = nothing,
)
    target = String(rstrip(target, '/'))
    tools = Dict(find_subenvironments())
    if haskey(tools, target)
        entry = tools[target]
        isempty(entry) && error("tool '$target' has no entry script $target/$target.jl")
        if project !== nothing
            target in HELD_ENVIRONMENT_TOOLS || usage_error(
                "--project does not apply to $target, which runs in its own environment.",
            )
            held_package(project, target) === nothing && usage_error(
                "The environment $project does not hold $target: no project file there, or its [deps] does not list the package. See $target/README.md.",
            )
        end
        environment = something(project, joinpath(REPO_ROOT, target))
        cmd = `$(Base.julia_cmd()) --threads=$threads --project=$environment $entry $args`
        exit(exit_status(run(ignorestatus(cmd))))
    end
    script = joinpath(STANDALONE_DIR, endswith(target, ".jl") ? target : "$target.jl")
    if isfile(script)
        flags = project === nothing ? String[] : ["--project=$project"]
        cmd = `$(Base.julia_cmd()) --threads=$threads $flags $script $args`
        exit(exit_status(run(ignorestatus(cmd))))
    end
    println(stderr, "Unknown tool or script '$target'. Run `julia run.jl --list`.")
    exit(1)
end

"One line on stderr and exit status 1."
function usage_error(message::String)
    println(stderr, message, " Run `julia run.jl --help`.")
    exit(1)
end

"""
    option_value(args::Vector{String}, name::String) -> Tuple{String, Vector{String}}

Value of the option `name` that opens `args`, written `name VALUE` or `name=VALUE`, and
the arguments after it. The value is `""` when it is missing or is another option.
"""
function option_value(args::Vector{String}, name::String)
    startswith(args[1], name * "=") &&
        return args[1][(ncodeunits(name) + 2):end], args[2:end]
    (length(args) < 2 || startswith(args[2], "-")) && return "", args[2:end]
    return args[2], args[3:end]
end

function main(args::Vector{String} = ARGS)
    threads = get(ENV, "JULIA_NUM_THREADS", "auto")
    project = nothing
    # --threads and --project precede the tool name, in either order
    while !isempty(args)
        if args[1] == "--threads" || startswith(args[1], "--threads=")
            threads, args = option_value(args, "--threads")
            isempty(threads) && usage_error("--threads requires a thread count.")
        elseif args[1] == "--project" || startswith(args[1], "--project=")
            project === nothing || usage_error("--project is given twice.")
            value, args = option_value(args, "--project")
            isempty(value) &&
                usage_error("--project requires an environment, a directory or @name.")
            project = project_argument(value)
        else
            break
        end
    end
    if isempty(args) || args[1] in ("-h", "--help", "help")
        print_help()
        return
    end
    action = args[1]
    if action in ("-l", "--list", "list")
        list_tools()
    else
        dispatch(action, args[2:end], threads, project)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    main(ARGS)
end
